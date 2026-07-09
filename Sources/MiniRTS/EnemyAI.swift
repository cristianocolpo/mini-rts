import Foundation
import simd

struct EnemyAIState {
    static let featureCount = 8

    var thinkTimer: Float = 0.4
    var lastAction = Renderer.enemyActionRegroup
    var lastScore: Float = 0
    var lastFeatures = Array(repeating: Float(0), count: featureCount)
    var hasLastDecision = false
    var lastPlayerUnits = 0
    var lastEnemyUnits = 0
    var lastEnemyHealth: Float = 0
    var lastBuildingHealth: Float = 0
    // Four action rows, eight feature weights, updated online from combat reward.
    var weights: [[Float]] = [
        [0.10, 0.55, 0.35, -0.35, -0.10, 0.65, -0.70, 0.05],
        [0.00, 0.50, 0.20, -0.10, 0.10, 0.05, -0.55, 0.10],
        [0.15, 0.15, 0.35, -0.40, 0.90, -0.10, -0.40, 0.10],
        [-0.05, -0.70, -0.65, 0.70, -0.10, -0.05, 0.95, -0.05]
    ]
}

struct EnemyAIContext {
    var faction = Renderer.firstEnemyFaction
    var features: [Float]
    var enemyUnits: [Int]
    var healthyEnemies: [Int]
    var woundedEnemies: [Int]
    var workerTarget = -1
    var armyTarget = -1
    var buildingTarget = -1
    var rallyPoint: SIMD3<Float>
    var playerUnits = 0
    var enemyHealth: Float = 0
    var buildingHealth: Float = 0
}

extension Renderer {
    static let enemyThinkInterval: Float = 1.35
    static let enemyLearningRate: Float = 0.025
    static let enemyActionStrikeBuilding = 0
    static let enemyActionHuntArmy = 1
    static let enemyActionRaidWorkers = 2
    static let enemyActionRegroup = 3

    func updateEnemyAI(dt: Float) -> Bool {
        guard enemyAIEnabled else { return false }
        enemyAI.thinkTimer -= dt
        guard enemyAI.thinkTimer <= 0 else { return false }
        enemyAI.thinkTimer = Renderer.enemyThinkInterval

        var changed = false
        for faction in activeEnemyFactions() {
            ensureFaction(faction)
            addEnemyIncome(faction: faction)
            let context = enemyAIContext(faction: faction)
            changed = updateEnemyConstruction(context) || changed
            changed = updateEnemyProduction(faction: faction, context: context) || changed
            guard !context.enemyUnits.isEmpty else { continue }
            learnEnemyPolicy(from: context)

            let action = chooseEnemyAction(context)
            changed = applyEnemyAction(action, context: context) || changed
            enemyAI.lastAction = action.kind
            enemyAI.lastScore = action.score
            enemyAI.lastFeatures = context.features
            enemyAI.hasLastDecision = true
            enemyAI.lastPlayerUnits = context.playerUnits
            enemyAI.lastEnemyUnits = context.enemyUnits.count
            enemyAI.lastEnemyHealth = context.enemyHealth
            enemyAI.lastBuildingHealth = context.buildingHealth
        }
        return changed
    }

    func enemyAIContext(faction: Int) -> EnemyAIContext {
        let enemies = units.indices.filter { isMobileAlive($0) && units[$0].faction == faction }
        let playerUnits = units.indices.filter { isMobileAlive($0) && factionsAreHostile(units[$0].faction, faction) }
        let enemyHealth = averageHealth(enemies)
        let localPlayerThreat = nearbyPlayerThreat(around: enemies)
        let enemyAdvantage = clamp((Float(enemies.count) - Float(localPlayerThreat)) / Float(max(1, enemies.count + localPlayerThreat)), -1, 1)
        let playerPressure = clamp(Float(localPlayerThreat) / Float(max(1, enemies.count)), 0, 2)
        let exposedWorkers = exposedWorkerSignal(playerUnits: playerUnits, enemies: enemies)
        let buildingWeakness = weakestBuildingSignal()
        let woundedRatio = Float(enemies.filter { units[$0].health < 0.45 }.count) / Float(max(1, enemies.count))
        let idleRatio = Float(enemies.filter { units[$0].goal < 0 && units[$0].path.isEmpty }.count) / Float(max(1, enemies.count))
        let features = [1, enemyAdvantage, enemyHealth, playerPressure, exposedWorkers, buildingWeakness, woundedRatio, idleRatio]

        return EnemyAIContext(
            faction: faction,
            features: features,
            enemyUnits: enemies,
            healthyEnemies: enemies.filter { units[$0].health >= 0.35 },
            woundedEnemies: enemies.filter { units[$0].health < 0.35 },
            workerTarget: bestWorkerTarget(playerUnits: playerUnits, enemies: enemies),
            armyTarget: bestArmyTarget(playerUnits: playerUnits, enemies: enemies),
            buildingTarget: bestBuildingTarget(enemies: enemies, faction: faction),
            rallyPoint: enemyRallyPoint(faction: faction),
            playerUnits: playerUnits.count,
            enemyHealth: enemyHealth,
            buildingHealth: liveHostileBuildingHealth(for: faction)
        )
    }

    func chooseEnemyAction(_ context: EnemyAIContext) -> (kind: Int, score: Float) {
        if context.enemyHealth < 0.28 || context.features[3] > 1.25 {
            return (Renderer.enemyActionRegroup, 1)
        }

        var bestKind = Renderer.enemyActionRegroup
        var bestScore = -Float.greatestFiniteMagnitude
        for kind in enemyAI.weights.indices {
            let score = dot(enemyAI.weights[kind], context.features)
            if score > bestScore {
                bestKind = kind
                bestScore = score
            }
        }

        if bestKind != enemyAI.lastAction && enemyAI.hasLastDecision && bestScore < enemyAI.lastScore + 0.12 {
            return (enemyAI.lastAction, enemyAI.lastScore)
        }
        return (bestKind, bestScore)
    }

    func applyEnemyAction(_ action: (kind: Int, score: Float), context: EnemyAIContext) -> Bool {
        var changed = false
        if !context.woundedEnemies.isEmpty {
            changed = setEnemyGroup(context.woundedEnemies, faction: context.faction, target: context.rallyPoint, attackMove: false) || changed
        }

        let attackers = context.healthyEnemies
        guard !attackers.isEmpty else {
            return setEnemyGroup(context.enemyUnits, faction: context.faction, target: context.rallyPoint, attackMove: false) || changed
        }

        switch action.kind {
        case Renderer.enemyActionRaidWorkers where context.workerTarget >= 0:
            changed = setEnemyGroup(attackers, faction: context.faction, target: units[context.workerTarget].position, attackTarget: context.workerTarget, attackMove: true) || changed
        case Renderer.enemyActionHuntArmy where context.armyTarget >= 0:
            changed = setEnemyGroup(attackers, faction: context.faction, target: units[context.armyTarget].position, attackTarget: context.armyTarget, attackMove: true) || changed
        case Renderer.enemyActionStrikeBuilding where context.buildingTarget >= 0:
            changed = setEnemyGroup(attackers, faction: context.faction, target: buildings[context.buildingTarget].position, attackMove: true) || changed
        default:
            if context.armyTarget >= 0 && context.features[3] < 0.8 {
                changed = setEnemyGroup(attackers, faction: context.faction, target: units[context.armyTarget].position, attackTarget: context.armyTarget, attackMove: true) || changed
            } else {
                changed = setEnemyGroup(context.enemyUnits, faction: context.faction, target: context.rallyPoint, attackMove: false) || changed
            }
        }
        return changed
    }

    func setEnemyGroup(_ group: [Int], faction: Int, target: SIMD3<Float>, attackTarget: Int = -1, attackMove: Bool) -> Bool {
        let selected = group.filter { isMobileAlive($0) && units[$0].faction == faction }.sorted {
            simd_distance(units[$0].position, target) < simd_distance(units[$1].position, target)
        }
        guard !selected.isEmpty else { return false }

        let selectedSet = Set(selected)
        let order = nextOrder
        nextOrder += 1
        var reserved = occupiedCells(excluding: selectedSet)
        let goals = formationGoals(count: selected.count, target: target, reserved: &reserved)
        guard !goals.isEmpty else { return false }

        for (i, goal) in zip(selected, goals) {
            units[i].goal = goal
            units[i].order = order
            units[i].lastCell = -1
            units[i].waitFrames = 0
            units[i].path = []
            units[i].attackMove = attackMove
            units[i].attackTarget = attackTarget
            units[i].holdPosition = false
            units[i].patrolStart = -1
            units[i].patrolEnd = -1
            units[i].resourceTarget = -1
            units[i].carrying = 0
            units[i].carryingKind = -1
            units[i].harvestTimer = 0
            units[i].returningResource = false
            units[i].garrisonTarget = -1
        }
        flows[order] = makeFlow(goals: goals, blocked: movingOrderBlockedCells())
        removeUnusedFlows()
        return true
    }

    func updateEnemyConstruction(_ context: EnemyAIContext) -> Bool {
        let faction = context.faction
        ensureFaction(faction)
        factionBuildTimers[faction] -= Renderer.enemyThinkInterval
        guard factionBuildTimers[faction] <= 0,
              let plan = enemyBuildPlan(context),
              placeEnemyBuilding(kind: plan.kind, faction: faction, near: plan.point) else { return false }
        factionBuildTimers[faction] = plan.kind == 2 ? 7.0 : 10.0
        return true
    }

    func enemyBuildPlan(_ context: EnemyAIContext) -> (kind: Int, point: SIMD3<Float>)? {
        let faction = context.faction
        let bases = buildingCount(kind: 0, faction: faction)
        let barracks = buildingCount(kind: 1, faction: faction)
        let towers = buildingCount(kind: 2, faction: faction)
        let used = factionUsedPopulation(faction)
        let cap = factionPopulationCaps[faction]
        let anchor = enemyBuildAnchor(faction: faction, fallback: context.rallyPoint)

        if bases == 0 { return (0, anchor) }
        if used >= cap - 6, bases < 3 { return (0, anchor) }
        if context.features[3] > 0.55, towers < bases + 2 {
            return (2, enemyDefensivePoint(faction: faction, fallback: anchor))
        }
        if barracks == 0 || (context.enemyUnits.count > barracks * 16 && barracks < 4) {
            return (1, anchor)
        }
        if towers == 0 { return (2, enemyDefensivePoint(faction: faction, fallback: anchor)) }
        return nil
    }

    func placeEnemyBuilding(kind: Int, faction: Int, near point: SIMD3<Float>) -> Bool {
        ensureFaction(faction)
        guard buildings.count < Renderer.maxBuildingCount,
              factionCanPay(Renderer.buildingCost[kind], faction: faction),
              let cell = nearestBuildCell(to: point) else { return false }
        payFactionCost(Renderer.buildingCost[kind], faction: faction)
        var building = Building(position: Renderer.cellCenter(cell), kind: kind)
        building.faction = faction
        building.enemy = isHostileToPlayer(faction)
        building.health = 0.75
        buildings.append(building)
        if kind == 0 { factionPopulationCaps[faction] += Renderer.populationUpgradeAmount }
        refreshBlockedCells()
        rebuildFlows()
        minimap?.needsDisplay = true
        return true
    }

    func updateEnemyProduction(faction: Int, context: EnemyAIContext) -> Bool {
        ensureFaction(faction)
        var changed = false
        for i in buildings.indices where buildings[i].faction == faction && buildings[i].health > 0 {
            guard buildings[i].productionQueue.count < 2,
                  factionUsedPopulation(faction) < factionPopulationCaps[faction],
                  let kind = enemyUnitToProduce(building: i, context: context),
                  factionCanPay(Renderer.unitCost[kind], faction: faction) else { continue }
            payFactionCost(Renderer.unitCost[kind], faction: faction)
            buildings[i].productionQueue.append(kind)
            if buildings[i].productionQueue.count == 1 {
                buildings[i].productionTimer = unitBuildTime(kind, in: i)
            }
            changed = true
        }
        return changed
    }

    func enemyUnitToProduce(building index: Int, context: EnemyAIContext) -> Int? {
        let produces = Renderer.buildingProduces[buildings[index].kind]
        let faction = context.faction
        if produces.contains(Renderer.workerKind), unitCount(kind: Renderer.workerKind, faction: faction) < 10 {
            return Renderer.workerKind
        }
        if produces.contains(2), context.features[5] > 0.25 { return 2 }
        if produces.contains(1) { return 1 }
        if produces.contains(3), unitCount(kind: 3, faction: faction) < max(2, context.enemyUnits.count / 8) { return 3 }
        return nil
    }

    func addEnemyIncome(faction: Int) {
        ensureFaction(faction)
        let workers = unitCount(kind: Renderer.workerKind, faction: faction)
        let bases = buildingCount(kind: 0, faction: faction)
        let barracks = buildingCount(kind: 1, faction: faction)
        let towers = buildingCount(kind: 2, faction: faction)
        factionResourceStock[faction][Renderer.food] += 8 + workers * 2 + bases * 4
        factionResourceStock[faction][Renderer.wood] += 10 + workers + bases * 5
        factionResourceStock[faction][Renderer.stone] += 4 + barracks * 4 + towers
        factionResourceStock[faction][Renderer.gold] += 2 + towers * 2
    }

    func activeEnemyFactions() -> [Int] {
        var active: Set<Int> = [Renderer.firstEnemyFaction]
        for unit in units where unit.health > 0 && isHostileToPlayer(unit.faction) {
            active.insert(unit.faction)
        }
        for building in buildings where building.health > 0 && isHostileToPlayer(building.faction) {
            active.insert(building.faction)
        }
        return active.sorted()
    }

    func ensureFaction(_ faction: Int) {
        guard faction >= 0 else { return }
        while factionTeams.count <= faction { factionTeams.append(1) }
        while factionResourceStock.count <= faction { factionResourceStock.append(Renderer.enemyStartingResources) }
        while factionPopulationCaps.count <= faction { factionPopulationCaps.append(Renderer.enemyStartingPopulationCap) }
        while factionBuildTimers.count <= faction { factionBuildTimers.append(4) }
    }

    func team(for faction: Int) -> Int {
        faction >= 0 && faction < factionTeams.count ? factionTeams[faction] : 1
    }

    func factionsAreHostile(_ a: Int, _ b: Int) -> Bool {
        team(for: a) != team(for: b)
    }

    func isHostileToPlayer(_ faction: Int) -> Bool {
        factionsAreHostile(faction, Renderer.playerFaction)
    }

    func isPlayerFaction(_ faction: Int) -> Bool {
        faction == Renderer.playerFaction
    }

    func factionCanPay(_ cost: [Int], faction: Int) -> Bool {
        ensureFaction(faction)
        for i in 0..<Renderer.resourceTypeCount where factionResourceStock[faction][i] < cost[i] {
            return false
        }
        return true
    }

    func payFactionCost(_ cost: [Int], faction: Int) {
        ensureFaction(faction)
        for i in 0..<Renderer.resourceTypeCount {
            factionResourceStock[faction][i] -= cost[i]
        }
    }

    func factionUsedPopulation(_ faction: Int) -> Int {
        liveUnitCount(faction: faction) + queuedPopulation(faction: faction)
    }

    func liveUnitCount(faction: Int) -> Int {
        units.reduce(0) { $0 + ($1.faction == faction && $1.health > 0 ? 1 : 0) }
    }

    func queuedPopulation(faction: Int) -> Int {
        buildings.reduce(0) { $0 + ($1.faction == faction && $1.health > 0 ? $1.productionQueue.count : 0) }
    }

    func unitCount(kind: Int, faction: Int) -> Int {
        units.reduce(0) { $0 + ($1.faction == faction && $1.health > 0 && $1.kind == kind ? 1 : 0) }
    }

    func buildingCount(kind: Int, faction: Int) -> Int {
        buildings.reduce(0) { $0 + ($1.faction == faction && $1.health > 0 && $1.kind == kind ? 1 : 0) }
    }

    func enemyBuildAnchor(faction: Int, fallback: SIMD3<Float>) -> SIMD3<Float> {
        var total = SIMD3<Float>(0, 0, 0)
        var count: Float = 0
        for building in buildings where building.faction == faction && building.health > 0 {
            total += building.position
            count += 1
        }
        for unit in units where unit.faction == faction && unit.health > 0 && unit.garrisonedIn < 0 {
            total += unit.position
            count += 1
        }
        return count > 0 ? total / count : fallback
    }

    func enemyDefensivePoint(faction: Int, fallback: SIMD3<Float>) -> SIMD3<Float> {
        var best = fallback
        var bestDistance: Float = 999 * 999
        for building in buildings where building.faction == faction && building.health > 0 {
            let distance = nearestHostileDistance(from: building.position, faction: faction)
            if distance < bestDistance {
                best = building.position
                bestDistance = distance
            }
        }
        return best
    }

    func movingOrderBlockedCells() -> Set<Int> {
        var blocked = blockedCells
        for unit in units where unit.health > 0 && unit.garrisonedIn < 0 && unit.goal < 0 {
            blocked.insert(Renderer.cellFor(unit.position))
            if let next = unit.path.first { blocked.insert(Renderer.cellFor(next)) }
        }
        return blocked
    }

    func removeUnusedFlows() {
        var active = Set<Int>()
        for unit in units where unit.health > 0 && unit.garrisonedIn < 0 && unit.goal >= 0 {
            active.insert(unit.order)
        }
        for order in Array(flows.keys) where !active.contains(order) {
            flows[order] = nil
            flowSignatures[order] = nil
        }
    }

    func learnEnemyPolicy(from context: EnemyAIContext) {
        guard enemyAI.hasLastDecision else { return }
        let reward =
            Float(enemyAI.lastPlayerUnits - context.playerUnits) * 0.20 +
            Float(context.enemyUnits.count - enemyAI.lastEnemyUnits) * 0.70 +
            (context.enemyHealth - enemyAI.lastEnemyHealth) * 1.20 +
            (enemyAI.lastBuildingHealth - context.buildingHealth) * 1.50
        let clampedReward = clamp(reward, -1, 1)
        guard abs(clampedReward) > 0.01 else { return }

        for i in 0..<EnemyAIState.featureCount {
            let value = enemyAI.weights[enemyAI.lastAction][i] + Renderer.enemyLearningRate * clampedReward * enemyAI.lastFeatures[i]
            enemyAI.weights[enemyAI.lastAction][i] = clamp(value, -2, 2)
        }
    }

    func bestWorkerTarget(playerUnits: [Int], enemies: [Int]) -> Int {
        var best = -1
        var bestScore = -Float.greatestFiniteMagnitude
        for i in playerUnits where units[i].kind == Renderer.workerKind {
            let enemyDistance = nearestDistance(from: units[i].position, to: enemies)
            let buildingDistance = nearestLiveBuildingDistance(from: units[i].position, faction: units[i].faction)
            let allies = nearbyPlayerCount(around: units[i].position, range: 7)
            let score = buildingDistance * 0.05 - enemyDistance * 0.03 - Float(allies) * 0.18 + (1 - units[i].health) * 1.8
            if score > bestScore {
                best = i
                bestScore = score
            }
        }
        return best
    }

    func bestArmyTarget(playerUnits: [Int], enemies: [Int]) -> Int {
        var best = -1
        var bestScore = -Float.greatestFiniteMagnitude
        for i in playerUnits {
            let enemyDistance = nearestDistance(from: units[i].position, to: enemies)
            let allies = nearbyPlayerCount(around: units[i].position, range: 6)
            let kindBonus: Float = units[i].kind == Renderer.workerKind ? -0.30 : 0.35
            let score = kindBonus - enemyDistance * 0.035 - Float(allies) * 0.20 + (1 - units[i].health) * 2.0
            if score > bestScore {
                best = i
                bestScore = score
            }
        }
        return best
    }

    func bestBuildingTarget(enemies: [Int], faction: Int) -> Int {
        var best = -1
        var bestScore = -Float.greatestFiniteMagnitude
        for i in buildings.indices where buildings[i].health > 0 && factionsAreHostile(buildings[i].faction, faction) {
            let enemyDistance = nearestDistance(from: buildings[i].position, to: enemies)
            let kindBonus: Float = buildings[i].kind == 0 ? 0.25 : 0
            let score = kindBonus + (1 - buildings[i].health) * 1.6 - enemyDistance * 0.018
            if score > bestScore {
                best = i
                bestScore = score
            }
        }
        return best
    }

    func exposedWorkerSignal(playerUnits: [Int], enemies: [Int]) -> Float {
        var exposed = 0
        for i in playerUnits where units[i].kind == Renderer.workerKind {
            let buildingDistance = nearestLiveBuildingDistance(from: units[i].position, faction: units[i].faction)
            let enemyDistance = nearestDistance(from: units[i].position, to: enemies)
            if buildingDistance > 11 && enemyDistance < 42 { exposed += 1 }
        }
        return clamp(Float(exposed) / 8, 0, 1)
    }

    func weakestBuildingSignal() -> Float {
        var weakness: Float = 0
        for building in buildings where building.health > 0 && !building.enemy {
            weakness = max(weakness, 1 - building.health)
        }
        return weakness
    }

    func nearbyPlayerThreat(around enemies: [Int]) -> Int {
        var threatened = 0
        for i in units.indices where isMobileAlive(i) && !isHostileToPlayer(units[i].faction) {
            if nearestDistance(from: units[i].position, to: enemies) < 16 {
                threatened += 1
            }
        }
        return threatened
    }

    func nearbyPlayerCount(around point: SIMD3<Float>, range: Float) -> Int {
        var count = 0
        let rangeSquared = range * range
        for i in units.indices where isMobileAlive(i) && !isHostileToPlayer(units[i].faction) {
            if distanceSquared(units[i].position, point) <= rangeSquared {
                count += 1
                if count >= 12 { return count }
            }
        }
        return count
    }

    func averageHealth(_ indices: [Int]) -> Float {
        guard !indices.isEmpty else { return 0 }
        var total: Float = 0
        for i in indices { total += units[i].health }
        return total / Float(indices.count)
    }

    func liveHostileBuildingHealth(for faction: Int) -> Float {
        var total: Float = 0
        for building in buildings where building.health > 0 && factionsAreHostile(building.faction, faction) { total += building.health }
        return total
    }

    func nearestLiveBuildingDistance(from point: SIMD3<Float>, faction: Int) -> Float {
        var best: Float = 999 * 999
        for building in buildings where building.health > 0 && building.faction == faction {
            best = min(best, distanceSquared(point, building.position))
        }
        return sqrt(best)
    }

    func nearestHostileDistance(from point: SIMD3<Float>, faction: Int) -> Float {
        var best: Float = 999 * 999
        for i in units.indices where isMobileAlive(i) && factionsAreHostile(units[i].faction, faction) {
            best = min(best, distanceSquared(point, units[i].position))
        }
        return best
    }

    func nearestDistance(from point: SIMD3<Float>, to indices: [Int]) -> Float {
        var best: Float = 999 * 999
        for i in indices where units[i].health > 0 {
            best = min(best, distanceSquared(point, units[i].position))
        }
        return sqrt(best)
    }

    func distanceSquared(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let delta = a - b
        return delta.x * delta.x + delta.z * delta.z
    }

    func enemyRallyPoint(faction: Int) -> SIMD3<Float> {
        let offset = max(0, faction - Renderer.firstEnemyFaction) * 18
        let x = min(Renderer.gridSize - 18, 142 + offset)
        let z = max(18, 118 - offset)
        let rallyCell = Renderer.index(x: x, z: z)
        if let cell = nearestFreeCell(to: rallyCell, reserved: blockedCells) {
            return Renderer.cellCenter(cell)
        }
        return Renderer.cellCenter(rallyCell)
    }

    func isMobileAlive(_ i: Int) -> Bool {
        units.indices.contains(i) && units[i].health > 0 && units[i].garrisonedIn < 0
    }

    func dot(_ weights: [Float], _ features: [Float]) -> Float {
        var score: Float = 0
        for i in 0..<min(weights.count, features.count) {
            score += weights[i] * features[i]
        }
        return score
    }

    func clamp(_ value: Float, _ low: Float, _ high: Float) -> Float {
        min(high, max(low, value))
    }
}

import Foundation
import MiniRTSCore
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
        if enemyAttackTimer > 0 { enemyAttackTimer -= dt }
        enemyAI.thinkTimer -= dt
        guard enemyAI.thinkTimer <= 0 else { return false }
        enemyAI.thinkTimer = aiDifficulty.thinkInterval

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
        updateEnemyTrade()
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

        let soldiers = context.healthyEnemies.filter { units[$0].kind != Renderer.workerKind }
        let laborers  = context.healthyEnemies.filter { units[$0].kind == Renderer.workerKind }

        if !laborers.isEmpty {
            changed = setEnemyGroup(laborers, faction: context.faction, target: context.rallyPoint, attackMove: false) || changed
        }

        let attackers = soldiers
        let canAttack = attackers.count >= aiDifficulty.minMilitaryForAttack && enemyAttackTimer <= 0

        guard !attackers.isEmpty else {
            return setEnemyGroup(context.enemyUnits, faction: context.faction, target: context.rallyPoint, attackMove: false) || changed
        }

        guard canAttack else {
            changed = setEnemyGroup(attackers, faction: context.faction, target: context.rallyPoint, attackMove: false) || changed
            return changed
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
            units[i].constructionTarget = -1
            units[i].workAnimation = UnitWorkAnimation.none.rawValue
        }
        rebuildFlows()
        return true
    }

    func updateEnemyConstruction(_ context: EnemyAIContext) -> Bool {
        let faction = context.faction
        ensureFaction(faction)
        factionBuildTimers[faction] -= aiDifficulty.thinkInterval
        guard factionBuildTimers[faction] <= 0,
              let plan = enemyBuildPlan(context),
              placeEnemyBuilding(kind: plan.kind, faction: faction, near: plan.point) else { return false }
        factionBuildTimers[faction] = (plan.kind == 2 ? 7.0 : 10.0) * aiDifficulty.buildTimerMultiplier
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
        for i in buildings.indices where buildings[i].faction == faction && buildingIsComplete(i) {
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
        let mult = aiDifficulty.incomeMultiplier
        factionResourceStock[faction][Renderer.food] += Int(Float(8 + workers * 2 + bases * 4) * mult)
        factionResourceStock[faction][Renderer.wood] += Int(Float(10 + workers + bases * 5) * mult)
        factionResourceStock[faction][Renderer.stone] += Int(Float(4 + barracks * 4 + towers) * mult)
        factionResourceStock[faction][Renderer.gold] += Int(Float(2 + towers * 2) * mult)
    }

    func activeEnemyFactions() -> [Int] {
        var active: Set<Int> = [1, 2, 3]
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
        if faction < factionTeams.count,
           faction < factionRelations.count,
           faction < factionResourceStock.count,
           faction < factionPopulationCaps.count,
           faction < factionBuildTimers.count {
            return
        }
        while factionTeams.count <= faction { factionTeams.append(1) }
        while factionRelations.count <= faction {
            var row: [DiplomaticStatus] = []
            for _ in 0..<factionRelations.count { row.append(.neutral) }
            row.append(.allied)
            factionRelations.append(row)
            for i in 0..<factionRelations.count - 1 { factionRelations[i].append(.neutral) }
        }
        if factionResourceStock.count <= faction {
            let resources = Renderer.enemyStartingResources.map { Int(Float($0) * aiDifficulty.startingResourcesMultiplier) }
            while factionResourceStock.count <= faction { factionResourceStock.append(resources) }
        }
        while factionPopulationCaps.count <= faction { factionPopulationCaps.append(aiDifficulty.startingPopulationCap) }
        while factionBuildTimers.count <= faction { factionBuildTimers.append(4 * aiDifficulty.buildTimerMultiplier) }
    }

    func team(for faction: Int) -> Int {
        faction >= 0 && faction < factionTeams.count ? factionTeams[faction] : 1
    }

    func relation(between a: Int, _ b: Int) -> DiplomaticStatus {
        guard a >= 0, b >= 0 else { return .hostile }
        let highestFaction = max(a, b)
        ensureFaction(highestFaction)
        guard a < factionRelations.count, b < factionRelations[a].count else { return a == b ? .allied : .hostile }
        return factionRelations[a][b]
    }

    func factionsAreHostile(_ a: Int, _ b: Int) -> Bool {
        guard a >= 0, b >= 0 else { return true }
        let highestFaction = max(a, b)
        ensureFaction(highestFaction)
        guard a < factionRelations.count,
              b < factionRelations.count,
              b < factionRelations[a].count,
              a < factionRelations[b].count else { return a != b }
        return factionRelations[a][b].canAttack || factionRelations[b][a].canAttack
    }

    func isHostileToPlayer(_ faction: Int) -> Bool {
        factionsAreHostile(faction, Renderer.playerFaction)
    }

    func isPlayerFaction(_ faction: Int) -> Bool {
        faction == Renderer.playerFaction
    }

    func setPlayerRelation(with faction: Int, to status: DiplomaticStatus) {
        guard faction != Renderer.playerFaction else { return }
        if usesSharedGameplay {
            submitGameplayCommand(MultiplayerCommand(
                kind: "relation",
                target: faction,
                command: status.rawValue
            ))
            return
        }
        ensureFaction(faction)
        factionRelations[Renderer.playerFaction][faction] = status
        factionRelations[faction][Renderer.playerFaction] = status
        if status == .hostile {
            tributeAgreements.removeAll {
                ($0.payer == Renderer.playerFaction && $0.recipient == faction) ||
                    ($0.payer == faction && $0.recipient == Renderer.playerFaction)
            }
            diplomacyMessage = "Guerra dichiarata a " + factionProfile(for: faction).name + ". I tributi sono cessati."
        }
        for index in units.indices {
            units[index].enemy = isHostileToPlayer(units[index].faction)
            if units[index].faction != Renderer.playerFaction { units[index].selected = false }
        }
        for index in buildings.indices {
            buildings[index].enemy = isHostileToPlayer(buildings[index].faction)
            if buildings[index].faction != Renderer.playerFaction { buildings[index].selected = false }
        }
        rebuildUnitGrid()
        fogBufferDirty = true
        minimapTextureDirty = true
        minimap?.needsDisplay = true
        unitSummary?.needsDisplay = true
    }

    func proposeDiplomaticAgreement(
        with faction: Int,
        desiredRelation: DiplomaticStatus?,
        offerMap: Bool,
        requestMap: Bool,
        offerTribute: Bool,
        requestTribute: Bool,
        offerKind: Int,
        offerAmount: Int,
        requestKind: Int,
        requestAmount: Int
    ) -> String {
        var flags = 0
        if offerMap { flags |= GameDiplomacyProposalFlag.offerMapInformation }
        if requestMap { flags |= GameDiplomacyProposalFlag.requestMapInformation }
        if offerTribute { flags |= GameDiplomacyProposalFlag.offerRegularTribute }
        if requestTribute { flags |= GameDiplomacyProposalFlag.requestRegularTribute }
        guard flags > 0 || desiredRelation != nil else { return "Aggiungi almeno un termine alla proposta." }
        guard !offerTribute || (10...500).contains(offerAmount),
              !requestTribute || (10...500).contains(requestAmount) else {
            return "I tributi devono essere compresi tra 10 e 500 risorse."
        }
        if usesSharedGameplay {
            submitGameplayCommand(MultiplayerCommand(
                kind: "diplomacy",
                units: [offerKind, offerAmount, requestKind, requestAmount, flags],
                target: faction,
                command: desiredRelation?.rawValue ?? -1
            ))
            return "Il messaggero è partito; attendi la risposta della fazione."
        }
        ensureFaction(faction)
        guard !offerTribute || factionResourceStock[Renderer.playerFaction][offerKind] >= offerAmount,
              !requestTribute || factionResourceStock[faction][requestKind] >= requestAmount else {
            return "La proposta non è sostenibile con le risorse disponibili."
        }
        var score: Int
        switch relation(between: Renderer.playerFaction, faction) {
        case .allied: score = 80
        case .neutral: score = 20
        case .hostile: score = -60
        }
        if desiredRelation == .allied && relation(between: Renderer.playerFaction, faction) != .allied { score -= 90 }
        if desiredRelation == .neutral && relation(between: Renderer.playerFaction, faction) == .hostile { score -= 45 }
        if offerMap { score += 80 }
        if requestMap { score -= 80 }
        if offerTribute { score += tributeDiplomaticValue(kind: offerKind, amount: offerAmount) }
        if requestTribute { score -= tributeDiplomaticValue(kind: requestKind, amount: requestAmount) }
        let name = factionProfile(for: faction).name
        guard score >= 0 else {
            diplomacyMessage = name + " rifiuta: le concessioni non compensano le richieste."
            return diplomacyMessage
        }
        if let desiredRelation { setPlayerRelation(with: faction, to: desiredRelation) }
        if offerMap { shareMapInformation(from: Renderer.playerFaction, with: faction) }
        if requestMap { shareMapInformation(from: faction, with: Renderer.playerFaction) }
        if offerTribute { setTribute(from: Renderer.playerFaction, to: faction, kind: offerKind, amount: offerAmount) }
        if requestTribute { setTribute(from: faction, to: Renderer.playerFaction, kind: requestKind, amount: requestAmount) }
        diplomacyMessage = name + " accetta. Il nuovo accordo è in vigore."
        return diplomacyMessage
    }

    func updateRegularTributes() -> Bool {
        guard !tributeAgreements.isEmpty else { return false }
        var changed = false
        for index in tributeAgreements.indices.reversed() {
            let agreement = tributeAgreements[index]
            guard frameIndex >= agreement.nextPaymentFrame else { continue }
            ensureFaction(max(agreement.payer, agreement.recipient))
            if factionsAreHostile(agreement.payer, agreement.recipient) ||
                factionResourceStock[agreement.payer][agreement.resourceKind] < agreement.amount {
                tributeAgreements.remove(at: index)
                diplomacyMessage = "Un tributo regolare è cessato per guerra o insolvenza."
                changed = true
                continue
            }
            factionResourceStock[agreement.payer][agreement.resourceKind] -= agreement.amount
            factionResourceStock[agreement.recipient][agreement.resourceKind] += agreement.amount
            tributeAgreements[index].nextPaymentFrame = agreement.nextPaymentFrame + 3_600
            changed = true
        }
        if changed {
            resourceStock = factionResourceStock[Renderer.playerFaction]
            resourceBar?.needsDisplay = true
        }
        return changed
    }

    func activeTribute(from payer: Int, to recipient: Int) -> GameTributeAgreement? {
        tributeAgreements.first { $0.payer == payer && $0.recipient == recipient }
    }

    func hasMapInformation(from source: Int, recipient: Int = Renderer.playerFaction) -> Bool {
        factionMapKnowledge.indices.contains(recipient) && factionMapKnowledge[recipient] & (1 << source) != 0
    }

    private func tributeDiplomaticValue(kind: Int, amount: Int) -> Int {
        let weights = [1, 1, 2, 3]
        return amount * weights[kind] * 3 / 5
    }

    private func setTribute(from payer: Int, to recipient: Int, kind: Int, amount: Int) {
        tributeAgreements.removeAll { $0.payer == payer && $0.recipient == recipient }
        tributeAgreements.append(GameTributeAgreement(
            payer: payer,
            recipient: recipient,
            resourceKind: kind,
            amount: amount,
            nextPaymentFrame: frameIndex + 3_600
        ))
    }

    private func shareMapInformation(from source: Int, with recipient: Int) {
        guard factionMapKnowledge.indices.contains(recipient) else { return }
        factionMapKnowledge[recipient] |= 1 << source
        guard recipient == Renderer.playerFaction else { return }
        for unit in units where unit.health > 0 && unit.faction == source {
            revealDiplomaticMap(around: unit.position, radius: Renderer.sightRadius)
        }
        for building in buildings where building.health > 0 && building.faction == source {
            revealDiplomaticMap(around: building.position, radius: Renderer.buildingSightRadius)
        }
        fogBufferDirty = true
        minimapTextureDirty = true
        minimap?.needsDisplay = true
    }

    private func revealDiplomaticMap(around position: SIMD3<Float>, radius: Int) {
        let center = Renderer.fogIndex(forCell: Renderer.cellFor(position))
        let centerX = center % Renderer.fogTextureSize
        let centerZ = center / Renderer.fogTextureSize
        let fogRadius = max(1, radius / Renderer.fogTextureScale)
        for z in max(0, centerZ - fogRadius)...min(Renderer.fogTextureSize - 1, centerZ + fogRadius) {
            for x in max(0, centerX - fogRadius)...min(Renderer.fogTextureSize - 1, centerX + fogRadius) {
                let dx = x - centerX
                let dz = z - centerZ
                if dx * dx + dz * dz <= fogRadius * fogRadius { markFogExplored(z * Renderer.fogTextureSize + x) }
            }
        }
    }

    func quickTrade(with faction: Int) -> String {
        let playerKinds = resourceStock.indices.sorted { resourceStock[$0] > resourceStock[$1] }
        guard let sendKind = playerKinds.first else { return "Nessuna risorsa disponibile." }
        let receiveKind = (sendKind + 1) % Renderer.resourceTypeCount
        return tradeOffer(
            with: faction, sendKind: sendKind, sendAmount: 50,
            receiveKind: receiveKind, receiveAmount: tradeReceiveLimit(for: 50)
        )
    }

    func hasCompletedMarket(faction: Int = Renderer.playerFaction) -> Bool {
        buildings.indices.contains {
            buildings[$0].faction == faction && buildings[$0].kind == Renderer.marketKind
                && buildingIsComplete($0)
        }
    }

    func tradeReceiveLimit(for offeredAmount: Int) -> Int {
        let rate: Float = technologyIsResearched(Renderer.technologyGlassblowing) ? 1 : 0.8
        return Int((Float(max(0, offeredAmount)) * rate).rounded(.down))
    }

    func tradeOffer(
        with faction: Int, sendKind: Int, sendAmount: Int,
        receiveKind: Int, receiveAmount: Int
    ) -> String {
        guard hasCompletedMarket() else { return "Costruisci e completa un Mercato per commerciare." }
        guard relation(between: Renderer.playerFaction, faction).canTrade else {
            return "Serve un'alleanza per commerciare."
        }
        guard (0..<Renderer.resourceTypeCount).contains(sendKind),
              (0..<Renderer.resourceTypeCount).contains(receiveKind), sendKind != receiveKind,
              sendAmount > 0, receiveAmount > 0 else { return "L'offerta non è valida." }
        guard receiveAmount <= tradeReceiveLimit(for: sendAmount) else {
            return "La controfferta supera il valore accettabile."
        }
        ensureFaction(faction)
        guard resourceStock[sendKind] >= sendAmount else {
            return "Non hai abbastanza \(Renderer.resourceNames[sendKind])."
        }
        guard factionResourceStock[faction][receiveKind] >= receiveAmount else {
            return "\(factionProfile(for: faction).name) non dispone della quantità richiesta."
        }
        if usesSharedGameplay {
            submitGameplayCommand(MultiplayerCommand(
                kind: "trade",
                units: [sendKind, sendAmount, receiveKind, receiveAmount],
                target: faction
            ))
            return "Proposta inviata: lo scambio sarà registrato nello stato condiviso."
        }
        var send = Array(repeating: 0, count: Renderer.resourceTypeCount)
        var receive = Array(repeating: 0, count: Renderer.resourceTypeCount)
        send[sendKind] = sendAmount
        receive[receiveKind] = receiveAmount
        factionResourceStock[Renderer.playerFaction] = resourceStock
        guard tradeResources(
            from: Renderer.playerFaction, to: faction, send: send, receive: receive
        ) else { return "Scambio non disponibile." }
        resourceStock = factionResourceStock[Renderer.playerFaction]
        resourceBar?.needsDisplay = true
        return "Accordo concluso: \(sendAmount) \(Renderer.resourceNames[sendKind]) per \(receiveAmount) \(Renderer.resourceNames[receiveKind])."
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

    func tradeResources(from sender: Int, to receiver: Int, send: [Int], receive: [Int]) -> Bool {
        guard sender != receiver, relation(between: sender, receiver).canTrade || relation(between: receiver, sender).canTrade else { return false }
        if sender == Renderer.playerFaction || receiver == Renderer.playerFaction {
            guard hasCompletedMarket() else { return false }
        }
        guard send.count == Renderer.resourceTypeCount, receive.count == Renderer.resourceTypeCount,
              send.allSatisfy({ $0 >= 0 }), receive.allSatisfy({ $0 >= 0 }) else { return false }
        guard factionCanPay(send, faction: sender), factionCanPay(receive, faction: receiver) else { return false }
        for i in 0..<Renderer.resourceTypeCount {
            guard factionResourceStock[sender][i] <= MultiplayerProtocol.maxResourceAmount - receive[i],
                  factionResourceStock[receiver][i] <= MultiplayerProtocol.maxResourceAmount - send[i] else { return false }
        }
        payFactionCost(send, faction: sender)
        payFactionCost(receive, faction: receiver)
        for i in 0..<Renderer.resourceTypeCount {
            factionResourceStock[sender][i] += receive[i]
            factionResourceStock[receiver][i] += send[i]
        }
        return true
    }

    func updateEnemyTrade() {
        for faction in activeEnemyFactions() {
            ensureFaction(faction)
            let stock = factionResourceStock[faction]
            let shortage = zip(stock, [80, 60, 40, 20]).enumerated().filter { $0.element.0 < $0.element.1 }
            let surplus  = zip(stock, [200, 200, 100, 60]).enumerated().filter { $0.element.0 > $0.element.1 }
            guard !shortage.isEmpty, !surplus.isEmpty else { continue }
            for partner in activeEnemyFactions() where partner != faction && relation(between: faction, partner).canTrade {
                ensureFaction(partner)
                let partnerStock = factionResourceStock[partner]
                for s in shortage {
                    for p in surplus {
                        let needed = max(0, 80 - stock[s.offset])
                        let available = max(0, partnerStock[s.offset] - 80)
                        let amount = min(needed, available, 30)
                        guard amount > 0 else { continue }
                        let cost = Int(Float(amount) * 1.2)
                        guard partnerStock[p.offset] >= cost else { continue }
                        factionResourceStock[faction][s.offset] += amount
                        factionResourceStock[partner][s.offset] -= amount
                        factionResourceStock[partner][p.offset] += amount
                        factionResourceStock[faction][p.offset] -= amount
                    }
                }
            }
        }
    }

    func factionUsedPopulation(_ faction: Int) -> Int {
        liveUnitCount(faction: faction) + queuedPopulation(faction: faction)
    }

    func liveUnitCount(faction: Int) -> Int {
        units.reduce(0) { $0 + ($1.faction == faction && $1.health > 0 ? 1 : 0) }
    }

    func queuedPopulation(faction: Int) -> Int {
        buildings.reduce(0) {
            $0 + ($1.faction == faction && $1.health > 0 && $1.constructionProgress >= 1 ? $1.productionQueue.count : 0)
        }
    }

    func unitCount(kind: Int, faction: Int) -> Int {
        units.reduce(0) { $0 + ($1.faction == faction && $1.health > 0 && $1.kind == kind ? 1 : 0) }
    }

    func buildingCount(kind: Int, faction: Int) -> Int {
        buildings.reduce(0) {
            $0 + ($1.faction == faction && $1.health > 0 && $1.constructionProgress >= 1 && $1.kind == kind ? 1 : 0)
        }
    }

    func enemyBuildAnchor(faction: Int, fallback: SIMD3<Float>) -> SIMD3<Float> {
        var total = SIMD3<Float>(0, 0, 0)
        var count: Float = 0
        for building in buildings where building.faction == faction && building.health > 0 && building.constructionProgress >= 1 {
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
            let value = enemyAI.weights[enemyAI.lastAction][i] + aiDifficulty.learningRate * clampedReward * enemyAI.lastFeatures[i]
            enemyAI.weights[enemyAI.lastAction][i] = clamp(value, -2, 2)
        }
    }

    func bestWorkerTarget(playerUnits: [Int], enemies: [Int]) -> Int {
        var best = -1
        var bestScore = -Float.greatestFiniteMagnitude
        for i in playerUnits where units[i].kind == Renderer.workerKind {
            let enemyDistance = nearestDistance(from: units[i].position, to: enemies)
            if enemyDistance > aiDifficulty.attackDistanceThreshold { continue }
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
            if enemyDistance > aiDifficulty.attackDistanceThreshold { continue }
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
            if enemyDistance > aiDifficulty.attackDistanceThreshold { continue }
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
        let index = faction - Renderer.firstEnemyFaction
        let corners: [(Int, Int)] = [(182, 182), (10, 182), (182, 10)]
        let (cx, cz) = corners[max(0, min(corners.count - 1, index))]
        let x = max(8, min(Renderer.gridSize - 8, cx))
        let z = max(8, min(Renderer.gridSize - 8, cz))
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

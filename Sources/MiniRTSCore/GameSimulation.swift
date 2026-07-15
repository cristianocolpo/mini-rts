import Foundation

public enum GameMatchState: Equatable, Sendable {
    case running
    case finished(reason: String)
}

public final class GameSimulation {
    public static let fixedTick: Float = 1.0 / 60.0

    public private(set) var terrainHeights: [Int]
    public private(set) var terrainWater: [Bool]
    public private(set) var terrainObstacles: [Int]
    public private(set) var obstacleCells: [Int]
    public private(set) var buildingCells: [Int]
    public private(set) var resourceCells: [Int]
    public private(set) var blockedCells: Set<Int>
    public private(set) var units: [GameUnit]
    public private(set) var buildings: [GameBuilding]
    public private(set) var resourceNodes: [GameResourceNode]
    public private(set) var resourceStock: [Int]
    public private(set) var factionResourceStock: [[Int]]
    public private(set) var factionPopulationCaps: [Int]
    public private(set) var factionTeams: [Int]
    public private(set) var unitUpgradeLevels: [Int]
    public private(set) var populationCap: Int
    public private(set) var frame = 0
    public private(set) var match: GameMatchState = .running
    public private(set) var isReplica = false

    public var enemyAIEnabled = true
    public var aiDifficulty: GameAIDifficulty

    private var accumulator: Float = 0
    private var pendingCommands: [MultiplayerCommand] = []
    private var flows: [Int: [Int]] = [:]
    private var flowsDirty = true
    private var nextOrder = 1
    private var nextConstructionGroup = 1
    private var buildingIncomeTimer: Float = 0
    private var enemyThinkTimer: Float
    private var enemyAttackTimer: Float

    public init(
        initialUnitCount: Int = GameRules.defaultUnitCount,
        aiDifficulty: GameAIDifficulty = .medio
    ) {
        let world = GameWorldBuilder.makeWorld(initialUnitCount: initialUnitCount)
        terrainHeights = world.terrainHeights
        terrainWater = world.terrainWater
        terrainObstacles = world.terrainObstacles
        obstacleCells = world.obstacleCells
        buildingCells = world.buildingCells
        resourceCells = world.resourceCells
        blockedCells = world.blockedCells
        units = world.units
        buildings = world.buildings
        resourceNodes = world.resources
        resourceStock = Array(repeating: 0, count: GameRules.resourceTypeCount)
        let enemyResources = GameRules.enemyStartingResources.map {
            Int(Float($0) * aiDifficulty.startingResourcesMultiplier)
        }
        factionResourceStock = [resourceStock, enemyResources, enemyResources, enemyResources]
        populationCap = max(
            GameRules.startingPopulationCap,
            units.filter { $0.faction == GameRules.playerFaction && $0.health > 0 }.count + 20
        )
        factionPopulationCaps = [
            populationCap,
            aiDifficulty.startingPopulationCap,
            aiDifficulty.startingPopulationCap,
            aiDifficulty.startingPopulationCap
        ]
        factionTeams = [0, 1, 1, 1]
        unitUpgradeLevels = Array(repeating: 1, count: GameRules.unitTypeCount)
        self.aiDifficulty = aiDifficulty
        enemyThinkTimer = aiDifficulty.thinkInterval
        enemyAttackTimer = aiDifficulty.attackDelay
    }

    public func apply(_ command: MultiplayerCommand) {
        guard !isReplica, command.isValid, pendingCommands.count < 1_024 else { return }
        pendingCommands.append(command)
    }

    public func step(dt: Float) {
        guard !isReplica, dt.isFinite, dt > 0, match == .running else { return }
        accumulator += min(dt, 0.25)
        while accumulator + 0.000_001 >= Self.fixedTick, match == .running {
            accumulator -= Self.fixedTick
            tick()
        }
    }

    public func step() {
        guard !isReplica, match == .running else { return }
        tick()
    }

    public func makeSnapshot() -> MultiplayerSnapshot {
        MultiplayerSnapshot(
            frame: frame,
            units: units.map {
                MultiplayerUnitState(
                    x: $0.position.x, y: $0.position.y, z: $0.position.z,
                    kind: $0.kind, health: $0.health, enemy: $0.enemy, faction: $0.faction,
                    goal: $0.goal, order: $0.order, attackMove: $0.attackMove,
                    attackTarget: $0.attackTarget, holdPosition: $0.holdPosition,
                    patrolStart: $0.patrolStart, patrolEnd: $0.patrolEnd,
                    resourceTarget: $0.resourceTarget, carrying: $0.carrying,
                    carryingKind: $0.carryingKind, returningResource: $0.returningResource,
                    garrisonedIn: $0.garrisonedIn, garrisonTarget: $0.garrisonTarget,
                    constructionTarget: $0.constructionTarget
                )
            },
            buildings: buildings.map {
                MultiplayerBuildingState(
                    x: $0.position.x, y: $0.position.y, z: $0.position.z,
                    kind: $0.kind, level: $0.level, health: $0.health,
                    enemy: $0.enemy, faction: $0.faction, garrison: $0.garrison,
                    productionQueue: $0.productionQueue, productionTimer: $0.productionTimer,
                    constructionProgress: $0.constructionProgress, rotationY: $0.rotationY,
                    constructionGroup: $0.constructionGroup
                )
            },
            resourceAmounts: resourceNodes.map(\.amount),
            resourceStock: resourceStock,
            factionResourceStock: factionResourceStock,
            factionPopulationCaps: factionPopulationCaps,
            factionTeams: factionTeams,
            unitUpgradeLevels: unitUpgradeLevels,
            populationCap: populationCap,
            resources: resourceNodes.map {
                MultiplayerResourceState(
                    x: $0.position.x, y: $0.position.y, z: $0.position.z,
                    amount: $0.amount, kind: $0.kind, style: $0.style
                )
            }
        )
    }

    public func applySnapshot(_ snapshot: MultiplayerSnapshot) {
        guard snapshot.isValid else { return }
        units = snapshot.units.map {
            GameUnit(
                position: SIMD3<Float>($0.x, $0.y, $0.z), kind: $0.kind,
                health: $0.health, enemy: $0.enemy, faction: $0.faction,
                goal: $0.goal, order: $0.order, attackMove: $0.attackMove,
                attackTarget: $0.attackTarget, holdPosition: $0.holdPosition,
                patrolStart: $0.patrolStart, patrolEnd: $0.patrolEnd,
                resourceTarget: $0.resourceTarget, carrying: $0.carrying,
                carryingKind: $0.carryingKind, returningResource: $0.returningResource,
                garrisonedIn: $0.garrisonedIn, garrisonTarget: $0.garrisonTarget,
                constructionTarget: $0.constructionTarget
            )
        }
        buildings = snapshot.buildings.map {
            GameBuilding(
                position: SIMD3<Float>($0.x, $0.y, $0.z), kind: $0.kind,
                level: $0.level, health: $0.health, enemy: $0.enemy,
                faction: $0.faction, garrison: $0.garrison,
                productionQueue: $0.productionQueue, productionTimer: $0.productionTimer,
                constructionProgress: $0.constructionProgress, rotationY: $0.rotationY,
                constructionGroup: $0.constructionGroup
            )
        }
        if snapshot.resources.isEmpty {
            for index in resourceNodes.indices where index < snapshot.resourceAmounts.count {
                resourceNodes[index].amount = snapshot.resourceAmounts[index]
            }
        } else {
            resourceNodes = snapshot.resources.map {
                GameResourceNode(
                    position: SIMD3<Float>($0.x, $0.y, $0.z),
                    amount: $0.amount, kind: $0.kind, style: $0.style
                )
            }
        }
        resourceStock = padded(snapshot.resourceStock, count: GameRules.resourceTypeCount)
        factionResourceStock = snapshot.factionResourceStock
        factionPopulationCaps = snapshot.factionPopulationCaps
        factionTeams = snapshot.factionTeams
        unitUpgradeLevels = padded(snapshot.unitUpgradeLevels, count: GameRules.unitTypeCount, fill: 1)
        populationCap = snapshot.populationCap
        frame = max(frame, snapshot.frame)
        while factionResourceStock.count < 4 {
            factionResourceStock.append(Array(repeating: 0, count: GameRules.resourceTypeCount))
        }
        while factionPopulationCaps.count < 4 { factionPopulationCaps.append(GameRules.enemyStartingPopulationCap) }
        while factionTeams.count < 4 { factionTeams.append(1) }
        for faction in factionResourceStock.indices {
            factionResourceStock[faction] = padded(
                factionResourceStock[faction], count: GameRules.resourceTypeCount
            )
        }
        factionResourceStock[GameRules.playerFaction] = resourceStock
        factionPopulationCaps[GameRules.playerFaction] = populationCap
        nextOrder = max(1, (units.map(\.order).filter { $0 > 0 }.max() ?? 0) + 1)
        nextConstructionGroup = max(1, (buildings.map(\.constructionGroup).max() ?? 0) + 1)
        pendingCommands.removeAll(keepingCapacity: true)
        accumulator = 0
        match = .running
        isReplica = true
        refreshBlockedCells()
        flowsDirty = true
    }

    private func tick() {
        frame += 1
        drainCommands()
        updateGathering(dt: Self.fixedTick)
        updateConstruction(dt: Self.fixedTick)
        updateProduction(dt: Self.fixedTick)
        updateBuildingIncome(dt: Self.fixedTick)
        updateEnemyAI(dt: Self.fixedTick)
        let holding = updateCombat(dt: Self.fixedTick)
        acquireTargets()
        if flowsDirty { rebuildFlows() }
        planUnitSteps()
        moveUnits(dt: Self.fixedTick, holding: holding)
        checkMatchEnd()
    }

    private func drainCommands() {
        let commands = pendingCommands
        pendingCommands.removeAll(keepingCapacity: true)
        for command in commands { applyNow(command) }
    }

    private func applyNow(_ command: MultiplayerCommand) {
        guard abs(command.x) <= GameRules.terrainHalf,
              abs(command.z) <= GameRules.terrainHalf,
              abs(command.endX) <= GameRules.terrainHalf,
              abs(command.endZ) <= GameRules.terrainHalf else { return }
        switch command.kind {
        case "move":
            setGroupOrder(command.units, target: point(command), attackMove: false)
        case "attackMove":
            setGroupOrder(command.units, target: point(command), attackMove: true)
        case "patrol":
            setGroupOrder(command.units, target: point(command), attackMove: false, patrol: true)
        case "attackUnit":
            guard units.indices.contains(command.target), units[command.target].health > 0,
                  factionsAreHostile(units[command.target].faction, GameRules.playerFaction) else { return }
            setGroupOrder(
                command.units,
                target: units[command.target].position,
                attackMove: true,
                attackTarget: command.target
            )
        case "stop": clearOrders(command.units, hold: false)
        case "hold": clearOrders(command.units, hold: true)
        case "build":
            placeBuilding(kind: command.unitKind, near: point(command), workers: command.units)
        case "buildLine":
            placeWallLine(
                kind: command.unitKind,
                from: point(command),
                to: SIMD3<Float>(command.endX, 0, command.endZ),
                workers: command.units
            )
        case "gather": assignWorkers(command.units, toResource: command.target)
        case "garrison": garrison(command.units, in: command.building)
        case "produce": queueUnit(command.unitKind, in: command.building)
        case "unitUpgrade": upgradeUnit(command.unitKind, in: command.building)
        case "upgrade": upgradeBuilding(command.building)
        case "cancelQueue": cancelProduction(in: command.building)
        case "eject": ejectGarrison(from: command.building)
        default: break
        }
    }

    private func setGroupOrder(
        _ indices: [Int],
        target: SIMD3<Float>,
        attackMove: Bool,
        attackTarget: Int = -1,
        patrol: Bool = false
    ) {
        let selected = friendlyUnits(from: indices).sorted {
            let left = squaredDistance(units[$0].position, target)
            let right = squaredDistance(units[$1].position, target)
            return left == right ? $0 < $1 : left < right
        }
        guard !selected.isEmpty else { return }
        var reserved = occupiedCells(excluding: Set(selected))
        let goals = GamePathing.formationGoals(
            count: selected.count, around: target, blocked: blockedCells,
            reserved: &reserved, gridSize: GameRules.gridSize, terrainHalf: GameRules.terrainHalf
        )
        guard !goals.isEmpty else { return }
        let order = takeOrder()
        for (index, goal) in zip(selected, goals) {
            let start = cell(for: units[index].position)
            clearOrder(index)
            units[index].goal = goal
            units[index].order = order
            units[index].attackMove = attackMove
            units[index].attackTarget = attackTarget
            units[index].patrolStart = patrol ? start : -1
            units[index].patrolEnd = patrol ? goal : -1
        }
        flowsDirty = true
    }

    private func clearOrders(_ indices: [Int], hold: Bool) {
        for index in friendlyUnits(from: indices) {
            clearOrder(index)
            units[index].holdPosition = hold
        }
        flowsDirty = true
    }

    private func rebuildFlows() {
        var goalsByOrder: [Int: [Int]] = [:]
        for unit in units where unit.health > 0 && unit.garrisonedIn < 0 && unit.goal >= 0 {
            goalsByOrder[unit.order, default: []].append(unit.goal)
        }
        var pathBlocked = blockedCells
        for unit in units where unit.health > 0 && unit.garrisonedIn < 0 && unit.goal < 0 {
            pathBlocked.insert(cell(for: unit.position))
        }
        flows.removeAll(keepingCapacity: true)
        for order in goalsByOrder.keys.sorted() {
            flows[order] = GamePathing.makeFlow(
                goals: goalsByOrder[order] ?? [], blocked: pathBlocked,
                gridSize: GameRules.gridSize
            )
        }
        flowsDirty = false
    }

    private func planUnitSteps() {
        var reserved = Set(units.indices.compactMap {
            isMobile($0) ? cell(for: units[$0].position) : nil
        })
        for index in units.indices where isMobile(index) && units[index].goal >= 0 && units[index].path.isEmpty {
            let current = cell(for: units[index].position)
            if current == units[index].goal {
                finishOrder(index, at: current)
                continue
            }
            guard let flow = flows[units[index].order] else { continue }
            reserved.remove(current)
            if let next = GamePathing.nextFlowCell(
                from: current, goal: units[index].goal, flow: flow,
                blocked: blockedCells, reserved: reserved, avoid: units[index].lastCell,
                gridSize: GameRules.gridSize
            ) {
                units[index].path = [center(of: next)]
                reserved.insert(next)
            } else {
                reserved.insert(current)
            }
        }
    }

    private func moveUnits(dt: Float, holding: Set<Int>) {
        for index in units.indices where isMobile(index) {
            guard !holding.contains(index) else { continue }
            guard let next = units[index].path.first else { continue }
            let delta = next - units[index].position
            let distance = (delta.x * delta.x + delta.z * delta.z).squareRoot()
            if distance < 0.03 {
                units[index].lastCell = cell(for: units[index].position)
                units[index].position = next
                units[index].path.removeFirst()
                if cell(for: units[index].position) == units[index].goal {
                    finishOrder(index, at: units[index].goal)
                }
            } else {
                let distanceToMove = min(5 * dt, distance)
                units[index].position.x += delta.x / distance * distanceToMove
                units[index].position.z += delta.z / distance * distanceToMove
                units[index].facing = atan2(delta.x, delta.z)
            }
        }
    }

    private func finishOrder(_ index: Int, at cell: Int) {
        if finishConstructionTrip(index, at: cell) { return }
        if finishGarrisonTrip(index) { return }
        if finishGatheringTrip(index) { return }
        if units[index].patrolStart >= 0, units[index].patrolEnd >= 0 {
            let next = cell == units[index].patrolEnd
                ? units[index].patrolStart : units[index].patrolEnd
            units[index].goal = next
            units[index].order = takeOrder()
            units[index].path = []
            units[index].lastCell = -1
            flowsDirty = true
            return
        }
        clearOrder(index)
        flowsDirty = true
    }

    private func clearOrder(_ index: Int) {
        units[index].goal = -1
        units[index].order = 0
        units[index].lastCell = -1
        units[index].waitFrames = 0
        units[index].path = []
        units[index].attackMove = false
        units[index].attackTarget = -1
        units[index].holdPosition = false
        units[index].patrolStart = -1
        units[index].patrolEnd = -1
        units[index].resourceTarget = -1
        units[index].carrying = 0
        units[index].carryingKind = -1
        units[index].harvestTimer = 0
        units[index].returningResource = false
        units[index].garrisonTarget = -1
        units[index].constructionTarget = -1
        units[index].workBuilding = -1
        units[index].workAnimation = GameUnitWorkAnimation.none.rawValue
    }

    private func placeBuilding(kind: Int, near point: SIMD3<Float>, workers requested: [Int]) {
        guard GameRules.buildingNames.indices.contains(kind), buildings.count < GameRules.maxBuildingCount else {
            return
        }
        let workers = friendlyWorkers(from: requested)
        guard !workers.isEmpty, canPay(GameRules.buildingCost[kind]) else { return }
        let occupied = occupiedCells(excluding: Set(workers))
        guard let site = nearestBuildCell(to: cell(for: point), kind: kind, yaw: 0, occupied: occupied) else {
            return
        }
        pay(GameRules.buildingCost[kind])
        let group = nextConstructionGroup
        nextConstructionGroup += 1
        buildings.append(GameBuilding(
            position: center(of: site), kind: kind, health: 0.10,
            constructionProgress: 0, constructionGroup: group
        ))
        let building = buildings.count - 1
        refreshBlockedCells()
        assignConstructionWorkers(workers, sites: [building])
        flowsDirty = true
    }

    private func placeWallLine(
        kind: Int,
        from start: SIMD3<Float>,
        to unclampedEnd: SIMD3<Float>,
        workers requested: [Int]
    ) {
        guard kind == GameRules.palisadeKind || kind == GameRules.wallKind else { return }
        let workers = friendlyWorkers(from: requested)
        guard !workers.isEmpty else { return }
        let end = SIMD3<Float>(
            min(GameRules.terrainHalf, max(-GameRules.terrainHalf, unclampedEnd.x)), 0,
            min(GameRules.terrainHalf, max(-GameRules.terrainHalf, unclampedEnd.z))
        )
        let plan = wallPlan(from: cell(for: start), to: cell(for: end))
        guard !plan.cells.isEmpty,
              buildings.count + plan.cells.count <= GameRules.maxBuildingCount else { return }
        let cost = GameRules.buildingCost[kind].map { $0 * plan.cells.count }
        guard canPay(cost) else { return }
        let occupied = occupiedCells(excluding: Set(workers))
        var footprint: Set<Int> = []
        for (site, yaw) in zip(plan.cells, plan.yaws) {
            let cells = GameWorldBuilder.buildingFootprintCells(kind: kind, center: site, yaw: yaw)
            guard !cells.isEmpty, cells.allSatisfy({ !occupied.contains($0) }) else { return }
            footprint.formUnion(cells)
        }
        pay(cost)
        let group = nextConstructionGroup
        nextConstructionGroup += 1
        let first = buildings.count
        for (site, yaw) in zip(plan.cells, plan.yaws) {
            buildings.append(GameBuilding(
                position: center(of: site), kind: kind, health: 0.10,
                constructionProgress: 0, rotationY: yaw, constructionGroup: group
            ))
        }
        refreshBlockedCells()
        assignConstructionWorkers(workers, sites: Array(first..<buildings.count))
        flowsDirty = true
    }

    private func wallPlan(from start: Int, to end: Int) -> (cells: [Int], yaws: [Float]) {
        let startX = Float(GamePathing.cellX(start, gridSize: GameRules.gridSize))
        let startZ = Float(GamePathing.cellZ(start, gridSize: GameRules.gridSize))
        let deltaX = Float(GamePathing.cellX(end, gridSize: GameRules.gridSize)) - startX
        let deltaZ = Float(GamePathing.cellZ(end, gridSize: GameRules.gridSize)) - startZ
        let distance = (deltaX * deltaX + deltaZ * deltaZ).squareRoot()
        let yaw = distance > 0.001 ? atan2(deltaZ, deltaX) : 0
        let count = max(1, Int(ceil(distance / GameRules.defenseSegmentSpacing)))
        var cells: [Int] = []
        for index in 0..<count {
            let t = distance > 0.001 ? (Float(index) + 0.5) / Float(count) : 0
            let x = Int(round(startX + deltaX * t))
            let z = Int(round(startZ + deltaZ * t))
            let cell = GamePathing.index(x: x, z: z, gridSize: GameRules.gridSize)
            if cells.last != cell { cells.append(cell) }
        }
        return (cells, Array(repeating: yaw, count: cells.count))
    }

    private func nearestBuildCell(
        to requested: Int,
        kind: Int,
        yaw: Float,
        occupied: Set<Int>
    ) -> Int? {
        var queue = [requested]
        var seen: Set<Int> = [requested]
        var head = 0
        while head < queue.count {
            let candidate = queue[head]
            head += 1
            if buildSiteIsValid(kind: kind, center: candidate, yaw: yaw, occupied: occupied) {
                return candidate
            }
            for next in GamePathing.openNeighbors(
                of: candidate, blocked: [], gridSize: GameRules.gridSize
            ) where seen.insert(next).inserted {
                queue.append(next)
            }
        }
        return nil
    }

    private func buildSiteIsValid(kind: Int, center: Int, yaw: Float, occupied: Set<Int>) -> Bool {
        let cells = GameWorldBuilder.buildingFootprintCells(kind: kind, center: center, yaw: yaw)
        guard !cells.isEmpty else { return false }
        if kind == GameRules.portKind {
            guard cells.contains(where: { terrainWater[$0] }),
                  cells.contains(where: { !terrainWater[$0] }) else { return false }
            return cells.allSatisfy { !occupied.contains($0) || terrainWater[$0] }
        }
        return cells.allSatisfy { !occupied.contains($0) }
    }

    private func assignConstructionWorkers(_ workers: [Int], sites: [Int]) {
        guard !workers.isEmpty, !sites.isEmpty else { return }
        var reserved = occupiedCells(excluding: Set(workers))
        let order = takeOrder()
        for worker in workers {
            let candidates = sites.compactMap { site -> (site: Int, goal: Int, distance: Float)? in
                guard let goal = constructionApproachCell(worker: worker, building: site, reserved: reserved) else {
                    return nil
                }
                return (site, goal, squaredDistance(units[worker].position, center(of: goal)))
            }
            guard let assignment = candidates.min(by: {
                $0.distance == $1.distance ? $0.site < $1.site : $0.distance < $1.distance
            }) else { continue }
            clearOrder(worker)
            units[worker].goal = assignment.goal
            units[worker].order = order
            units[worker].constructionTarget = assignment.site
            reserved.insert(assignment.goal)
        }
        flowsDirty = true
    }

    private func constructionApproachCell(worker: Int, building: Int, reserved: Set<Int>) -> Int? {
        guard buildings.indices.contains(building) else { return nil }
        let footprint = Set(GameWorldBuilder.buildingFootprintCells(
            kind: buildings[building].kind,
            center: cell(for: buildings[building].position),
            yaw: buildings[building].rotationY
        ))
        var candidates: Set<Int> = []
        for cell in footprint {
            for neighbor in GamePathing.openNeighbors(
                of: cell, blocked: blockedCells, gridSize: GameRules.gridSize
            ) where !footprint.contains(neighbor) && !reserved.contains(neighbor) {
                candidates.insert(neighbor)
            }
        }
        return candidates.min {
            let left = squaredDistance(units[worker].position, center(of: $0))
            let right = squaredDistance(units[worker].position, center(of: $1))
            return left == right ? $0 < $1 : left < right
        }
    }

    private func finishConstructionTrip(_ index: Int, at cell: Int) -> Bool {
        let building = units[index].constructionTarget
        guard building >= 0 else { return false }
        guard buildings.indices.contains(building), buildings[building].health > 0,
              buildings[building].constructionProgress < 1 else {
            clearOrder(index)
            return true
        }
        guard unitCell(cell, touchesBuilding: building) else {
            var reserved = occupiedCells(excluding: [index])
            if let goal = constructionApproachCell(worker: index, building: building, reserved: reserved) {
                units[index].goal = goal
                units[index].order = takeOrder()
                units[index].path = []
                reserved.insert(goal)
                flowsDirty = true
            } else {
                clearOrder(index)
            }
            return true
        }
        units[index].goal = -1
        units[index].order = 0
        units[index].path = []
        units[index].workAnimation = GameUnitWorkAnimation.construction.rawValue
        return true
    }

    private func updateConstruction(dt: Float) {
        var builders: [Int: Int] = [:]
        for index in units.indices where isMobile(index) && units[index].constructionTarget >= 0 {
            let building = units[index].constructionTarget
            guard buildings.indices.contains(building), buildings[building].health > 0,
                  buildings[building].constructionProgress < 1,
                  units[index].goal < 0,
                  unitCell(cell(for: units[index].position), touchesBuilding: building) else { continue }
            builders[building, default: 0] += 1
            units[index].workAnimation = GameUnitWorkAnimation.construction.rawValue
        }
        var completed: [Int] = []
        for building in builders.keys.sorted() {
            let work = max(0.1, GameRules.constructionWorkSeconds[buildings[building].kind])
            let progress = min(1, buildings[building].constructionProgress + dt * Float(builders[building] ?? 0) / work)
            buildings[building].health = min(1, buildings[building].health + (progress - buildings[building].constructionProgress) * 0.9)
            buildings[building].constructionProgress = progress
            if progress >= 1 { completed.append(building) }
        }
        for building in completed {
            for index in units.indices where units[index].constructionTarget == building {
                clearOrder(index)
            }
        }
        if !completed.isEmpty { flowsDirty = true }
    }

    private func unitCell(_ unitCell: Int, touchesBuilding building: Int) -> Bool {
        let footprint = GameWorldBuilder.buildingFootprintCells(
            kind: buildings[building].kind,
            center: cell(for: buildings[building].position),
            yaw: buildings[building].rotationY
        )
        let unitX = GamePathing.cellX(unitCell, gridSize: GameRules.gridSize)
        let unitZ = GamePathing.cellZ(unitCell, gridSize: GameRules.gridSize)
        return footprint.contains {
            abs(GamePathing.cellX($0, gridSize: GameRules.gridSize) - unitX) <= 1
                && abs(GamePathing.cellZ($0, gridSize: GameRules.gridSize) - unitZ) <= 1
        }
    }

    private func assignWorkers(_ requested: [Int], toResource resource: Int) {
        guard resourceNodes.indices.contains(resource), resourceNodes[resource].amount > 0 else { return }
        let workers = friendlyWorkers(from: requested)
        guard !workers.isEmpty else { return }
        var reserved = occupiedCells(excluding: Set(workers))
        for worker in workers.sorted() {
            let returning = units[worker].carrying > 0
            let target = returning ? basePosition() : resourceNodes[resource].position
            guard let target else { clearOrder(worker); continue }
            sendWorker(worker, near: target, resource: resource, returning: returning, reserved: &reserved)
        }
        flowsDirty = true
    }

    private func sendWorker(
        _ worker: Int,
        near target: SIMD3<Float>,
        resource: Int,
        returning: Bool,
        reserved: inout Set<Int>
    ) {
        guard let goal = GamePathing.nearestFreeCell(
            to: cell(for: target), blocked: blockedCells, reserved: reserved,
            gridSize: GameRules.gridSize
        ) else { clearOrder(worker); return }
        let carrying = units[worker].carrying
        let carryingKind = units[worker].carryingKind
        clearOrder(worker)
        units[worker].carrying = carrying
        units[worker].carryingKind = carryingKind
        units[worker].goal = goal
        units[worker].order = -10_000 - resource * 2 - (returning ? 0 : 1)
        units[worker].resourceTarget = resource
        units[worker].returningResource = returning
        reserved.insert(goal)
    }

    private func updateGathering(dt: Float) {
        for index in units.indices where isMobile(index) && units[index].resourceTarget >= 0 && units[index].harvestTimer > 0 {
            units[index].harvestTimer = max(0, units[index].harvestTimer - dt)
            guard units[index].harvestTimer == 0 else { continue }
            let resource = units[index].resourceTarget
            guard resourceNodes.indices.contains(resource), resourceNodes[resource].amount > 0 else {
                clearOrder(index)
                continue
            }
            let capacity = workerCapacity(for: index)
            let amount = min(capacity, resourceNodes[resource].amount)
            resourceNodes[resource].amount -= amount
            units[index].carrying = amount
            units[index].carryingKind = resourceNodes[resource].kind
            units[index].returningResource = true
            guard let base = basePosition() else { clearOrder(index); continue }
            var reserved = occupiedCells(excluding: [index])
            sendWorker(index, near: base, resource: resource, returning: true, reserved: &reserved)
            flowsDirty = true
        }
    }

    private func finishGatheringTrip(_ index: Int) -> Bool {
        let resource = units[index].resourceTarget
        guard resource >= 0 else { return false }
        guard resourceNodes.indices.contains(resource) else { clearOrder(index); return true }
        if units[index].returningResource {
            let kind = units[index].carryingKind >= 0 ? units[index].carryingKind : resourceNodes[resource].kind
            if resourceStock.indices.contains(kind) {
                let hasDepot = buildings.contains {
                    $0.faction == GameRules.playerFaction && $0.kind == GameRules.depotKind
                        && $0.health > 0 && $0.constructionProgress >= 1
                }
                let delivered = hasDepot
                    ? units[index].carrying + max(1, units[index].carrying / 4)
                    : units[index].carrying
                resourceStock[kind] += delivered
                ensureFaction(GameRules.playerFaction)
                factionResourceStock[GameRules.playerFaction][kind] = resourceStock[kind]
            }
            units[index].carrying = 0
            units[index].carryingKind = -1
            units[index].returningResource = false
            if resourceNodes[resource].amount > 0 {
                var reserved = occupiedCells(excluding: [index])
                sendWorker(
                    index, near: resourceNodes[resource].position, resource: resource,
                    returning: false, reserved: &reserved
                )
            } else {
                clearOrder(index)
            }
            flowsDirty = true
            return true
        }
        guard resourceNodes[resource].amount > 0 else { clearOrder(index); return true }
        units[index].goal = -1
        units[index].order = 0
        units[index].path = []
        units[index].harvestTimer = harvestSeconds(for: index)
        return true
    }

    private func garrison(_ requested: [Int], in building: Int) {
        guard buildingIsComplete(building), buildings[building].faction == GameRules.playerFaction else { return }
        let capacity = buildingCapacity(building)
        let candidates = friendlyUnits(from: requested).sorted {
            let left = squaredDistance(units[$0].position, buildings[building].position)
            let right = squaredDistance(units[$1].position, buildings[building].position)
            return left == right ? $0 < $1 : left < right
        }
        let chosen = Array(candidates.prefix(max(0, capacity - buildingGarrisonCount(building))))
        guard !chosen.isEmpty else { return }
        var reserved = occupiedCells(excluding: Set(chosen))
        let goals = GamePathing.formationGoals(
            count: chosen.count, around: buildings[building].position, blocked: blockedCells,
            reserved: &reserved, gridSize: GameRules.gridSize, terrainHalf: GameRules.terrainHalf
        )
        let order = takeOrder()
        for (index, goal) in zip(chosen, goals) {
            clearOrder(index)
            units[index].goal = goal
            units[index].order = order
            units[index].garrisonTarget = building
        }
        flowsDirty = true
    }

    private func finishGarrisonTrip(_ index: Int) -> Bool {
        let building = units[index].garrisonTarget
        guard building >= 0 else { return false }
        guard buildingIsComplete(building), buildingGarrisonCount(building) < buildingCapacity(building) else {
            clearOrder(index)
            return true
        }
        clearOrder(index)
        units[index].garrisonedIn = building
        units[index].position = buildings[building].position
        buildings[building].garrison.append(index)
        flowsDirty = true
        return true
    }

    private func ejectGarrison(from building: Int) {
        guard buildings.indices.contains(building), buildings[building].faction == GameRules.playerFaction else { return }
        var remaining: [Int] = []
        var reserved = occupiedCells()
        for index in buildings[building].garrison.sorted() {
            guard units.indices.contains(index), units[index].health > 0,
                  units[index].garrisonedIn == building,
                  let free = GamePathing.nearestFreeCell(
                      to: cell(for: buildings[building].position), blocked: blockedCells,
                      reserved: reserved, gridSize: GameRules.gridSize
                  ) else {
                if units.indices.contains(index), units[index].health > 0 { remaining.append(index) }
                continue
            }
            clearOrder(index)
            units[index].garrisonedIn = -1
            units[index].position = center(of: free)
            reserved.insert(free)
        }
        buildings[building].garrison = remaining
        flowsDirty = true
    }

    private func queueUnit(_ kind: Int, in building: Int) {
        guard (0..<GameRules.unitTypeCount).contains(kind), buildingIsComplete(building),
              buildings[building].faction == GameRules.playerFaction,
              GameRules.buildingProduces[buildings[building].kind].contains(kind),
              buildings[building].productionQueue.count < GameRules.productionQueueLimit,
              units.count < GameRules.maxUnitCount,
              usedPopulation(faction: GameRules.playerFaction) < populationCap,
              canPay(GameRules.unitCost[kind]) else { return }
        pay(GameRules.unitCost[kind])
        buildings[building].productionQueue.append(kind)
        if buildings[building].productionQueue.count == 1 {
            buildings[building].productionTimer = unitBuildTime(kind, in: building)
        }
    }

    private func updateProduction(dt: Float) {
        for building in buildings.indices where buildingIsComplete(building) && !buildings[building].productionQueue.isEmpty {
            buildings[building].productionTimer -= dt
            guard buildings[building].productionTimer <= 0 else { continue }
            let kind = buildings[building].productionQueue[0]
            if spawnUnit(kind: kind, from: building) {
                buildings[building].productionQueue.removeFirst()
                if let next = buildings[building].productionQueue.first {
                    buildings[building].productionTimer += unitBuildTime(next, in: building)
                } else {
                    buildings[building].productionTimer = 0
                }
            } else {
                buildings[building].productionTimer = 0.5
            }
        }
    }

    private func spawnUnit(kind: Int, from building: Int) -> Bool {
        guard units.count < GameRules.maxUnitCount,
              let free = GamePathing.nearestFreeCell(
                  to: cell(for: buildings[building].position), blocked: blockedCells,
                  reserved: occupiedCells(), gridSize: GameRules.gridSize
              ) else { return false }
        let faction = buildings[building].faction
        units.append(GameUnit(
            position: center(of: free), kind: kind,
            enemy: factionsAreHostile(faction, GameRules.playerFaction), faction: faction
        ))
        flowsDirty = true
        return true
    }

    private func cancelProduction(in building: Int) {
        guard buildings.indices.contains(building), buildings[building].faction == GameRules.playerFaction,
              let kind = buildings[building].productionQueue.popLast() else { return }
        refund(GameRules.unitCost[kind])
        if buildings[building].productionQueue.isEmpty { buildings[building].productionTimer = 0 }
    }

    private func upgradeUnit(_ kind: Int, in building: Int) {
        guard (0..<GameRules.unitTypeCount).contains(kind), buildingIsComplete(building),
              buildings[building].faction == GameRules.playerFaction,
              GameRules.buildingProduces[buildings[building].kind].contains(kind),
              unitUpgradeLevels[kind] < GameRules.maxUnitUpgradeLevel else { return }
        let cost = GameRules.unitUpgradeBaseCost[kind].map { $0 * unitUpgradeLevels[kind] }
        guard canPay(cost) else { return }
        pay(cost)
        unitUpgradeLevels[kind] += 1
    }

    private func upgradeBuilding(_ building: Int) {
        guard buildingIsComplete(building), buildings[building].faction == GameRules.playerFaction,
              buildings[building].level < GameRules.maxBuildingLevel else { return }
        let targets = buildingUpgradeTargets(building)
        guard targets.allSatisfy({ buildingIsComplete($0) }) else { return }
        let unitCost = GameRules.buildingUpgradeBaseCost[buildings[building].kind].map {
            $0 * buildings[building].level
        }
        let cost = unitCost.map { $0 * targets.count }
        guard canPay(cost) else { return }
        pay(cost)
        let wasBase = buildings[building].kind == 0
        let wasPalisade = buildings[building].kind == GameRules.palisadeKind
        for target in targets {
            buildings[target].level += 1
            if wasPalisade { buildings[target].kind = GameRules.wallKind }
            buildings[target].health = min(1, buildings[target].health + 0.25)
        }
        if wasBase {
            populationCap += GameRules.populationUpgradeAmount
            ensureFaction(GameRules.playerFaction)
            factionPopulationCaps[GameRules.playerFaction] = populationCap
        }
        refreshBlockedCells()
        flowsDirty = true
    }

    private func buildingUpgradeTargets(_ building: Int) -> [Int] {
        let value = buildings[building]
        guard value.kind == GameRules.palisadeKind, value.constructionGroup >= 0 else { return [building] }
        return buildings.indices.filter {
            buildings[$0].health > 0 && buildings[$0].kind == GameRules.palisadeKind
                && buildings[$0].constructionGroup == value.constructionGroup
        }
    }

    private func updateBuildingIncome(dt: Float) {
        buildingIncomeTimer += dt
        guard buildingIncomeTimer >= 1 else { return }
        buildingIncomeTimer -= 1
        var income = Array(repeating: 0, count: GameRules.resourceTypeCount)
        for index in buildings.indices where buildings[index].faction == GameRules.playerFaction && buildingIsComplete(index) {
            let workers = units.reduce(0) {
                $0 + ($1.faction == GameRules.playerFaction && $1.health > 0
                    && $1.workBuilding == index && $1.goal < 0 && $1.path.isEmpty ? 1 : 0)
            }
            let level = max(1, buildings[index].level)
            if buildings[index].kind == GameRules.fieldKind { income[GameRules.food] += workers * 2 * level }
            if buildings[index].kind == GameRules.livestockKind { income[GameRules.food] += workers * 3 * level }
            if buildings[index].kind == GameRules.mineKind { income[GameRules.gold] += 2 * level }
            if buildings[index].kind == GameRules.portKind {
                income[GameRules.food] += level
                income[GameRules.gold] += level
            }
        }
        for kind in income.indices {
            resourceStock[kind] += income[kind]
            factionResourceStock[GameRules.playerFaction][kind] = resourceStock[kind]
        }
    }

    private func friendlyWorkers(from indices: [Int]) -> [Int] {
        friendlyUnits(from: indices).filter { units[$0].kind == GameRules.workerKind }
    }

    private func canPay(_ cost: [Int]) -> Bool {
        cost.indices.allSatisfy { $0 < resourceStock.count && resourceStock[$0] >= cost[$0] }
    }

    private func pay(_ cost: [Int]) {
        ensureFaction(GameRules.playerFaction)
        for kind in cost.indices where kind < resourceStock.count {
            resourceStock[kind] -= cost[kind]
            factionResourceStock[GameRules.playerFaction][kind] = resourceStock[kind]
        }
    }

    private func refund(_ cost: [Int]) {
        ensureFaction(GameRules.playerFaction)
        for kind in cost.indices where kind < resourceStock.count {
            resourceStock[kind] += cost[kind]
            factionResourceStock[GameRules.playerFaction][kind] = resourceStock[kind]
        }
    }

    private func ensureFaction(_ faction: Int) {
        guard faction >= 0 else { return }
        while factionResourceStock.count <= faction {
            factionResourceStock.append(GameRules.enemyStartingResources)
        }
        while factionPopulationCaps.count <= faction {
            factionPopulationCaps.append(aiDifficulty.startingPopulationCap)
        }
        while factionTeams.count <= faction { factionTeams.append(1) }
        while factionResourceStock[faction].count < GameRules.resourceTypeCount {
            factionResourceStock[faction].append(0)
        }
    }

    private func basePosition() -> SIMD3<Float>? {
        buildings.first {
            $0.faction == GameRules.playerFaction && $0.kind == 0 && $0.health > 0
                && $0.constructionProgress >= 1
        }?.position
    }

    private func workerCapacity(for index: Int) -> Int {
        let kind = min(GameRules.unitTypeCount - 1, max(0, units[index].kind))
        return GameRules.workerCapacity + (unitUpgradeLevels[kind] - 1) * 4
    }

    private func harvestSeconds(for index: Int) -> Float {
        let kind = min(GameRules.unitTypeCount - 1, max(0, units[index].kind))
        return max(0.35, GameRules.harvestSeconds - Float(unitUpgradeLevels[kind] - 1) * 0.12)
    }

    private func buildingIsComplete(_ index: Int) -> Bool {
        buildings.indices.contains(index) && buildings[index].health > 0
            && buildings[index].constructionProgress >= 1
    }

    private func buildingGarrisonCount(_ index: Int) -> Int {
        guard buildings.indices.contains(index) else { return 0 }
        return buildings[index].garrison.reduce(0) { count, unit in
            count + (units.indices.contains(unit) && units[unit].health > 0
                && units[unit].garrisonedIn == index ? 1 : 0)
        }
    }

    private func buildingCapacity(_ index: Int) -> Int {
        guard buildingIsComplete(index) else { return 0 }
        return GameRules.buildingCapacity[buildings[index].kind]
            + max(0, buildings[index].level - 1) * 2
    }

    private func buildingAttackPoints(_ index: Int) -> Int {
        guard buildingIsComplete(index) else { return 0 }
        return GameRules.buildingBaseAttack[buildings[index].kind]
            + buildingGarrisonCount(index) + max(0, buildings[index].level - 1)
    }

    private func buildingDefensePoints(_ index: Int) -> Int {
        guard buildingIsComplete(index) else { return 0 }
        return GameRules.buildingDefense[buildings[index].kind] + max(0, buildings[index].level - 1)
    }

    private func buildingMaxHitPoints(_ index: Int) -> Float {
        GameRules.buildingHitPoints[buildings[index].kind]
            * (1 + Float(max(0, buildings[index].level - 1)) * 0.25)
    }

    private func unitBuildTime(_ kind: Int, in building: Int) -> Float {
        GameRules.unitBuildTime[kind] / (1 + Float(max(0, buildings[building].level - 1)) * 0.15)
    }

    private func usedPopulation(faction: Int) -> Int {
        units.reduce(0) { $0 + ($1.faction == faction && $1.health > 0 ? 1 : 0) }
            + buildings.reduce(0) { $0 + ($1.faction == faction ? $1.productionQueue.count : 0) }
    }

    private func factionsAreHostile(_ lhs: Int, _ rhs: Int) -> Bool {
        guard lhs >= 0, rhs >= 0 else { return true }
        ensureFaction(max(lhs, rhs))
        return factionTeams[lhs] != factionTeams[rhs]
    }

    private func friendlyDamage(kind: Int) -> Float {
        let kind = min(GameRules.unitTypeCount - 1, max(0, kind))
        return GameRules.friendlyDamage * (1 + Float(unitUpgradeLevels[kind] - 1) * 0.25)
    }

    private func updateCombat(dt: Float) -> Set<Int> {
        var holding: Set<Int> = []
        for index in units.indices where isMobile(index) {
            units[index].cooldown = max(0, units[index].cooldown - dt)
        }
        for index in units.indices where isMobile(index) {
            let target = combatTarget(for: index)
            if let target {
                let inRange = squaredDistance(units[index].position, units[target].position)
                    <= GameRules.attackRange * GameRules.attackRange
                if !inRange {
                    if units[index].attackTarget == target, frame.isMultiple(of: 15) {
                        retarget(index, toward: units[target].position)
                    }
                    continue
                }
                holding.insert(index)
                guard units[index].cooldown <= 0 else { continue }
                units[index].cooldown = GameRules.attackCooldown
                let damage = units[index].faction == GameRules.playerFaction
                    ? friendlyDamage(kind: units[index].kind) : GameRules.enemyDamage
                units[target].health -= damage
                if units[target].health <= 0 {
                    killUnit(target)
                } else if units[target].attackTarget < 0 && !units[target].holdPosition {
                    units[target].attackTarget = index
                    units[target].attackMove = true
                }
                continue
            }
            guard let building = nearestHostileBuilding(to: units[index].position, faction: units[index].faction, range: GameRules.attackRange) else {
                continue
            }
            holding.insert(index)
            guard units[index].cooldown <= 0 else { continue }
            units[index].cooldown = GameRules.attackCooldown
            let damage = units[index].faction == GameRules.playerFaction
                ? friendlyDamage(kind: units[index].kind) : GameRules.enemyDamage
            damageBuilding(building, amount: damage)
        }
        updateBuildingAttacks(dt: dt)
        return holding
    }

    private func combatTarget(for index: Int) -> Int? {
        let assigned = units[index].attackTarget
        if units.indices.contains(assigned), isMobile(assigned),
           factionsAreHostile(units[index].faction, units[assigned].faction) {
            return assigned
        }
        units[index].attackTarget = -1
        return nearestHostileUnit(
            to: units[index].position,
            faction: units[index].faction,
            range: GameRules.attackRange
        )
    }

    private func nearestHostileUnit(
        to position: SIMD3<Float>,
        faction: Int,
        range: Float
    ) -> Int? {
        var result: Int?
        var best = range * range
        for index in units.indices where isMobile(index) && factionsAreHostile(faction, units[index].faction) {
            let distance = squaredDistance(position, units[index].position)
            if distance < best || (distance == best && index < (result ?? Int.max)) {
                result = index
                best = distance
            }
        }
        return result
    }

    private func nearestHostileBuilding(
        to position: SIMD3<Float>,
        faction: Int,
        range: Float
    ) -> Int? {
        var result: Int?
        var best = range * range
        for index in buildings.indices where buildings[index].health > 0
            && factionsAreHostile(faction, buildings[index].faction) {
            let distance = squaredDistance(position, buildings[index].position)
            if distance < best || (distance == best && index < (result ?? Int.max)) {
                result = index
                best = distance
            }
        }
        return result
    }

    private func retarget(_ index: Int, toward target: SIMD3<Float>) {
        var reserved = occupiedCells(excluding: [index])
        guard let goal = GamePathing.nearestFreeCell(
            to: cell(for: target), blocked: blockedCells, reserved: reserved,
            gridSize: GameRules.gridSize
        ) else { return }
        units[index].goal = goal
        units[index].order = takeOrder()
        units[index].path = []
        reserved.insert(goal)
        flowsDirty = true
    }

    private func killUnit(_ index: Int) {
        units[index].health = 0
        units[index].selected = false
        let garrison = units[index].garrisonedIn
        clearOrder(index)
        units[index].garrisonedIn = -1
        if buildings.indices.contains(garrison) {
            buildings[garrison].garrison.removeAll { $0 == index }
        }
        flowsDirty = true
    }

    private func damageBuilding(_ index: Int, amount: Float) {
        let defense = Float(buildingDefensePoints(index))
        let baseHealth = GameRules.buildingHitPoints[buildings[index].kind]
        let hitPointFactor = buildingMaxHitPoints(index) / baseHealth
        buildings[index].health -= amount / ((1 + defense * 0.35) * hitPointFactor)
        guard buildings[index].health <= 0 else { return }
        buildings[index].health = 0
        buildings[index].selected = false
        buildings[index].productionQueue = []
        buildings[index].productionTimer = 0
        for unit in buildings[index].garrison where units.indices.contains(unit) && units[unit].health > 0 {
            killUnit(unit)
        }
        buildings[index].garrison = []
        for unit in units.indices where units[unit].constructionTarget == index { clearOrder(unit) }
        refreshBlockedCells()
        flowsDirty = true
    }

    private func updateBuildingAttacks(dt: Float) {
        for index in buildings.indices where buildingIsComplete(index) {
            buildings[index].cooldown = max(0, buildings[index].cooldown - dt)
            let attack = buildingAttackPoints(index)
            guard attack > 0, buildings[index].cooldown <= 0,
                  let target = nearestHostileUnit(
                      to: buildings[index].position, faction: buildings[index].faction,
                      range: GameRules.buildingAttackRange
                  ) else { continue }
            buildings[index].cooldown = GameRules.buildingAttackCooldown
            units[target].health -= Float(attack) * GameRules.buildingDamagePerPoint
            if units[target].health <= 0 { killUnit(target) }
        }
    }

    private func acquireTargets() {
        for index in units.indices where isMobile(index)
            && (index + frame).isMultiple(of: GameRules.targetAcquireSlices)
            && !units[index].holdPosition && units[index].constructionTarget < 0
            && units[index].workBuilding < 0 && units[index].goal < 0
            && units[index].attackTarget < 0 {
            guard let target = nearestHostileUnit(
                to: units[index].position, faction: units[index].faction, range: 11
            ) else { continue }
            units[index].attackTarget = target
            units[index].attackMove = true
            retarget(index, toward: units[target].position)
        }
    }

    private func updateEnemyAI(dt: Float) {
        guard enemyAIEnabled else { return }
        enemyAttackTimer = max(0, enemyAttackTimer - dt)
        enemyThinkTimer -= dt
        guard enemyThinkTimer <= 0 else { return }
        enemyThinkTimer += aiDifficulty.thinkInterval

        for faction in activeEnemyFactions() {
            ensureFaction(faction)
            addEnemyIncome(faction: faction)
            guard enemyAttackTimer <= 0 else { continue }
            let group = units.indices.filter { isMobile($0) && units[$0].faction == faction }
            let targets = units.indices.filter {
                isMobile($0) && factionsAreHostile(faction, units[$0].faction)
            }
            func groupDistance(to target: Int) -> Float {
                group.map { squaredDistance(units[$0].position, units[target].position) }.min()
                    ?? Float.greatestFiniteMagnitude
            }
            guard !group.isEmpty,
                  let target = targets.min(by: {
                      let left = groupDistance(to: $0)
                      let right = groupDistance(to: $1)
                      return left == right ? $0 < $1 : left < right
                  }) else { continue }
            setFactionOrder(group, target: units[target].position, attackTarget: target)
        }
    }

    private func activeEnemyFactions() -> [Int] {
        Set(units.filter { $0.health > 0 && $0.faction != GameRules.playerFaction }.map(\.faction)).sorted()
    }

    private func addEnemyIncome(faction: Int) {
        let workers = units.reduce(0) {
            $0 + ($1.faction == faction && $1.health > 0 && $1.kind == GameRules.workerKind ? 1 : 0)
        }
        let multiplier = aiDifficulty.incomeMultiplier
        factionResourceStock[faction][GameRules.food] += Int(Float(8 + workers * 2) * multiplier)
        factionResourceStock[faction][GameRules.wood] += Int(Float(10 + workers) * multiplier)
        factionResourceStock[faction][GameRules.stone] += Int(4 * multiplier)
        factionResourceStock[faction][GameRules.gold] += Int(2 * multiplier)
    }

    private func setFactionOrder(_ indices: [Int], target: SIMD3<Float>, attackTarget: Int) {
        let selected = indices.filter { isMobile($0) }.sorted()
        var reserved = occupiedCells(excluding: Set(selected))
        let goals = GamePathing.formationGoals(
            count: selected.count, around: target, blocked: blockedCells,
            reserved: &reserved, gridSize: GameRules.gridSize, terrainHalf: GameRules.terrainHalf
        )
        let order = takeOrder()
        for (index, goal) in zip(selected, goals) {
            clearOrder(index)
            units[index].goal = goal
            units[index].order = order
            units[index].attackMove = true
            units[index].attackTarget = attackTarget
        }
        flowsDirty = true
    }

    private func checkMatchEnd() {
        let playerAlive = units.contains { $0.health > 0 && $0.faction == GameRules.playerFaction }
            || buildings.contains { $0.health > 0 && $0.faction == GameRules.playerFaction }
        let enemyAlive = units.contains { $0.health > 0 && factionsAreHostile($0.faction, GameRules.playerFaction) }
            || buildings.contains { $0.health > 0 && factionsAreHostile($0.faction, GameRules.playerFaction) }
        if !enemyAlive { match = .finished(reason: "enemy_annihilated") }
        else if !playerAlive { match = .finished(reason: "player_annihilated") }
    }

    private func friendlyUnits(from indices: [Int]) -> [Int] {
        Array(Set(indices)).filter {
            units.indices.contains($0) && units[$0].faction == GameRules.playerFaction
                && units[$0].health > 0 && units[$0].garrisonedIn < 0
        }.sorted()
    }

    private func occupiedCells(excluding: Set<Int> = []) -> Set<Int> {
        var occupied = blockedCells
        for index in units.indices where isMobile(index) && !excluding.contains(index) {
            occupied.insert(cell(for: units[index].position))
            if units[index].goal >= 0 { occupied.insert(units[index].goal) }
        }
        return occupied
    }

    private func refreshBlockedCells() {
        buildingCells = GameWorldBuilder.makeBuildingCells(buildings)
        let terrain = GameWorldBuilder.makeTerrainBlockedCells(
            heights: terrainHeights, water: terrainWater, obstacles: terrainObstacles
        )
        blockedCells = Set(obstacleCells + buildingCells + resourceCells + terrain)
    }

    private func isMobile(_ index: Int) -> Bool {
        units[index].health > 0 && units[index].garrisonedIn < 0
    }

    private func takeOrder() -> Int {
        defer { nextOrder += 1 }
        return nextOrder
    }

    private func point(_ command: MultiplayerCommand) -> SIMD3<Float> {
        SIMD3<Float>(command.x, 0, command.z)
    }

    private func cell(for point: SIMD3<Float>) -> Int {
        GamePathing.cell(for: point, gridSize: GameRules.gridSize, terrainHalf: GameRules.terrainHalf)
    }

    private func center(of cell: Int) -> SIMD3<Float> {
        GamePathing.center(of: cell, gridSize: GameRules.gridSize, terrainHalf: GameRules.terrainHalf)
    }

    private func squaredDistance(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>) -> Float {
        let x = lhs.x - rhs.x
        let z = lhs.z - rhs.z
        return x * x + z * z
    }

    private func padded(_ values: [Int], count: Int, fill: Int = 0) -> [Int] {
        Array((values + Array(repeating: fill, count: max(0, count - values.count))).prefix(count))
    }
}

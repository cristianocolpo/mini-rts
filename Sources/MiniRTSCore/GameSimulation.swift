import Foundation

public enum GameMatchState: Equatable, Sendable {
    case running
    case finished(reason: String)
}

public enum MultiplayerSnapshotPrivacy {
    public static func updatedVisibility(
        _ previous: [UInt8],
        from snapshot: MultiplayerSnapshot,
        forViewer faction: Int
    ) -> [UInt8] {
        var grid = previous.count == GameRules.cellCount
            ? previous
            : Array(
                repeating: MultiplayerProtocol.visibilityUnseen,
                count: GameRules.cellCount
            )
        for index in grid.indices where grid[index] == MultiplayerProtocol.visibilityVisible {
            grid[index] = MultiplayerProtocol.visibilityExplored
        }
        for unit in snapshot.units where unit.health > 0 && unit.garrisonedIn < 0
            && factionsAreAllied(unit.faction, faction, in: snapshot) {
            reveal(x: unit.x, z: unit.z, radius: 11, in: &grid)
        }
        for building in snapshot.buildings where building.health > 0
            && factionsAreAllied(building.faction, faction, in: snapshot) {
            reveal(x: building.x, z: building.z, radius: 18, in: &grid)
        }
        return grid
    }

    public static func redactedSnapshot(
        _ authority: MultiplayerSnapshot,
        visibility: [UInt8],
        knownResourceAmounts: inout [Int],
        forViewer faction: Int
    ) -> MultiplayerSnapshot {
        precondition(
            (0..<MultiplayerProtocol.maxSnapshotFactions).contains(faction),
            "Snapshot viewer faction is outside the supported range"
        )
        var snapshot = authority
        snapshot.visibilityViewerFaction = faction
        snapshot.visibilityWidth = GameRules.gridSize
        snapshot.visibilityHeight = GameRules.gridSize
        snapshot.visibility = visibility
        for index in snapshot.factionMapKnowledge.indices where index != faction {
            snapshot.factionMapKnowledge[index] = 0
        }
        snapshot.tributeAgreements = snapshot.tributeAgreements.filter {
            $0.payer == faction || $0.recipient == faction
        }
        if faction != GameRules.playerFaction { snapshot.diplomacyMessage = "" }
        redactEconomy(in: &snapshot, forViewer: faction)
        cacheVisibleResources(
            in: snapshot,
            visibility: visibility,
            knownAmounts: &knownResourceAmounts
        )

        var hiddenUnits: Set<Int> = []
        for index in snapshot.units.indices {
            let state = snapshot.units[index]
            snapshot.units[index].enemy = factionsAreHostile(
                state.faction,
                faction,
                in: snapshot
            )
            guard snapshot.units[index].enemy else { continue }
            if state.health <= 0 || state.garrisonedIn >= 0 {
                hiddenUnits.insert(index)
                snapshot.units[index] = redactedUnitState(forViewer: faction)
                continue
            }
            if isVisible(x: state.x, z: state.z, in: visibility) {
                redactHostileUnitIntent(at: index, in: &snapshot)
                continue
            }
            hiddenUnits.insert(index)
            snapshot.units[index] = redactedUnitState(forViewer: faction)
        }

        var hiddenBuildings: Set<Int> = []
        for index in snapshot.buildings.indices {
            let state = snapshot.buildings[index]
            snapshot.buildings[index].enemy = factionsAreHostile(
                state.faction,
                faction,
                in: snapshot
            )
            if snapshot.buildings[index].enemy && state.health <= 0 {
                hiddenBuildings.insert(index)
                snapshot.buildings[index] = redactedBuildingState(forViewer: faction)
                continue
            }
            guard snapshot.buildings[index].enemy,
                  !isVisible(x: state.x, z: state.z, in: visibility) else {
                if snapshot.buildings[index].enemy {
                    redactHostileBuildingContents(at: index, in: &snapshot)
                }
                continue
            }
            hiddenBuildings.insert(index)
            snapshot.buildings[index] = redactedBuildingState(forViewer: faction)
        }
        for index in snapshot.continuousProductionKinds.indices
            where authority.buildings.indices.contains(index) &&
                authority.buildings[index].faction != faction {
            snapshot.continuousProductionKinds[index] = -1
        }

        let hiddenResources = redactUnobservedResources(
            in: &snapshot,
            visibility: visibility,
            knownAmounts: knownResourceAmounts
        )
        redactHiddenReferences(
            in: &snapshot,
            hiddenUnits: hiddenUnits,
            hiddenBuildings: hiddenBuildings,
            hiddenResources: hiddenResources
        )
        padEntitySlots(in: &snapshot, forViewer: faction)
        return snapshot
    }

    private static func team(for faction: Int, in teams: [Int]) -> Int {
        teams.indices.contains(faction) ? teams[faction] : faction
    }

    private static func factionsAreAllied(
        _ lhs: Int, _ rhs: Int, in snapshot: MultiplayerSnapshot
    ) -> Bool {
        if lhs == rhs { return true }
        if let relation = relation(lhs, rhs, in: snapshot.factionRelations) {
            return relation == GameDiplomaticStatus.allied.rawValue
        }
        return team(for: lhs, in: snapshot.factionTeams) == team(for: rhs, in: snapshot.factionTeams)
    }

    private static func factionsAreHostile(
        _ lhs: Int, _ rhs: Int, in snapshot: MultiplayerSnapshot
    ) -> Bool {
        if let forward = relation(lhs, rhs, in: snapshot.factionRelations),
           let reverse = relation(rhs, lhs, in: snapshot.factionRelations) {
            return forward == GameDiplomaticStatus.hostile.rawValue
                || reverse == GameDiplomaticStatus.hostile.rawValue
        }
        return team(for: lhs, in: snapshot.factionTeams) != team(for: rhs, in: snapshot.factionTeams)
    }

    private static func relation(_ lhs: Int, _ rhs: Int, in values: [[Int]]) -> Int? {
        guard values.indices.contains(lhs), values[lhs].indices.contains(rhs) else { return nil }
        return values[lhs][rhs]
    }

    private static func reveal(
        x: Float,
        z: Float,
        radius: Int,
        in grid: inout [UInt8]
    ) {
        let origin = cell(x: x, z: z)
        let originX = GamePathing.cellX(origin, gridSize: GameRules.gridSize)
        let originZ = GamePathing.cellZ(origin, gridSize: GameRules.gridSize)
        let squaredRadius = radius * radius
        for cellZ in max(0, originZ - radius)...min(GameRules.gridSize - 1, originZ + radius) {
            let dz = cellZ - originZ
            for cellX in max(0, originX - radius)...min(GameRules.gridSize - 1, originX + radius) {
                let dx = cellX - originX
                guard dx * dx + dz * dz <= squaredRadius else { continue }
                grid[GamePathing.index(x: cellX, z: cellZ, gridSize: GameRules.gridSize)] =
                    MultiplayerProtocol.visibilityVisible
            }
        }
    }

    private static func isVisible(x: Float, z: Float, in visibility: [UInt8]) -> Bool {
        let positionCell = cell(x: x, z: z)
        return visibility.indices.contains(positionCell)
            && visibility[positionCell] == MultiplayerProtocol.visibilityVisible
    }

    private static func cell(x: Float, z: Float) -> Int {
        GamePathing.cell(
            for: SIMD3<Float>(x, 0, z),
            gridSize: GameRules.gridSize,
            terrainHalf: GameRules.terrainHalf
        )
    }

    private static func cacheVisibleResources(
        in snapshot: MultiplayerSnapshot,
        visibility: [UInt8],
        knownAmounts: inout [Int]
    ) {
        if knownAmounts.count != snapshot.resources.count {
            var resized = Array(repeating: -1, count: snapshot.resources.count)
            for index in 0..<min(knownAmounts.count, resized.count) {
                resized[index] = knownAmounts[index]
            }
            knownAmounts = resized
        }
        for index in snapshot.resources.indices {
            let resource = snapshot.resources[index]
            let resourceCell = cell(x: resource.x, z: resource.z)
            guard visibility.indices.contains(resourceCell),
                  visibility[resourceCell] == MultiplayerProtocol.visibilityVisible else {
                continue
            }
            knownAmounts[index] = resource.amount
        }
    }

    private static func redactEconomy(
        in snapshot: inout MultiplayerSnapshot,
        forViewer faction: Int
    ) {
        let emptyStock = Array(repeating: 0, count: GameRules.resourceTypeCount)
        let viewerStock = snapshot.factionResourceStock.indices.contains(faction)
            ? padded(snapshot.factionResourceStock[faction], count: GameRules.resourceTypeCount)
            : emptyStock
        let viewerCap = snapshot.factionPopulationCaps.indices.contains(faction)
            ? snapshot.factionPopulationCaps[faction] : 0
        snapshot.resourceStock = viewerStock
        snapshot.populationCap = viewerCap
        var visibleStocks = Array(
            repeating: emptyStock,
            count: MultiplayerProtocol.maxSnapshotFactions
        )
        visibleStocks[faction] = viewerStock
        for partner in visibleStocks.indices where partner != faction {
            guard factionsAreAllied(partner, faction, in: snapshot),
                  snapshot.factionResourceStock.indices.contains(partner) else { continue }
            visibleStocks[partner] = padded(
                snapshot.factionResourceStock[partner], count: GameRules.resourceTypeCount
            )
        }
        snapshot.factionResourceStock = visibleStocks
        snapshot.factionPopulationCaps = Array(
            repeating: 0,
            count: MultiplayerProtocol.maxSnapshotFactions
        )
        snapshot.factionPopulationCaps[faction] = viewerCap
    }

    private static func redactHostileUnitIntent(
        at index: Int,
        in snapshot: inout MultiplayerSnapshot
    ) {
        snapshot.units[index].goal = -1
        snapshot.units[index].order = 0
        snapshot.units[index].attackMove = false
        snapshot.units[index].attackTarget = -1
        snapshot.units[index].holdPosition = false
        snapshot.units[index].patrolStart = -1
        snapshot.units[index].patrolEnd = -1
        snapshot.units[index].resourceTarget = -1
        snapshot.units[index].carrying = 0
        snapshot.units[index].carryingKind = -1
        snapshot.units[index].returningResource = false
        snapshot.units[index].garrisonedIn = -1
        snapshot.units[index].garrisonTarget = -1
        snapshot.units[index].constructionTarget = -1
        snapshot.units[index].workBuilding = -1
        snapshot.units[index].workAnimation = GameUnitWorkAnimation.none.rawValue
    }

    private static func redactHostileBuildingContents(
        at index: Int,
        in snapshot: inout MultiplayerSnapshot
    ) {
        snapshot.buildings[index].garrison = []
        snapshot.buildings[index].productionQueue = []
        snapshot.buildings[index].productionTimer = 0
        snapshot.buildings[index].constructionGroup = -1
    }

    private static func redactUnobservedResources(
        in snapshot: inout MultiplayerSnapshot,
        visibility: [UInt8],
        knownAmounts: [Int]
    ) -> Set<Int> {
        var hidden: Set<Int> = []
        for index in snapshot.resources.indices {
            let resource = snapshot.resources[index]
            let resourceCell = cell(x: resource.x, z: resource.z)
            let state = visibility.indices.contains(resourceCell)
                ? visibility[resourceCell] : MultiplayerProtocol.visibilityUnseen
            if state == MultiplayerProtocol.visibilityExplored {
                let amount = knownAmounts.indices.contains(index)
                    ? max(0, knownAmounts[index]) : 0
                snapshot.resources[index].amount = amount
                if snapshot.resourceAmounts.indices.contains(index) {
                    snapshot.resourceAmounts[index] = amount
                }
                continue
            }
            guard state == MultiplayerProtocol.visibilityUnseen else { continue }
            hidden.insert(index)
            snapshot.resources[index] = MultiplayerResourceState(
                x: 0, y: 0, z: 0, amount: 0, kind: 0, style: 0
            )
            if snapshot.resourceAmounts.indices.contains(index) {
                snapshot.resourceAmounts[index] = 0
            }
        }
        return hidden
    }

    private static func redactHiddenReferences(
        in snapshot: inout MultiplayerSnapshot,
        hiddenUnits: Set<Int>,
        hiddenBuildings: Set<Int>,
        hiddenResources: Set<Int>
    ) {
        for index in snapshot.units.indices {
            if hiddenUnits.contains(snapshot.units[index].attackTarget) {
                snapshot.units[index].attackTarget = -1
            }
            if hiddenResources.contains(snapshot.units[index].resourceTarget) {
                snapshot.units[index].resourceTarget = -1
            }
            if hiddenBuildings.contains(snapshot.units[index].garrisonedIn) {
                snapshot.units[index].garrisonedIn = -1
            }
            if hiddenBuildings.contains(snapshot.units[index].garrisonTarget) {
                snapshot.units[index].garrisonTarget = -1
            }
            if hiddenBuildings.contains(snapshot.units[index].constructionTarget) {
                snapshot.units[index].constructionTarget = -1
            }
        }
        for index in snapshot.buildings.indices {
            snapshot.buildings[index].garrison.removeAll(where: hiddenUnits.contains)
        }
    }

    private static func padEntitySlots(
        in snapshot: inout MultiplayerSnapshot,
        forViewer faction: Int
    ) {
        let unit = redactedUnitState(forViewer: faction)
        let building = redactedBuildingState(forViewer: faction)
        while snapshot.units.count < MultiplayerProtocol.maxSnapshotUnits {
            snapshot.units.append(unit)
        }
        while snapshot.buildings.count < MultiplayerProtocol.maxSnapshotBuildings {
            snapshot.buildings.append(building)
        }
    }

    private static func redactedUnitState(forViewer faction: Int) -> MultiplayerUnitState {
        MultiplayerUnitState(
            x: 0, y: 0, z: 0, kind: 0, health: 0, enemy: false, faction: faction,
            goal: -1, order: 0, attackMove: false, attackTarget: -1,
            holdPosition: false, patrolStart: -1, patrolEnd: -1,
            resourceTarget: -1, carrying: 0, carryingKind: -1,
            returningResource: false, garrisonedIn: -1, garrisonTarget: -1,
            constructionTarget: -1
        )
    }

    private static func redactedBuildingState(forViewer faction: Int) -> MultiplayerBuildingState {
        MultiplayerBuildingState(
            x: 0, y: 0, z: 0, kind: 0, level: 1, health: 0,
            enemy: false, faction: faction, garrison: [], productionQueue: [],
            productionTimer: 0, constructionProgress: 1, rotationY: 0,
            constructionGroup: -1
        )
    }

    private static func padded(_ values: [Int], count: Int) -> [Int] {
        Array((values + Array(repeating: 0, count: max(0, count - values.count))).prefix(count))
    }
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
    public private(set) var continuousProductionKinds: [Int]
    public private(set) var resourceNodes: [GameResourceNode]
    public private(set) var resourceStock: [Int]
    public private(set) var factionResourceStock: [[Int]]
    public private(set) var factionPopulationCaps: [Int]
    public private(set) var factionTeams: [Int]
    public private(set) var factionRelations: [[GameDiplomaticStatus]]
    public private(set) var factionMapKnowledge: [Int]
    public private(set) var tributeAgreements: [GameTributeAgreement]
    public private(set) var diplomacyMessage: String
    public private(set) var unitUpgradeLevels: [Int]
    public private(set) var researchedTechnologies: Set<Int>
    public private(set) var activeTechnology: Int
    public private(set) var technologyResearchRemaining: Float
    public private(set) var populationCap: Int
    public private(set) var frame = 0
    public private(set) var match: GameMatchState = .running
    public private(set) var isReplica = false
    public private(set) var visibilityViewerFaction: Int

    public var visibility: [UInt8] {
        guard visibilityByFaction.indices.contains(visibilityViewerFaction) else { return [] }
        return visibilityByFaction[visibilityViewerFaction]
    }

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
    private var visibilityByFaction: [[UInt8]]
    private var knownResourceAmountsByFaction: [[Int]]

    private static let unitSightRadius = 11
    private static let buildingSightRadius = 18

    public init(
        initialUnitCount: Int = GameRules.defaultUnitCount,
        aiDifficulty: GameAIDifficulty = .medio,
        visibilityViewerFaction: Int = GameRules.playerFaction,
        startingResourceStock: [Int] = [],
        initialWorld: GameWorld? = nil
    ) {
        precondition(
            (0..<MultiplayerProtocol.maxSnapshotFactions).contains(visibilityViewerFaction),
            "Visibility viewer faction is outside the supported range"
        )
        let world = initialWorld ?? GameWorldBuilder.makeWorld(initialUnitCount: initialUnitCount)
        terrainHeights = world.terrainHeights
        terrainWater = world.terrainWater
        terrainObstacles = world.terrainObstacles
        obstacleCells = world.obstacleCells
        buildingCells = world.buildingCells
        resourceCells = world.resourceCells
        blockedCells = world.blockedCells
        units = world.units
        buildings = world.buildings
        continuousProductionKinds = Array(repeating: -1, count: world.buildings.count)
        resourceNodes = world.resources
        resourceStock = Array(startingResourceStock.prefix(GameRules.resourceTypeCount)).map {
            min(MultiplayerProtocol.maxResourceAmount, max(0, $0))
        }
        resourceStock += Array(
            repeating: 0,
            count: GameRules.resourceTypeCount - resourceStock.count
        )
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
        factionRelations = GameRules.defaultFactionRelations
        factionMapKnowledge = Array(repeating: 0, count: MultiplayerProtocol.maxSnapshotFactions)
        tributeAgreements = []
        diplomacyMessage = "Scegli un interlocutore e prepara i termini dell'accordo."
        unitUpgradeLevels = Array(repeating: 1, count: GameRules.unitTypeCount)
        researchedTechnologies = []
        activeTechnology = -1
        technologyResearchRemaining = 0
        self.aiDifficulty = aiDifficulty
        enemyThinkTimer = aiDifficulty.thinkInterval
        enemyAttackTimer = aiDifficulty.attackDelay
        self.visibilityViewerFaction = visibilityViewerFaction
        visibilityByFaction = Array(
            repeating: Array(repeating: MultiplayerProtocol.visibilityUnseen, count: GameRules.cellCount),
            count: MultiplayerProtocol.maxSnapshotFactions
        )
        knownResourceAmountsByFaction = Array(
            repeating: Array(repeating: -1, count: resourceNodes.count),
            count: MultiplayerProtocol.maxSnapshotFactions
        )
        refreshVisibility(for: visibilityViewerFaction)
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

    /// Complete local state for the trusted authority. Remote players must receive
    /// `makeSnapshot(forViewer:)` so hidden hostile state is not disclosed.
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
                    constructionTarget: $0.constructionTarget,
                    workBuilding: $0.workBuilding,
                    facing: $0.facing,
                    workAnimation: $0.workAnimation,
                    visualAnimation: visualAnimation(for: $0)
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
            continuousProductionKinds: continuousProductionKinds,
            resourceAmounts: resourceNodes.map(\.amount),
            resourceStock: resourceStock,
            factionResourceStock: factionResourceStock,
            factionPopulationCaps: factionPopulationCaps,
            factionTeams: factionTeams,
            factionRelations: factionRelations.map { $0.map(\.rawValue) },
            factionMapKnowledge: factionMapKnowledge,
            tributeAgreements: tributeAgreements,
            diplomacyMessage: diplomacyMessage,
            unitUpgradeLevels: unitUpgradeLevels,
            populationCap: populationCap,
            resources: resourceNodes.map {
                MultiplayerResourceState(
                    x: $0.position.x, y: $0.position.y, z: $0.position.z,
                    amount: $0.amount, kind: $0.kind, style: $0.style
                )
            },
            researchedTechnologies: researchedTechnologies.sorted(),
            activeTechnology: activeTechnology,
            technologyResearchRemaining: technologyResearchRemaining
        )
    }

    private func visualAnimation(for unit: GameUnit) -> Int {
        if unit.kind == GameRules.workerKind,
           unit.workAnimation > GameUnitWorkAnimation.none.rawValue {
            return unit.workAnimation + 3
        }
        if unit.cooldown > 0 { return GameUnitVisualAnimation.attack.rawValue }
        if !unit.path.isEmpty || unit.goal >= 0 { return GameUnitVisualAnimation.move.rawValue }
        if unit.holdPosition { return GameUnitVisualAnimation.defend.rawValue }
        return GameUnitVisualAnimation.idle.rawValue
    }

    /// Keeps entity slots stable because multiplayer commands use array indices as IDs.
    /// Fixed-size placeholder slots also hide hostile production while units are unseen.
    public func makeSnapshot(forViewer faction: Int) -> MultiplayerSnapshot {
        precondition(
            (0..<MultiplayerProtocol.maxSnapshotFactions).contains(faction),
            "Snapshot viewer faction is outside the supported range"
        )
        refreshVisibility(for: faction)
        let viewerVisibility = visibilityByFaction[faction]
        var knownAmounts = knownResourceAmountsByFaction[faction]
        let snapshot = MultiplayerSnapshotPrivacy.redactedSnapshot(
            makeSnapshot(),
            visibility: viewerVisibility,
            knownResourceAmounts: &knownAmounts,
            forViewer: faction
        )
        knownResourceAmountsByFaction[faction] = knownAmounts
        return snapshot
    }

    public func setVisibilityViewerFaction(_ faction: Int) {
        guard (0..<MultiplayerProtocol.maxSnapshotFactions).contains(faction) else { return }
        visibilityViewerFaction = faction
        refreshVisibility(for: faction)
    }

    public func relation(between lhs: Int, _ rhs: Int) -> GameDiplomaticStatus {
        guard lhs >= 0, rhs >= 0 else { return .hostile }
        ensureFaction(max(lhs, rhs))
        return factionRelations[lhs][rhs]
    }

    public func hasCompletedMarket(faction: Int = GameRules.playerFaction) -> Bool {
        buildings.indices.contains {
            buildings[$0].faction == faction && buildings[$0].kind == GameRules.marketKind
                && buildingIsComplete($0)
        }
    }

    public func tradeReceiveLimit(for offeredAmount: Int) -> Int {
        let rate: Float = technologyIsResearched(GameRules.technologyGlassblowing) ? 1 : 0.8
        return Int((Float(max(0, offeredAmount)) * rate).rounded(.down))
    }

    public func visibilityState(at cell: Int) -> UInt8 {
        guard visibility.indices.contains(cell) else { return MultiplayerProtocol.visibilityUnseen }
        return visibility[cell]
    }

    public func isVisible(cell: Int) -> Bool {
        visibilityState(at: cell) == MultiplayerProtocol.visibilityVisible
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
                constructionTarget: $0.constructionTarget,
                workBuilding: $0.workBuilding ?? -1,
                facing: $0.facing ?? 0,
                workAnimation: $0.workAnimation ?? GameUnitWorkAnimation.none.rawValue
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
        continuousProductionKinds = padded(
            snapshot.continuousProductionKinds,
            count: buildings.count,
            fill: -1
        )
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
        factionRelations = decodedRelations(snapshot.factionRelations)
        factionMapKnowledge = padded(snapshot.factionMapKnowledge, count: MultiplayerProtocol.maxSnapshotFactions)
        tributeAgreements = snapshot.tributeAgreements
        diplomacyMessage = snapshot.diplomacyMessage
        unitUpgradeLevels = padded(snapshot.unitUpgradeLevels, count: GameRules.unitTypeCount, fill: 1)
        researchedTechnologies = Set(snapshot.researchedTechnologies.filter(GameRules.technologies.indices.contains))
        activeTechnology = GameRules.technologies.indices.contains(snapshot.activeTechnology) ? snapshot.activeTechnology : -1
        technologyResearchRemaining = max(0, snapshot.technologyResearchRemaining)
        populationCap = snapshot.populationCap
        frame = max(frame, snapshot.frame)
        while factionResourceStock.count < 4 {
            factionResourceStock.append(Array(repeating: 0, count: GameRules.resourceTypeCount))
        }
        while factionPopulationCaps.count < 4 { factionPopulationCaps.append(GameRules.enemyStartingPopulationCap) }
        while factionTeams.count < 4 { factionTeams.append(1) }
        while factionRelations.count < MultiplayerProtocol.maxSnapshotFactions {
            factionRelations.append(Array(repeating: .neutral, count: MultiplayerProtocol.maxSnapshotFactions))
        }
        for faction in factionRelations.indices {
            while factionRelations[faction].count < MultiplayerProtocol.maxSnapshotFactions {
                factionRelations[faction].append(faction == factionRelations[faction].count ? .allied : .neutral)
            }
        }
        for faction in factionResourceStock.indices {
            factionResourceStock[faction] = padded(
                factionResourceStock[faction], count: GameRules.resourceTypeCount
            )
        }
        let stockFaction = snapshot.visibility.isEmpty
            ? GameRules.playerFaction : snapshot.visibilityViewerFaction
        factionResourceStock[stockFaction] = resourceStock
        factionPopulationCaps[stockFaction] = populationCap
        nextOrder = max(1, (units.map(\.order).filter { $0 > 0 }.max() ?? 0) + 1)
        nextConstructionGroup = max(1, (buildings.map(\.constructionGroup).max() ?? 0) + 1)
        pendingCommands.removeAll(keepingCapacity: true)
        accumulator = 0
        match = .running
        isReplica = true
        visibilityByFaction = Array(
            repeating: Array(repeating: MultiplayerProtocol.visibilityUnseen, count: GameRules.cellCount),
            count: MultiplayerProtocol.maxSnapshotFactions
        )
        knownResourceAmountsByFaction = Array(
            repeating: Array(repeating: -1, count: resourceNodes.count),
            count: MultiplayerProtocol.maxSnapshotFactions
        )
        if snapshot.visibility.isEmpty {
            visibilityViewerFaction = -1
        } else {
            visibilityViewerFaction = snapshot.visibilityViewerFaction
            visibilityByFaction[visibilityViewerFaction] = snapshot.visibility
            cacheObservedResourceAmounts(
                for: visibilityViewerFaction,
                visibility: snapshot.visibility,
                includeExplored: true
            )
        }
        refreshBlockedCells()
        flowsDirty = true
    }

    private func decodedRelations(_ values: [[Int]]) -> [[GameDiplomaticStatus]] {
        guard !values.isEmpty else { return GameRules.defaultFactionRelations }
        var result = Array(
            repeating: Array(
                repeating: GameDiplomaticStatus.neutral,
                count: MultiplayerProtocol.maxSnapshotFactions
            ),
            count: MultiplayerProtocol.maxSnapshotFactions
        )
        for faction in result.indices { result[faction][faction] = .allied }
        for row in values.indices where result.indices.contains(row) {
            for column in values[row].indices where result[row].indices.contains(column) {
                if let status = GameDiplomaticStatus(rawValue: values[row][column]) {
                    result[row][column] = status
                }
            }
        }
        return result
    }

    private func tick() {
        frame += 1
        drainCommands()
        updateGathering(dt: Self.fixedTick)
        updateConstruction(dt: Self.fixedTick)
        updateProduction(dt: Self.fixedTick)
        updateTechnologyResearch(dt: Self.fixedTick)
        updateBuildingIncome(dt: Self.fixedTick)
        updateRegularTributes()
        updateEnemyAI(dt: Self.fixedTick)
        let holding = updateCombat(dt: Self.fixedTick)
        acquireTargets()
        if flowsDirty { rebuildFlows() }
        planUnitSteps()
        moveUnits(dt: Self.fixedTick, holding: holding)
        checkMatchEnd()
        refreshVisibility(for: visibilityViewerFaction)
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
        case "assignFood": assignWorkers(command.units, toFoodBuilding: command.building)
        case "garrison": garrison(command.units, in: command.building)
        case "produce": queueUnit(command.unitKind, in: command.building)
        case "continuousProduce": toggleContinuousProduction(in: command.building)
        case "unitUpgrade": upgradeUnit(command.unitKind, in: command.building)
        case "technology": researchTechnology(command.command, in: command.building)
        case "relation": setPlayerRelation(with: command.target, rawStatus: command.command)
        case "trade": tradeResources(with: command.target, values: command.units)
        case "diplomacy": evaluateDiplomaticProposal(
            with: command.target, desiredRelation: command.command, values: command.units
        )
        case "upgrade": upgradeBuilding(command.building)
        case "cancelQueue": cancelProduction(in: command.building)
        case "eject": ejectGarrison(from: command.building)
        default: break
        }
    }

    private func setPlayerRelation(with faction: Int, rawStatus: Int) {
        guard faction > GameRules.playerFaction,
              faction < MultiplayerProtocol.maxSnapshotFactions,
              let status = GameDiplomaticStatus(rawValue: rawStatus) else { return }
        ensureFaction(faction)
        factionRelations[GameRules.playerFaction][faction] = status
        factionRelations[faction][GameRules.playerFaction] = status
        if status == .hostile {
            tributeAgreements.removeAll {
                ($0.payer == GameRules.playerFaction && $0.recipient == faction) ||
                    ($0.payer == faction && $0.recipient == GameRules.playerFaction)
            }
            diplomacyMessage = "Guerra dichiarata a " + GameRules.factionProfiles[faction].name + ". I tributi sono cessati."
        }
        for index in units.indices {
            units[index].enemy = factionsAreHostile(units[index].faction, GameRules.playerFaction)
            if units[index].attackTarget >= 0,
               units.indices.contains(units[index].attackTarget),
               !factionsAreHostile(units[index].faction, units[units[index].attackTarget].faction) {
                clearOrder(index)
            }
        }
        for index in buildings.indices {
            buildings[index].enemy = factionsAreHostile(buildings[index].faction, GameRules.playerFaction)
        }
        flowsDirty = true
        refreshVisibility(for: GameRules.playerFaction)
    }

    private func tradeResources(with faction: Int, values: [Int]) {
        guard values.count == 4, faction > GameRules.playerFaction,
              faction < MultiplayerProtocol.maxSnapshotFactions,
              relation(between: GameRules.playerFaction, faction).canTrade,
              hasCompletedMarket() else { return }
        let sendKind = values[0]
        let sendAmount = values[1]
        let receiveKind = values[2]
        let receiveAmount = values[3]
        guard (0..<GameRules.resourceTypeCount).contains(sendKind),
              (0..<GameRules.resourceTypeCount).contains(receiveKind),
              sendKind != receiveKind, sendAmount > 0, receiveAmount > 0,
              receiveAmount <= tradeReceiveLimit(for: sendAmount) else { return }
        ensureFaction(faction)
        guard resourceStock[sendKind] >= sendAmount,
              factionResourceStock[faction][receiveKind] >= receiveAmount,
              resourceStock[receiveKind] <= MultiplayerProtocol.maxResourceAmount - receiveAmount,
              factionResourceStock[faction][sendKind] <= MultiplayerProtocol.maxResourceAmount - sendAmount else {
            return
        }
        resourceStock[sendKind] -= sendAmount
        resourceStock[receiveKind] += receiveAmount
        factionResourceStock[GameRules.playerFaction] = resourceStock
        factionResourceStock[faction][sendKind] += sendAmount
        factionResourceStock[faction][receiveKind] -= receiveAmount
    }

    private func evaluateDiplomaticProposal(
        with faction: Int,
        desiredRelation: Int,
        values: [Int]
    ) {
        guard faction > GameRules.playerFaction,
              faction < MultiplayerProtocol.maxSnapshotFactions,
              values.count == 5 else { return }
        let offerKind = values[0]
        let offerAmount = values[1]
        let requestKind = values[2]
        let requestAmount = values[3]
        let flags = values[4]
        let validFlags = GameDiplomacyProposalFlag.offerMapInformation |
            GameDiplomacyProposalFlag.requestMapInformation |
            GameDiplomacyProposalFlag.offerRegularTribute |
            GameDiplomacyProposalFlag.requestRegularTribute
        guard flags > 0 || desiredRelation >= 0,
              flags & ~validFlags == 0,
              desiredRelation == -1 || desiredRelation == GameDiplomaticStatus.allied.rawValue ||
                desiredRelation == GameDiplomaticStatus.neutral.rawValue else { return }
        let offersTribute = flags & GameDiplomacyProposalFlag.offerRegularTribute != 0
        let requestsTribute = flags & GameDiplomacyProposalFlag.requestRegularTribute != 0
        if offersTribute || requestsTribute {
            guard (0..<GameRules.resourceTypeCount).contains(offerKind),
                  (0..<GameRules.resourceTypeCount).contains(requestKind),
                  (!offersTribute || (10...500).contains(offerAmount)),
                  (!requestsTribute || (10...500).contains(requestAmount)) else { return }
        }
        ensureFaction(faction)
        guard !offersTribute || factionResourceStock[GameRules.playerFaction][offerKind] >= offerAmount,
              !requestsTribute || factionResourceStock[faction][requestKind] >= requestAmount else {
            diplomacyMessage = "La proposta è stata respinta: il tributo promesso non è sostenibile."
            return
        }

        var score: Int
        switch relation(between: GameRules.playerFaction, faction) {
        case .allied: score = 80
        case .neutral: score = 20
        case .hostile: score = -60
        }
        if desiredRelation == GameDiplomaticStatus.allied.rawValue &&
            relation(between: GameRules.playerFaction, faction) != .allied { score -= 90 }
        if desiredRelation == GameDiplomaticStatus.neutral.rawValue &&
            relation(between: GameRules.playerFaction, faction) == .hostile { score -= 45 }
        if flags & GameDiplomacyProposalFlag.offerMapInformation != 0 { score += 80 }
        if flags & GameDiplomacyProposalFlag.requestMapInformation != 0 { score -= 80 }
        if offersTribute { score += tributeDiplomaticValue(kind: offerKind, amount: offerAmount) }
        if requestsTribute { score -= tributeDiplomaticValue(kind: requestKind, amount: requestAmount) }

        let name = GameRules.factionProfiles[faction].name
        guard score >= 0 else {
            diplomacyMessage = name + " rifiuta: le concessioni non compensano le richieste."
            return
        }
        if let status = GameDiplomaticStatus(rawValue: desiredRelation) {
            setPlayerRelation(with: faction, rawStatus: status.rawValue)
        }
        if flags & GameDiplomacyProposalFlag.offerMapInformation != 0 {
            shareMapInformation(from: GameRules.playerFaction, with: faction)
        }
        if flags & GameDiplomacyProposalFlag.requestMapInformation != 0 {
            shareMapInformation(from: faction, with: GameRules.playerFaction)
        }
        if offersTribute {
            setTribute(from: GameRules.playerFaction, to: faction, kind: offerKind, amount: offerAmount)
        }
        if requestsTribute {
            setTribute(from: faction, to: GameRules.playerFaction, kind: requestKind, amount: requestAmount)
        }
        diplomacyMessage = name + " accetta. Il nuovo accordo è in vigore."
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
            nextPaymentFrame: min(MultiplayerProtocol.maxFrame, frame + 3_600)
        ))
    }

    private func updateRegularTributes() {
        guard !tributeAgreements.isEmpty else { return }
        for index in tributeAgreements.indices.reversed() {
            let agreement = tributeAgreements[index]
            guard frame >= agreement.nextPaymentFrame else { continue }
            if relation(between: agreement.payer, agreement.recipient) == .hostile ||
                relation(between: agreement.recipient, agreement.payer) == .hostile ||
                factionResourceStock[agreement.payer][agreement.resourceKind] < agreement.amount {
                tributeAgreements.remove(at: index)
                if agreement.payer == GameRules.playerFaction || agreement.recipient == GameRules.playerFaction {
                    diplomacyMessage = "Un tributo regolare è cessato per guerra o insolvenza."
                }
                continue
            }
            factionResourceStock[agreement.payer][agreement.resourceKind] -= agreement.amount
            factionResourceStock[agreement.recipient][agreement.resourceKind] = min(
                MultiplayerProtocol.maxResourceAmount,
                factionResourceStock[agreement.recipient][agreement.resourceKind] + agreement.amount
            )
            tributeAgreements[index].nextPaymentFrame = min(
                MultiplayerProtocol.maxFrame,
                agreement.nextPaymentFrame + 3_600
            )
            resourceStock = factionResourceStock[GameRules.playerFaction]
        }
    }

    private func shareMapInformation(from source: Int, with recipient: Int) {
        guard visibilityByFaction.indices.contains(source),
              visibilityByFaction.indices.contains(recipient) else { return }
        refreshVisibility(for: source)
        for cell in visibilityByFaction[source].indices
            where visibilityByFaction[source][cell] != MultiplayerProtocol.visibilityUnseen {
            visibilityByFaction[recipient][cell] = max(
                visibilityByFaction[recipient][cell], MultiplayerProtocol.visibilityExplored
            )
        }
        factionMapKnowledge[recipient] |= 1 << source
        cacheObservedResourceAmounts(
            for: recipient,
            visibility: visibilityByFaction[recipient],
            includeExplored: true
        )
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
            if finishFlowArrival(index, at: current) { continue }
            guard let flow = pathFlow(for: index, at: current) else { continue }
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
                _ = finishFlowArrival(index, at: cell(for: units[index].position))
            } else {
                let distanceToMove = min(5 * dt, distance)
                units[index].position.x += delta.x / distance * distanceToMove
                units[index].position.z += delta.z / distance * distanceToMove
                units[index].facing = atan2(delta.x, delta.z)
            }
        }
    }

    private func finishFlowArrival(_ index: Int, at cell: Int) -> Bool {
        let oldGoal = units[index].goal
        guard oldGoal >= 0 else { return false }
        if cell != oldGoal {
            guard canSwapFormationGoal(index),
                  let flow = flows[units[index].order], flow.indices.contains(cell), flow[cell] == 0,
                  let owner = units.indices.first(where: {
                      $0 != index && isMobile($0) && units[$0].order == units[index].order
                          && units[$0].goal == cell && canSwapFormationGoal($0)
                  }) else { return false }
            units[owner].goal = oldGoal
        }
        finishOrder(index, at: cell)
        return true
    }

    private func pathFlow(for index: Int, at current: Int) -> [Int]? {
        guard let shared = flows[units[index].order] else { return nil }
        guard current != units[index].goal,
              shared.indices.contains(current), shared[current] == 0,
              !canSwapFormationGoal(index) else { return shared }
        return GamePathing.makeFlow(
            goals: [units[index].goal], blocked: blockedCells,
            gridSize: GameRules.gridSize
        )
    }

    private func canSwapFormationGoal(_ index: Int) -> Bool {
        let unit = units[index]
        return unit.order > 0 && unit.patrolStart < 0 && unit.patrolEnd < 0
            && unit.resourceTarget < 0 && unit.garrisonTarget < 0
            && unit.constructionTarget < 0
    }

    private func finishOrder(_ index: Int, at cell: Int) {
        if finishConstructionTrip(index, at: cell) { return }
        if finishGarrisonTrip(index) { return }
        if finishGatheringTrip(index, at: cell) { return }
        if finishFoodWorkTrip(index) { return }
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

    private func finishFoodWorkTrip(_ index: Int) -> Bool {
        let building = units[index].workBuilding
        guard building >= 0 else { return false }
        guard buildingIsComplete(building),
              buildings[building].faction == GameRules.playerFaction,
              buildings[building].kind == GameRules.fieldKind
                || buildings[building].kind == GameRules.livestockKind else {
            clearOrder(index)
            return true
        }
        let workAnimation = buildings[building].kind == GameRules.fieldKind
            ? GameUnitWorkAnimation.farm.rawValue
            : GameUnitWorkAnimation.livestock.rawValue
        clearOrder(index)
        units[index].workBuilding = building
        units[index].workAnimation = workAnimation
        return true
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
        let site = cell(for: point)
        guard buildSiteIsValid(kind: kind, center: site, yaw: 0, occupied: occupied) else { return }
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
        let activeSites = sites.filter(constructionSiteIsActive).sorted()
        guard !workers.isEmpty, !activeSites.isEmpty else { return }
        let workerSet = Set(workers)
        var reserved = occupiedCells(excluding: workerSet)
        let activeSiteSet = Set(activeSites)
        var siteLoads: [Int: Int] = [:]
        for index in units.indices where !workerSet.contains(index) {
            let target = units[index].constructionTarget
            if activeSiteSet.contains(target) { siteLoads[target, default: 0] += 1 }
        }
        let order = takeOrder()
        for worker in workers.sorted() {
            let candidates = activeSites.compactMap {
                site -> (site: Int, goal: Int, load: Int, distance: Float)? in
                guard let goal = constructionApproachCell(worker: worker, building: site, reserved: reserved) else {
                    return nil
                }
                return (
                    site, goal, siteLoads[site, default: 0],
                    squaredDistance(units[worker].position, center(of: goal))
                )
            }
            guard let assignment = candidates.min(by: {
                if $0.load != $1.load { return $0.load < $1.load }
                if $0.distance != $1.distance { return $0.distance < $1.distance }
                return $0.site < $1.site
            }) else {
                clearOrder(worker)
                continue
            }
            startConstructionTrip(
                worker, building: assignment.site, goal: assignment.goal, order: order
            )
            reserved.insert(assignment.goal)
            siteLoads[assignment.site, default: 0] += 1
        }
        flowsDirty = true
    }

    private func startConstructionTrip(_ worker: Int, building: Int, goal: Int, order: Int) {
        clearOrder(worker)
        units[worker].goal = goal
        units[worker].order = order
        units[worker].constructionTarget = building
        let start = cell(for: units[worker].position)
        let allowed = constructionEscapeCells(for: building, containing: start)
        guard allowed.contains(start) else { return }
        units[worker].path = constructionEscapePath(
            from: start, to: goal, allowed: allowed
        ).map(center(of:))
    }

    private func constructionEscapeCells(for building: Int, containing start: Int) -> Set<Int> {
        guard buildings.indices.contains(building) else { return [] }
        let group = buildings[building].constructionGroup
        let sites = group >= 0 ? buildings.indices.filter {
            constructionSiteIsActive($0) && buildings[$0].constructionGroup == group
        } : [building]
        var footprint: Set<Int> = []
        for site in sites {
            let cells = GameWorldBuilder.buildingFootprintCells(
                kind: buildings[site].kind,
                center: cell(for: buildings[site].position),
                yaw: buildings[site].rotationY
            )
            if site == building || cells.contains(start) { footprint.formUnion(cells) }
        }
        return footprint
    }

    private func constructionEscapePath(from start: Int, to goal: Int, allowed: Set<Int>) -> [Int] {
        let blocked = blockedCells.subtracting(allowed)
        var queue = [start]
        var seen: Set<Int> = [start]
        var parent: [Int: Int] = [:]
        var head = 0
        while head < queue.count, !seen.contains(goal) {
            let current = queue[head]
            head += 1
            for next in GamePathing.openNeighbors(
                of: current, blocked: blocked, gridSize: GameRules.gridSize
            ) where seen.insert(next).inserted {
                parent[next] = current
                queue.append(next)
            }
        }
        guard seen.contains(goal) else { return [] }
        var path: [Int] = []
        var current = goal
        while current != start, let previous = parent[current] {
            path.append(current)
            current = previous
        }
        return path.reversed()
    }

    private func constructionSiteIsActive(_ building: Int) -> Bool {
        buildings.indices.contains(building) && buildings[building].health > 0
            && buildings[building].constructionProgress < 1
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
            let reserved = occupiedCells(excluding: [index])
            if let goal = constructionApproachCell(worker: index, building: building, reserved: reserved) {
                startConstructionTrip(index, building: building, goal: goal, order: takeOrder())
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
            releaseConstructionWorkers(from: building)
        }
        if !completed.isEmpty { flowsDirty = true }
    }

    private func releaseConstructionWorkers(from building: Int) {
        let workers = units.indices.filter {
            isMobile($0) && units[$0].constructionTarget == building
        }
        guard !workers.isEmpty else { return }
        let group = buildings.indices.contains(building) ? buildings[building].constructionGroup : -1
        let nextSites = group >= 0 ? buildings.indices.filter {
            buildings[$0].constructionGroup == group && constructionSiteIsActive($0)
        } : []
        if nextSites.isEmpty {
            for worker in workers { clearOrder(worker) }
            return
        }
        assignConstructionWorkers(workers, sites: nextSites)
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
            let target = returning
                ? resourceDropOffPosition(near: units[worker].position)
                : resourceNodes[resource].position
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
            guard let dropOff = resourceDropOffPosition(near: units[index].position) else {
                clearOrder(index)
                continue
            }
            var reserved = occupiedCells(excluding: [index])
            sendWorker(
                index, near: dropOff, resource: resource,
                returning: true, reserved: &reserved
            )
            flowsDirty = true
        }
    }

    private func finishGatheringTrip(_ index: Int, at cell: Int) -> Bool {
        let resource = units[index].resourceTarget
        guard resource >= 0 else { return false }
        guard resourceNodes.indices.contains(resource) else { clearOrder(index); return true }
        if units[index].returningResource {
            let kind = units[index].carryingKind >= 0 ? units[index].carryingKind : resourceNodes[resource].kind
            if resourceStock.indices.contains(kind) {
                let deliveredToDepot = buildings.indices.contains {
                    buildings[$0].faction == GameRules.playerFaction &&
                        buildings[$0].kind == GameRules.depotKind && buildingIsComplete($0) &&
                        unitCell(cell, touchesBuilding: $0)
                }
                let depotBonus: Float = technologyIsResearched(GameRules.technologyPortWarehouses) ? 0.40 : 0.25
                let delivered = deliveredToDepot
                    ? units[index].carrying + max(1, Int(Float(units[index].carrying) * depotBonus))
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

    private func assignWorkers(_ requested: [Int], toFoodBuilding building: Int) {
        guard buildingIsComplete(building),
              buildings[building].faction == GameRules.playerFaction,
              buildings[building].kind == GameRules.fieldKind
                || buildings[building].kind == GameRules.livestockKind else {
            return
        }
        let workers = friendlyWorkers(from: requested).sorted {
            let left = squaredDistance(units[$0].position, buildings[building].position)
            let right = squaredDistance(units[$1].position, buildings[building].position)
            return left == right ? $0 < $1 : left < right
        }
        guard !workers.isEmpty else { return }
        var reserved = occupiedCells(excluding: Set(workers))
        let goals = GamePathing.formationGoals(
            count: workers.count,
            around: buildings[building].position,
            blocked: blockedCells,
            reserved: &reserved,
            gridSize: GameRules.gridSize,
            terrainHalf: GameRules.terrainHalf
        )
        let order = takeOrder()
        for (worker, goal) in zip(workers, goals) {
            clearOrder(worker)
            units[worker].goal = goal
            units[worker].order = order
            units[worker].workBuilding = building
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
        ensureContinuousProductionSlots()
        for building in buildings.indices where buildings[building].productionQueue.isEmpty {
            queueContinuousUnitIfPossible(in: building)
        }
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
                queueContinuousUnitIfPossible(in: building)
            } else {
                buildings[building].productionTimer = 0.5
            }
        }
    }

    private func toggleContinuousProduction(in building: Int) {
        guard buildings.indices.contains(building),
              buildings[building].faction == GameRules.playerFaction else { return }
        ensureContinuousProductionSlots()
        if continuousProductionKinds[building] >= 0 {
            continuousProductionKinds[building] = -1
            return
        }
        guard let kind = buildings[building].productionQueue.first,
              GameRules.buildingProduces[buildings[building].kind].contains(kind) else { return }
        continuousProductionKinds[building] = kind
    }

    private func ensureContinuousProductionSlots() {
        if continuousProductionKinds.count < buildings.count {
            continuousProductionKinds += Array(
                repeating: -1,
                count: buildings.count - continuousProductionKinds.count
            )
        } else if continuousProductionKinds.count > buildings.count {
            continuousProductionKinds.removeLast(continuousProductionKinds.count - buildings.count)
        }
    }

    private func queueContinuousUnitIfPossible(in building: Int) {
        guard continuousProductionKinds.indices.contains(building) else { return }
        let kind = continuousProductionKinds[building]
        guard (0..<GameRules.unitTypeCount).contains(kind),
              buildingIsComplete(building),
              buildings[building].faction == GameRules.playerFaction,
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

    private func researchTechnology(_ technology: Int, in building: Int) {
        guard GameRules.technologies.indices.contains(technology), buildingIsComplete(building),
              buildings[building].faction == GameRules.playerFaction,
              buildings[building].kind == GameRules.schoolKind,
              activeTechnology < 0, !researchedTechnologies.contains(technology) else { return }
        let definition = GameRules.technologies[technology]
        guard definition.prerequisites.allSatisfy(researchedTechnologies.contains) else { return }
        guard canPay(definition.cost) else { return }
        pay(definition.cost)
        activeTechnology = technology
        technologyResearchRemaining = definition.researchSeconds
    }

    private func updateTechnologyResearch(dt: Float) {
        guard activeTechnology >= 0 else { return }
        let speed: Float = technologyIsResearched(GameRules.technologyAntikythera) ? 1.25 : 1
        technologyResearchRemaining = max(0, technologyResearchRemaining - dt * speed)
        guard technologyResearchRemaining == 0 else { return }
        researchedTechnologies.insert(activeTechnology)
        activeTechnology = -1
    }

    private func technologyIsResearched(_ technology: Int) -> Bool {
        researchedTechnologies.contains(technology)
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
            let watermillMultiplier: Float = technologyIsResearched(GameRules.technologyWatermill) ? 1.2 : 1
            if buildings[index].kind == GameRules.fieldKind {
                income[GameRules.food] += Int(ceil(Float(workers * 2 * level) * watermillMultiplier))
            }
            if buildings[index].kind == GameRules.livestockKind {
                income[GameRules.food] += Int(ceil(Float(workers * 3 * level) * watermillMultiplier))
            }
            if buildings[index].kind == GameRules.mineKind { income[GameRules.gold] += 2 * level }
            if buildings[index].kind == GameRules.portKind {
                let portIncome = technologyIsResearched(GameRules.technologyPortWarehouses)
                    ? Int(ceil(Float(level) * 1.5)) : level
                income[GameRules.food] += portIncome
                income[GameRules.gold] += portIncome
            }
        }
        if technologyIsResearched(GameRules.technologyAntikythera) {
            income = income.map { $0 > 0 ? Int(ceil(Float($0) * 1.1)) : 0 }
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

    private func canFactionPay(_ cost: [Int], faction: Int) -> Bool {
        ensureFaction(faction)
        return cost.indices.allSatisfy {
            $0 < factionResourceStock[faction].count
                && factionResourceStock[faction][$0] >= cost[$0]
        }
    }

    private func pay(_ cost: [Int]) {
        ensureFaction(GameRules.playerFaction)
        for kind in cost.indices where kind < resourceStock.count {
            resourceStock[kind] -= cost[kind]
            factionResourceStock[GameRules.playerFaction][kind] = resourceStock[kind]
        }
    }

    private func payFaction(_ cost: [Int], faction: Int) {
        ensureFaction(faction)
        for kind in cost.indices where kind < factionResourceStock[faction].count {
            factionResourceStock[faction][kind] -= cost[kind]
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
        while factionRelations.count <= faction {
            let next = factionRelations.count
            factionRelations.append((0...next).map { $0 == next ? .allied : .neutral })
            for row in 0..<next { factionRelations[row].append(.neutral) }
        }
        while factionResourceStock[faction].count < GameRules.resourceTypeCount {
            factionResourceStock[faction].append(0)
        }
    }

    private func resourceDropOffPosition(near position: SIMD3<Float>) -> SIMD3<Float>? {
        buildings.indices.filter {
            buildings[$0].faction == GameRules.playerFaction && buildingIsComplete($0) &&
                (buildings[$0].kind == 0 || buildings[$0].kind == GameRules.depotKind)
        }.min {
            squaredDistance(buildings[$0].position, position) <
                squaredDistance(buildings[$1].position, position)
        }.map { buildings[$0].position }
    }

    private func workerCapacity(for index: Int) -> Int {
        let kind = min(GameRules.unitTypeCount - 1, max(0, units[index].kind))
        let logistics = technologyIsResearched(GameRules.technologyAmphoraStamps) ? 6 : 0
        return GameRules.workerCapacity + (unitUpgradeLevels[kind] - 1) * 4 + logistics
    }

    private func harvestSeconds(for index: Int) -> Float {
        let kind = min(GameRules.unitTypeCount - 1, max(0, units[index].kind))
        let seconds = max(0.35, GameRules.harvestSeconds - Float(unitUpgradeLevels[kind] - 1) * 0.12)
        return technologyIsResearched(GameRules.technologyCrateuasHerbal) ? seconds * 0.85 : seconds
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
        var speed = 1 + Float(max(0, buildings[building].level - 1)) * 0.15
        if buildings[building].faction == GameRules.playerFaction,
           technologyIsResearched(GameRules.technologyPrecisionGears) { speed *= 1.15 }
        return GameRules.unitBuildTime[kind] / speed
    }

    private func usedPopulation(faction: Int) -> Int {
        units.reduce(0) { $0 + ($1.faction == faction && $1.health > 0 ? 1 : 0) }
            + buildings.reduce(0) { $0 + ($1.faction == faction ? $1.productionQueue.count : 0) }
    }

    private func factionsAreHostile(_ lhs: Int, _ rhs: Int) -> Bool {
        guard lhs >= 0, rhs >= 0 else { return true }
        ensureFaction(max(lhs, rhs))
        return factionRelations[lhs][rhs].canAttack || factionRelations[rhs][lhs].canAttack
    }

    private func friendlyDamage(kind: Int) -> Float {
        let kind = min(GameRules.unitTypeCount - 1, max(0, kind))
        var damage = GameRules.friendlyDamage * (1 + Float(unitUpgradeLevels[kind] - 1) * 0.25)
        if kind == 2, technologyIsResearched(GameRules.technologyChordTables) { damage *= 1.15 }
        if kind == 2, technologyIsResearched(GameRules.technologyCalibratedArtillery) { damage *= 1.25 }
        return damage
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
                var damage = units[index].faction == GameRules.playerFaction
                    ? friendlyDamage(kind: units[index].kind) : GameRules.enemyDamage
                if units[target].faction == GameRules.playerFaction {
                    if technologyIsResearched(GameRules.technologyCourtPharmacology) { damage *= 0.95 }
                    if technologyIsResearched(GameRules.technologyMithridaticAntidotes) { damage *= 0.90 }
                }
                units[target].health -= damage
                if units[target].health <= 0 {
                    killUnit(target)
                } else if units[target].attackTarget < 0 && !units[target].holdPosition
                    && (units[target].faction == GameRules.playerFaction
                        || units[target].kind != GameRules.workerKind) {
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
        for unit in units.indices where units[unit].constructionTarget == index
            || units[unit].workBuilding == index {
            clearOrder(unit)
        }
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
            let technologyMultiplier: Float = buildings[index].faction == GameRules.playerFaction &&
                technologyIsResearched(GameRules.technologyCalibratedArtillery) ? 1.25 : 1
            units[target].health -= Float(attack) * GameRules.buildingDamagePerPoint * technologyMultiplier
            if units[target].health <= 0 { killUnit(target) }
        }
    }

    private func acquireTargets() {
        for index in units.indices where isMobile(index)
            && (index + frame).isMultiple(of: GameRules.targetAcquireSlices)
            && !units[index].holdPosition && units[index].constructionTarget < 0
            && units[index].workBuilding < 0 && units[index].goal < 0
            && units[index].attackTarget < 0
            && (units[index].faction == GameRules.playerFaction
                || units[index].kind != GameRules.workerKind) {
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

        var issuedAttack = false
        for faction in activeEnemyFactions() {
            ensureFaction(faction)
            keepEnemyWorkersOutOfAttack(faction: faction)
            addEnemyIncome(faction: faction)
            resumeAbandonedEnemyConstruction(faction: faction)
            ensureEnemyProductionBuilding(faction: faction)
            queueEnemyMilitary(faction: faction)
            guard enemyAttackTimer <= 0 else { continue }
            let military = units.indices.filter {
                isMobile($0) && units[$0].faction == faction
                    && units[$0].kind != GameRules.workerKind
            }
            guard !military.isEmpty,
                  let target = enemyStrategicTarget(for: military, faction: faction) else { continue }
            let nearby = target.distanceSquared
                <= aiDifficulty.attackDistanceThreshold * aiDifficulty.attackDistanceThreshold
            guard nearby || military.count >= aiDifficulty.minMilitaryForAttack else { continue }
            setFactionOrder(military, target: target.position, attackTarget: target.unit)
            issuedAttack = true
        }
        if issuedAttack {
            enemyAttackTimer = max(aiDifficulty.thinkInterval, aiDifficulty.attackDelay * 0.25)
        }
    }

    private func activeEnemyFactions() -> [Int] {
        var factions = Set(units.filter {
            $0.health > 0 && $0.faction != GameRules.playerFaction
        }.map(\.faction))
        factions.formUnion(buildings.filter {
            $0.health > 0 && $0.faction != GameRules.playerFaction
        }.map(\.faction))
        return factions.sorted()
    }

    private func keepEnemyWorkersOutOfAttack(faction: Int) {
        for index in units.indices where isMobile(index) && units[index].faction == faction
            && units[index].kind == GameRules.workerKind
            && units[index].constructionTarget < 0
            && (units[index].attackMove || units[index].attackTarget >= 0) {
            clearOrder(index)
            flowsDirty = true
        }
    }

    private func addEnemyIncome(faction: Int) {
        let workers = units.reduce(0) {
            $0 + ($1.faction == faction && $1.health > 0 && $1.kind == GameRules.workerKind ? 1 : 0)
        }
        let multiplier = aiDifficulty.incomeMultiplier
        let income = [
            Int(Float(8 + workers * 2) * multiplier),
            Int(Float(10 + workers) * multiplier),
            Int(4 * multiplier),
            Int(2 * multiplier)
        ]
        for kind in income.indices {
            factionResourceStock[faction][kind] = min(
                MultiplayerProtocol.maxResourceAmount,
                factionResourceStock[faction][kind] + income[kind]
            )
        }
    }

    private func resumeAbandonedEnemyConstruction(faction: Int) {
        let assigned = Set(units.indices.compactMap { index -> Int? in
            guard isMobile(index), units[index].faction == faction,
                  constructionSiteIsActive(units[index].constructionTarget) else { return nil }
            return units[index].constructionTarget
        })
        let sites = buildings.indices.filter {
            buildings[$0].faction == faction && constructionSiteIsActive($0)
                && !assigned.contains($0)
        }.sorted()
        guard !sites.isEmpty else { return }

        let workers = units.indices.filter {
            isMobile($0) && units[$0].faction == faction
                && units[$0].kind == GameRules.workerKind
                && units[$0].constructionTarget < 0 && units[$0].workBuilding < 0
        }.sorted()
        let buildersPerSite = max(1, Int((2 / aiDifficulty.buildTimerMultiplier).rounded()))
        assignConstructionWorkers(
            Array(workers.prefix(buildersPerSite * sites.count)),
            sites: sites
        )
    }

    private func ensureEnemyProductionBuilding(faction: Int) {
        guard let militaryKind = (1..<GameRules.unitTypeCount).first,
              let buildingKind = GameRules.buildingProduces.firstIndex(where: {
                  $0.contains(militaryKind)
              }),
              !buildings.contains(where: {
                  $0.health > 0 && $0.faction == faction && $0.kind == buildingKind
              }),
              buildings.count < GameRules.maxBuildingCount,
              canFactionPay(GameRules.buildingCost[buildingKind], faction: faction) else { return }
        let workers = units.indices.filter {
            isMobile($0) && units[$0].faction == faction
                && units[$0].kind == GameRules.workerKind
                && units[$0].constructionTarget < 0
        }.sorted()
        guard !workers.isEmpty, let base = enemyBasePosition(faction: faction) else { return }
        let requestedBuilders = max(1, Int((2 / aiDifficulty.buildTimerMultiplier).rounded()))
        let builders = Array(workers.prefix(requestedBuilders))
        let occupied = occupiedCells(excluding: Set(builders))
        guard let site = nearestBuildCell(
            to: cell(for: base), kind: buildingKind, yaw: 0, occupied: occupied
        ) else { return }

        payFaction(GameRules.buildingCost[buildingKind], faction: faction)
        let group = nextConstructionGroup
        nextConstructionGroup += 1
        buildings.append(GameBuilding(
            position: center(of: site), kind: buildingKind, health: 0.10,
            enemy: factionsAreHostile(faction, GameRules.playerFaction), faction: faction,
            constructionProgress: 0, constructionGroup: group
        ))
        let building = buildings.count - 1
        refreshBlockedCells()
        assignConstructionWorkers(builders, sites: [building])
        flowsDirty = true
    }

    private func enemyBasePosition(faction: Int) -> SIMD3<Float>? {
        if let base = buildings.first(where: {
            $0.health > 0 && $0.faction == faction && $0.kind == 0
        }) {
            return base.position
        }
        let members = units.filter { $0.health > 0 && $0.faction == faction }
        guard !members.isEmpty else {
            return buildings.first(where: { $0.health > 0 && $0.faction == faction })?.position
        }
        let sum = members.reduce(SIMD3<Float>.zero) { $0 + $1.position }
        return sum / Float(members.count)
    }

    private func queueEnemyMilitary(faction: Int) {
        let producers = buildings.indices.filter {
            buildingIsComplete($0) && buildings[$0].faction == faction
                && GameRules.buildingProduces[buildings[$0].kind].contains(where: {
                    $0 != GameRules.workerKind
                })
        }.sorted()
        for building in producers {
            guard buildings[building].productionQueue.count < GameRules.productionQueueLimit,
                  units.count < GameRules.maxUnitCount,
                  usedPopulation(faction: faction) < factionPopulationCaps[faction] else { continue }
            let kinds = GameRules.buildingProduces[buildings[building].kind]
                .filter { $0 != GameRules.workerKind }
                .sorted {
                    let left = enemyMilitaryCount(kind: $0, faction: faction)
                    let right = enemyMilitaryCount(kind: $1, faction: faction)
                    return left == right ? $0 < $1 : left < right
                }
            guard let kind = kinds.first(where: {
                canFactionPay(GameRules.unitCost[$0], faction: faction)
            }) else { continue }
            payFaction(GameRules.unitCost[kind], faction: faction)
            buildings[building].productionQueue.append(kind)
            if buildings[building].productionQueue.count == 1 {
                buildings[building].productionTimer = unitBuildTime(kind, in: building)
            }
        }
    }

    private func enemyMilitaryCount(kind: Int, faction: Int) -> Int {
        let unitsOfKind = units.reduce(0) {
            $0 + ($1.health > 0 && $1.faction == faction && $1.kind == kind ? 1 : 0)
        }
        return buildings.reduce(unitsOfKind) { count, building in
            guard building.faction == faction else { return count }
            return count + building.productionQueue.filter { $0 == kind }.count
        }
    }

    private func enemyStrategicTarget(
        for military: [Int],
        faction: Int
    ) -> (position: SIMD3<Float>, unit: Int, distanceSquared: Float)? {
        func distance(to position: SIMD3<Float>) -> Float {
            military.map { squaredDistance(units[$0].position, position) }.min()
                ?? Float.greatestFiniteMagnitude
        }
        let hostileUnits = units.indices.filter {
            isMobile($0) && factionsAreHostile(faction, units[$0].faction)
        }
        if let target = hostileUnits.min(by: {
            let left = distance(to: units[$0].position)
            let right = distance(to: units[$1].position)
            return left == right ? $0 < $1 : left < right
        }) {
            return (units[target].position, target, distance(to: units[target].position))
        }
        let hostileBuildings = buildings.indices.filter {
            buildings[$0].health > 0 && factionsAreHostile(faction, buildings[$0].faction)
        }
        guard let target = hostileBuildings.min(by: {
            let left = distance(to: buildings[$0].position)
            let right = distance(to: buildings[$1].position)
            return left == right ? $0 < $1 : left < right
        }) else { return nil }
        return (buildings[target].position, -1, distance(to: buildings[target].position))
    }

    private func setFactionOrder(_ indices: [Int], target: SIMD3<Float>, attackTarget: Int) {
        let selected = indices.filter {
            isMobile($0) && units[$0].kind != GameRules.workerKind
        }.sorted()
        guard !selected.isEmpty else { return }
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

    private func refreshVisibility(for faction: Int) {
        guard visibilityByFaction.indices.contains(faction), factionRelations.indices.contains(faction) else {
            return
        }
        var grid = visibilityByFaction[faction]
        for index in grid.indices where grid[index] == MultiplayerProtocol.visibilityVisible {
            grid[index] = MultiplayerProtocol.visibilityExplored
        }

        for unit in units where unit.health > 0 && unit.garrisonedIn < 0
            && relation(between: unit.faction, faction) == .allied {
            let radius = faction == GameRules.playerFaction &&
                technologyIsResearched(GameRules.technologyCelestialCoordinates)
                ? Self.unitSightRadius + 3 : Self.unitSightRadius
            reveal(unit.position, radius: radius, in: &grid)
        }
        for building in buildings where building.health > 0
            && relation(between: building.faction, faction) == .allied {
            reveal(building.position, radius: Self.buildingSightRadius, in: &grid)
        }
        visibilityByFaction[faction] = grid
        cacheObservedResourceAmounts(for: faction, visibility: grid)
    }

    private func cacheObservedResourceAmounts(
        for faction: Int,
        visibility: [UInt8],
        includeExplored: Bool = false
    ) {
        guard knownResourceAmountsByFaction.indices.contains(faction) else { return }
        if knownResourceAmountsByFaction[faction].count != resourceNodes.count {
            var resized = Array(repeating: -1, count: resourceNodes.count)
            let old = knownResourceAmountsByFaction[faction]
            for index in 0..<min(old.count, resized.count) { resized[index] = old[index] }
            knownResourceAmountsByFaction[faction] = resized
        }
        for index in resourceNodes.indices {
            let resourceCell = cell(for: resourceNodes[index].position)
            guard visibility.indices.contains(resourceCell) else { continue }
            let state = visibility[resourceCell]
            guard state == MultiplayerProtocol.visibilityVisible
                    || (includeExplored && state == MultiplayerProtocol.visibilityExplored) else {
                continue
            }
            knownResourceAmountsByFaction[faction][index] = resourceNodes[index].amount
        }
    }

    private func reveal(_ position: SIMD3<Float>, radius: Int, in grid: inout [UInt8]) {
        let origin = cell(for: position)
        let originX = GamePathing.cellX(origin, gridSize: GameRules.gridSize)
        let originZ = GamePathing.cellZ(origin, gridSize: GameRules.gridSize)
        let squaredRadius = radius * radius
        let minimumX = max(0, originX - radius)
        let maximumX = min(GameRules.gridSize - 1, originX + radius)
        let minimumZ = max(0, originZ - radius)
        let maximumZ = min(GameRules.gridSize - 1, originZ + radius)

        for z in minimumZ...maximumZ {
            let dz = z - originZ
            for x in minimumX...maximumX {
                let dx = x - originX
                guard dx * dx + dz * dz <= squaredRadius else { continue }
                grid[GamePathing.index(x: x, z: z, gridSize: GameRules.gridSize)] =
                    MultiplayerProtocol.visibilityVisible
            }
        }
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

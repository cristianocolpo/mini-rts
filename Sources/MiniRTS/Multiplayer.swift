import AppKit
import MiniRTSCore
import simd

typealias MultiplayerSession = MiniRTSCore.MultiplayerSession
typealias MultiplayerRole = MiniRTSCore.MultiplayerRole
typealias MultiplayerCommand = MiniRTSCore.MultiplayerCommand
typealias MultiplayerUnitState = MiniRTSCore.MultiplayerUnitState
typealias MultiplayerBuildingState = MiniRTSCore.MultiplayerBuildingState
typealias MultiplayerResourceState = MiniRTSCore.MultiplayerResourceState
typealias MultiplayerSnapshot = MiniRTSCore.MultiplayerSnapshot

extension Renderer {
    var isNetworkClient: Bool { multiplayer?.role == .client }
    var usesSharedGameplay: Bool { isNetworkClient || sharedSimulation != nil }

    func submitGameplayCommand(_ command: MultiplayerCommand) {
        if isNetworkClient {
            multiplayer?.sendCommand(command)
        } else {
            sharedSimulation?.apply(command)
        }
    }

    func selectedNetworkUnits() -> [Int] {
        units.indices.filter { isFriendlyAlive($0) && units[$0].selected }
    }

    func networkClick(at point: NSPoint, in size: CGSize, toggle: Bool) {
        let ray = makeRay(from: point, in: size)
        if keys.contains("a"), hasSelectedUnits() {
            pendingCommand = -1
            clearBuildPreview()
            if let enemy = hitUnit(origin: ray.origin, direction: ray.direction, enemy: true) {
                sendUnitCommand("attackUnit", target: enemy)
            } else if let target = rayHitsPlane(origin: ray.origin, direction: ray.direction) {
                sendGroundCommand("attackMove", to: target)
            }
            return
        }
        if hasSelectedUnits(), let enemy = hitUnit(origin: ray.origin, direction: ray.direction, enemy: true) {
            pendingCommand = -1
            clearBuildPreview()
            sendUnitCommand("attackUnit", target: enemy)
            return
        }
        if hasSelectedUnits(), let enemyBuilding = hitBuilding(origin: ray.origin, direction: ray.direction, enemy: true) {
            sendGroundCommand("attackMove", to: buildings[enemyBuilding].position)
            return
        }
        if let index = hitUnit(origin: ray.origin, direction: ray.direction, enemy: false),
           units[index].faction == Renderer.playerFaction {
            pendingCommand = -1
            clearBuildPreview()
            clearBuildingSelection()
            if toggle {
                units[index].selected.toggle()
            } else {
                for i in units.indices where units[i].faction == Renderer.playerFaction { units[i].selected = i == index }
            }
            updatePathBuffer()
            unitSummary?.needsDisplay = true
            return
        }
        if pendingCommand >= 0, hasSelectedUnits(),
           let target = rayHitsPlane(origin: ray.origin, direction: ray.direction) {
            sendPendingGroundCommand(to: target)
            return
        }
        if let resource = hitResource(origin: ray.origin, direction: ray.direction), !selectedWorkers().isEmpty {
            submitGameplayCommand(MultiplayerCommand(
                kind: "gather",
                units: selectedWorkers(),
                target: resource
            ))
            pendingCommand = -1
            clearBuildPreview()
            unitSummary?.needsDisplay = true
            return
        }
        if let index = hitBuilding(origin: ray.origin, direction: ray.direction, enemy: false) {
            if hasSelectedUnits() {
                let foodBuilding = buildings[index].kind == Renderer.fieldKind
                    || buildings[index].kind == Renderer.livestockKind
                let workers = selectedWorkers()
                let command = foodBuilding && !workers.isEmpty
                    ? MultiplayerCommand(kind: "assignFood", units: workers, building: index)
                    : MultiplayerCommand(
                        kind: "garrison",
                        units: selectedNetworkUnits(),
                        building: index
                    )
                submitGameplayCommand(command)
                pendingCommand = -1
                clearBuildPreview()
                unitSummary?.needsDisplay = true
                return
            }
            selectBuilding(index)
            return
        }
        if hasSelectedUnits(),
           let target = rayHitsPlane(origin: ray.origin, direction: ray.direction) {
            sendGroundCommand("move", to: target)
        }
    }

    func sendPendingGroundCommand(to target: SIMD3<Float>) {
        let command = pendingCommand
        let placementIsValid = buildPreviewValid
        pendingCommand = -1
        clearBuildPreview()
        if let kind = buildKind(for: command) {
            if placementIsValid {
                submitGameplayCommand(MultiplayerCommand(
                    kind: "build",
                    units: selectedWorkers(),
                    x: target.x,
                    z: target.z,
                    unitKind: kind
                ))
            }
        } else if command == Renderer.commandAttackMove {
            sendGroundCommand("attackMove", to: target)
        } else if command == Renderer.commandPatrol {
            sendGroundCommand("patrol", to: target)
        } else {
            sendGroundCommand("move", to: target)
        }
        unitSummary?.needsDisplay = true
    }

    func sendGroundCommand(_ kind: String, to target: SIMD3<Float>) {
        submitGameplayCommand(MultiplayerCommand(
            kind: kind,
            units: selectedNetworkUnits(),
            x: target.x,
            z: target.z
        ))
        pendingCommand = -1
        clearBuildPreview()
        unitSummary?.needsDisplay = true
    }

    func sendUnitCommand(_ kind: String, target: Int) {
        submitGameplayCommand(MultiplayerCommand(
            kind: kind,
            units: selectedNetworkUnits(),
            target: target
        ))
        pendingCommand = -1
        clearBuildPreview()
        unitSummary?.needsDisplay = true
    }

    func processMultiplayerCommands() {
        guard multiplayer?.role == .host else { return }
        for command in multiplayer?.drainCommands() ?? [] {
            if let sharedSimulation {
                sharedSimulation.apply(command)
            } else {
                applyMultiplayerCommand(command)
            }
        }
    }

    func applyMultiplayerCommand(_ command: MultiplayerCommand) {
        guard command.isValid,
              abs(command.x) <= Renderer.terrainHalf,
              abs(command.z) <= Renderer.terrainHalf,
              abs(command.endX) <= Renderer.terrainHalf,
              abs(command.endZ) <= Renderer.terrainHalf else { return }
        let point = SIMD3<Float>(command.x, 0, command.z)
        switch command.kind {
        case "move":
            withNetworkUnits(command.units) { setGroupPath(to: point) }
        case "attackMove":
            withNetworkUnits(command.units) { setGroupPath(to: point, attackMove: true) }
        case "patrol":
            withNetworkUnits(command.units) { setGroupPath(to: point, patrol: true) }
        case "attackUnit":
            guard units.indices.contains(command.target),
                  units[command.target].health > 0,
                  isHostileToPlayer(units[command.target].faction) else { return }
            withNetworkUnits(command.units) { setGroupPath(to: units[command.target].position, attackMove: true, attackTarget: command.target) }
        case "gather":
            guard resourceNodes.indices.contains(command.target) else { return }
            withNetworkUnits(command.units) { _ = assignSelectedWorkers(to: command.target) }
        case "assignFood":
            guard buildings.indices.contains(command.building) else { return }
            withNetworkUnits(command.units) {
                _ = assignSelectedWorkers(toFoodBuilding: command.building)
            }
        case "garrison":
            guard buildings.indices.contains(command.building) else { return }
            withNetworkUnits(command.units) { _ = garrisonSelectedUnits(in: command.building) }
        case "stop":
            withNetworkUnits(command.units) { stopSelectedUnits(hold: false) }
        case "hold":
            withNetworkUnits(command.units) { stopSelectedUnits(hold: true) }
        case "build":
            guard Renderer.buildingNames.indices.contains(command.unitKind) else { return }
            withNetworkUnits(command.units) { placeBuilding(kind: command.unitKind, near: point) }
        case "buildLine":
            guard command.unitKind == Renderer.palisadeKind || command.unitKind == Renderer.wallKind else { return }
            let end = SIMD3<Float>(command.endX, 0, command.endZ)
            withNetworkUnits(command.units) { placeWallLine(kind: command.unitKind, from: point, to: end) }
        case "produce":
            guard (0..<Renderer.unitTypeCount).contains(command.unitKind) else { return }
            withNetworkBuilding(command.building) { produceUnit(kind: command.unitKind) }
        case "continuousProduce":
            withNetworkBuilding(command.building) { toggleSelectedBuildingContinuousProduction() }
        case "upgrade":
            withNetworkBuilding(command.building) { upgradeSelectedBuilding() }
        case "unitUpgrade":
            guard (0..<Renderer.unitTypeCount).contains(command.unitKind) else { return }
            withNetworkBuilding(command.building) { upgradeUnit(kind: command.unitKind) }
        case "cancelQueue":
            withNetworkBuilding(command.building) { cancelSelectedBuildingQueue() }
        case "eject":
            withNetworkBuilding(command.building) { ejectSelectedBuildingGarrison() }
        case "relation":
            guard let status = DiplomaticStatus(rawValue: command.command) else { return }
            setPlayerRelation(with: command.target, to: status)
        case "trade":
            guard command.units.count == 4 else { return }
            _ = tradeOffer(
                with: command.target,
                sendKind: command.units[0],
                sendAmount: command.units[1],
                receiveKind: command.units[2],
                receiveAmount: command.units[3]
            )
        case "diplomacy":
            guard command.units.count == 5 else { return }
            let flags = command.units[4]
            _ = proposeDiplomaticAgreement(
                with: command.target,
                desiredRelation: DiplomaticStatus(rawValue: command.command),
                offerMap: flags & GameDiplomacyProposalFlag.offerMapInformation != 0,
                requestMap: flags & GameDiplomacyProposalFlag.requestMapInformation != 0,
                offerTribute: flags & GameDiplomacyProposalFlag.offerRegularTribute != 0,
                requestTribute: flags & GameDiplomacyProposalFlag.requestRegularTribute != 0,
                offerKind: command.units[0],
                offerAmount: command.units[1],
                requestKind: command.units[2],
                requestAmount: command.units[3]
            )
        default:
            break
        }
    }

    func withNetworkUnits(_ ids: [Int], _ body: () -> Void) {
        withSavedSelection {
            let selected = Set(ids)
            for i in units.indices {
                units[i].selected = selected.contains(i) && isFriendlyAlive(i)
            }
            clearBuildingSelection()
            body()
        }
    }

    func withNetworkBuilding(_ index: Int, _ body: () -> Void) {
        guard buildings.indices.contains(index),
              buildings[index].faction == Renderer.playerFaction,
              buildings[index].health > 0 else { return }
        withSavedSelection {
            for i in units.indices { units[i].selected = false }
            for i in buildings.indices { buildings[i].selected = i == index }
            body()
        }
    }

    func withSavedSelection(_ body: () -> Void) {
        let selectedUnits = units.map(\.selected)
        let selectedBuildings = buildings.map(\.selected)
        let oldPending = pendingCommand
        body()
        for i in units.indices {
            units[i].selected = i < selectedUnits.count ? selectedUnits[i] : false
        }
        for i in buildings.indices {
            buildings[i].selected = i < selectedBuildings.count ? selectedBuildings[i] : false
        }
        pendingCommand = oldPending
        updatePathBuffer()
        unitSummary?.needsDisplay = true
        resourceBar?.needsDisplay = true
        minimap?.needsDisplay = true
    }

    func broadcastMultiplayerSnapshot(dt: Float) {
        guard multiplayer?.role == .host, multiplayer?.hasConnectedPeers == true else { return }
        multiplayerSnapshotTimer += dt
        guard multiplayerSnapshotTimer >= 0.10 else { return }
        multiplayerSnapshotTimer = 0
        multiplayer?.sendSnapshot(makeMultiplayerSnapshot())
    }

    func makeMultiplayerSnapshot() -> MultiplayerSnapshot {
        if let sharedSimulation {
            return sharedSimulation.makeSnapshot(forViewer: Renderer.playerFaction)
        }
        let snapshot = MultiplayerSnapshot(
            frame: frameIndex,
            units: units.map { unit in
                MultiplayerUnitState(
                    x: unit.position.x,
                    y: unit.position.y,
                    z: unit.position.z,
                    kind: unit.kind,
                    health: unit.health,
                    enemy: unit.enemy,
                    faction: unit.faction,
                    goal: unit.goal,
                    order: unit.order,
                    attackMove: unit.attackMove,
                    attackTarget: unit.attackTarget,
                    holdPosition: unit.holdPosition,
                    patrolStart: unit.patrolStart,
                    patrolEnd: unit.patrolEnd,
                    resourceTarget: unit.resourceTarget,
                    carrying: unit.carrying,
                    carryingKind: unit.carryingKind,
                    returningResource: unit.returningResource,
                    garrisonedIn: unit.garrisonedIn,
                    garrisonTarget: unit.garrisonTarget,
                    constructionTarget: unit.constructionTarget,
                    workBuilding: unit.workBuilding,
                    facing: unit.facing,
                    workAnimation: unit.workAnimation
                )
            },
            buildings: buildings.map { building in
                MultiplayerBuildingState(
                    x: building.position.x,
                    y: building.position.y,
                    z: building.position.z,
                    kind: building.kind,
                    level: building.level,
                    health: building.health,
                    enemy: building.enemy,
                    faction: building.faction,
                    garrison: building.garrison,
                    productionQueue: building.productionQueue,
                    productionTimer: building.productionTimer,
                    constructionProgress: building.constructionProgress,
                    rotationY: building.rotationY,
                    constructionGroup: building.constructionGroup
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
            resources: resourceNodes.map { resource in
                MultiplayerResourceState(
                    x: resource.position.x,
                    y: resource.position.y,
                    z: resource.position.z,
                    amount: resource.amount,
                    kind: resource.kind,
                    style: resource.style
                )
            },
            researchedTechnologies: researchedTechnologies.sorted(),
            activeTechnology: activeTechnology,
            technologyResearchRemaining: technologyResearchRemaining
        )
        guard multiplayer?.role == .host else { return snapshot }
        multiplayerVisibility = MultiplayerSnapshotPrivacy.updatedVisibility(
            multiplayerVisibility,
            from: snapshot,
            forViewer: Renderer.playerFaction
        )
        return MultiplayerSnapshotPrivacy.redactedSnapshot(
            snapshot,
            visibility: multiplayerVisibility,
            knownResourceAmounts: &multiplayerKnownResourceAmounts,
            forViewer: Renderer.playerFaction
        )
    }

    func applyPendingMultiplayerSnapshots() -> Bool {
        guard let snapshot = multiplayer?.drainSnapshots().last else { return false }
        applyMultiplayerSnapshot(snapshot)
        return true
    }

    func applyMultiplayerSnapshot(_ snapshot: MultiplayerSnapshot) {
        guard snapshot.units.count <= Renderer.maxUnitCount,
              snapshot.buildings.count <= Renderer.maxBuildingCount,
              snapshot.resources.count <= Renderer.maxResourceCount else {
            return
        }
        let selectedUnits = Set(units.indices.filter { units[$0].selected })
        let selectedBuilding = selectedBuildingIndex()
        let previousBuildingCells = buildingCells
        units = snapshot.units.enumerated().map { index, state in
            var unit = Unit(position: SIMD3<Float>(state.x, state.y, state.z), kind: state.kind)
            unit.selected = selectedUnits.contains(index) && state.faction == Renderer.playerFaction && state.health > 0 && state.garrisonedIn < 0
            unit.health = state.health
            unit.enemy = state.enemy
            unit.faction = state.faction
            unit.goal = state.goal
            unit.order = state.order
            unit.attackMove = state.attackMove
            unit.attackTarget = state.attackTarget
            unit.holdPosition = state.holdPosition
            unit.patrolStart = state.patrolStart
            unit.patrolEnd = state.patrolEnd
            unit.resourceTarget = state.resourceTarget
            unit.carrying = state.carrying
            unit.carryingKind = state.carryingKind
            unit.returningResource = state.returningResource
            unit.garrisonedIn = state.garrisonedIn
            unit.garrisonTarget = state.garrisonTarget
            unit.constructionTarget = state.constructionTarget
            unit.workBuilding = state.workBuilding ?? -1
            unit.facing = state.facing ?? 0
            unit.workAnimation = state.workAnimation ?? UnitWorkAnimation.none.rawValue
            return unit
        }
        buildings = snapshot.buildings.enumerated().map { index, state in
            var building = Building(position: SIMD3<Float>(state.x, state.y, state.z), kind: state.kind)
            building.level = state.level
            building.selected = (selectedBuilding.map { $0 == index } ?? false) &&
                state.faction == Renderer.playerFaction && state.health > 0
            building.health = state.health
            building.enemy = state.enemy
            building.faction = state.faction
            building.garrison = state.garrison
            building.productionQueue = state.productionQueue
            building.productionTimer = state.productionTimer
            building.constructionProgress = state.constructionProgress
            building.rotationY = state.rotationY
            building.constructionGroup = state.constructionGroup
            return building
        }
        continuousProductionKinds = Array((snapshot.continuousProductionKinds + Array(
            repeating: -1,
            count: max(0, buildings.count - snapshot.continuousProductionKinds.count)
        )).prefix(buildings.count))
        if snapshot.resources.isEmpty {
            for i in resourceNodes.indices where i < snapshot.resourceAmounts.count {
                resourceNodes[i].amount = snapshot.resourceAmounts[i]
            }
        } else {
            resourceNodes = snapshot.resources.map { state in
                ResourceNode(
                    position: SIMD3<Float>(state.x, state.y, state.z),
                    amount: state.amount,
                    kind: state.kind,
                    style: state.style
                )
            }
        }
        for i in resourceStock.indices where i < snapshot.resourceStock.count {
            resourceStock[i] = snapshot.resourceStock[i]
        }
        factionResourceStock = snapshot.factionResourceStock
        factionPopulationCaps = snapshot.factionPopulationCaps
        factionTeams = snapshot.factionTeams
        if !snapshot.factionRelations.isEmpty {
            let count = max(4, snapshot.factionRelations.count)
            var relations = Array(
                repeating: Array(repeating: DiplomaticStatus.neutral, count: count),
                count: count
            )
            for faction in 0..<count { relations[faction][faction] = .allied }
            for faction in snapshot.factionRelations.indices where faction < count {
                for partner in snapshot.factionRelations[faction].indices where partner < count {
                    relations[faction][partner] = DiplomaticStatus(
                        rawValue: snapshot.factionRelations[faction][partner]
                    ) ?? .hostile
                }
            }
            factionRelations = relations
        }
        factionMapKnowledge = Array((snapshot.factionMapKnowledge + Array(
            repeating: 0,
            count: max(0, MultiplayerProtocol.maxSnapshotFactions - snapshot.factionMapKnowledge.count)
        )).prefix(MultiplayerProtocol.maxSnapshotFactions))
        tributeAgreements = snapshot.tributeAgreements
        diplomacyMessage = snapshot.diplomacyMessage
        for i in unitUpgradeLevels.indices where i < snapshot.unitUpgradeLevels.count {
            unitUpgradeLevels[i] = snapshot.unitUpgradeLevels[i]
        }
        researchedTechnologies = Set(snapshot.researchedTechnologies.filter(Renderer.technologies.indices.contains))
        activeTechnology = Renderer.technologies.indices.contains(snapshot.activeTechnology) ? snapshot.activeTechnology : -1
        technologyResearchRemaining = max(0, snapshot.technologyResearchRemaining)
        populationCap = snapshot.populationCap
        frameIndex = max(frameIndex, snapshot.frame)
        applyMultiplayerVisibility(snapshot)
        if Renderer.makeBuildingCells(buildings) != previousBuildingCells {
            refreshBlockedCells()
        }
    }

    func applyMultiplayerVisibility(_ snapshot: MultiplayerSnapshot) {
        guard snapshot.visibilityViewerFaction == Renderer.playerFaction,
              snapshot.visibilityWidth == Renderer.gridSize,
              snapshot.visibilityHeight == Renderer.gridSize,
              snapshot.visibility.count == Renderer.cellCount else { return }
        var changed = false
        for cell in snapshot.visibility.indices
            where snapshot.visibility[cell] != MultiplayerProtocol.visibilityUnseen {
            if !exploredCells[cell] {
                exploredCells[cell] = true
                exploredCellCount += 1
                changed = true
            }
            let fogCell = Renderer.fogIndex(forCell: cell)
            fogExploredCells[fogCell] = true
            fogExploredGPU[fogCell] = 1
        }
        if changed {
            fogBufferDirty = true
            minimapTextureDirty = true
        }
    }
}

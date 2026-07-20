import CWindowsFrontend
import Foundation
import MiniRTSCore

struct TimedSnapshot {
    let value: MultiplayerSnapshot
    let receivedAt: TimeInterval
}

enum GameRunOutcome: Equatable {
    case menu
    case quit
}

enum PendingWorldOrder {
    case attackMove
    case patrol
}

final class WindowsGameClient {
    let frontend: OpaquePointer
    let audio: OpaquePointer?
    let options: LaunchOptions
    let session: MultiplayerSession?
    let simulation: GameSimulation?
    var snapshot: MultiplayerSnapshot?
    var selectedUnits: [Int] = []
    var selectedBuilding: Int?
    var pendingBuildKind: Int?
    var pendingBuildLineStart: (x: Float, z: Float)?
    var pendingWorldOrder: PendingWorldOrder?
    var matchEndReason: String?
    var menuError: String?
    var matchEndScreenWasShown = false
    var diplomacyMessage = "Scegli un interlocutore e prepara i termini dell'accordo."
    var lastTitleUpdate: TimeInterval = 0
    var lastSimulationUpdate = Date.timeIntervalSinceReferenceDate
    var snapshotSendAccumulator: TimeInterval = 0
    var finalStateWasSent = false
    var previousRemoteSnapshot: TimedSnapshot?
    var latestRemoteSnapshot: TimedSnapshot?
    var publishedVisibility: [UInt8]?
    let remoteRenderDelay: TimeInterval = 0.10

    init(
        frontend: OpaquePointer,
        audio: OpaquePointer?,
        options: LaunchOptions,
        session: MultiplayerSession?,
        simulation: GameSimulation?
    ) {
        self.frontend = frontend
        self.audio = audio
        self.options = options
        self.session = session
        self.simulation = simulation
        snapshot = simulation?.makeSnapshot(forViewer: GameRules.playerFaction)
        publishTerrainMap()
    }

    func run(allowsReturnToMenu: Bool) -> GameRunOutcome {
        mrts_frontend_set_screen(frontend, Int32(MRTS_SCREEN_GAME.rawValue))
        setTitle("Diadochi RTS · \(modeTitle)")
        var input = MRTSFrontendInput()
        while mrts_frontend_poll(frontend, &input) != 0 {
            mrts_windows_audio_update(audio)
            updateGameState()
            if let failure = networkFailureText {
                menuError = failure
                return .menu
            }
            presentMatchEndIfNeeded()
            if let outcome = handleEvents(
                drainFrontendEvents(frontend),
                allowsReturnToMenu: allowsReturnToMenu
            ) {
                return outcome
            }
            publishScene()
            publishHUD()
            refreshTitleIfNeeded()
            mrts_frontend_render(frontend)
        }
        return .quit
    }

    func updateGameState() {
        guard let simulation else {
            applyLatestSnapshot()
            return
        }
        for command in session?.drainCommands() ?? [] {
            simulation.apply(command)
        }
        let now = Date.timeIntervalSinceReferenceDate
        let dt = max(0, min(0.25, now - lastSimulationUpdate))
        lastSimulationUpdate = now
        if dt > 0 {
            simulation.step(dt: Float(dt))
            snapshotSendAccumulator += dt
        }
        snapshot = simulation.makeSnapshot(forViewer: GameRules.playerFaction)
        if let snapshot { sanitizeSelection(for: snapshot) }
        updateAuthoritativeMatchState(simulation)
        if session?.role == .host, snapshotSendAccumulator >= 0.10,
           let snapshot {
            snapshotSendAccumulator.formTruncatingRemainder(dividingBy: 0.10)
            session?.sendSnapshot(snapshot)
        }
    }

    func updateAuthoritativeMatchState(_ simulation: GameSimulation) {
        guard case let .finished(reason) = simulation.match else { return }
        matchEndReason = reason
        selectedUnits.removeAll()
        selectedBuilding = nil
        pendingBuildKind = nil
        pendingBuildLineStart = nil
        pendingWorldOrder = nil
        guard session?.role == .host, !finalStateWasSent, let snapshot else { return }
        finalStateWasSent = true
        session?.sendFinalState(snapshot, reason: reason)
    }

    func applyLatestSnapshot() {
        if let latest = session?.drainSnapshots().last {
            rememberRemoteSnapshot(latest)
            snapshot = latest
            sanitizeSelection(for: latest)
        }
        if let matchEnd = session?.drainMatchEnds().last {
            matchEndReason = matchEnd.reason
            finishRemoteInterpolation()
            selectedUnits.removeAll()
            selectedBuilding = nil
            pendingBuildKind = nil
            pendingBuildLineStart = nil
            pendingWorldOrder = nil
        }
    }

    func sanitizeSelection(for snapshot: MultiplayerSnapshot) {
        selectedUnits.removeAll { index in
            !snapshot.units.indices.contains(index) || !isFriendly(snapshot.units[index])
        }
        if let selectedBuilding,
           !snapshot.buildings.indices.contains(selectedBuilding) ||
           !isFriendly(snapshot.buildings[selectedBuilding]) {
            self.selectedBuilding = nil
        }
    }

    var networkFailureText: String? {
        guard matchEndReason == nil, let session else { return nil }
        let status = session.statusText
        let failed = status.localizedCaseInsensitiveContains("errore rete") ||
            status.localizedCaseInsensitiveContains("rifiutato") ||
            status.localizedCaseInsensitiveContains("disconnesso")
        return failed ? status : nil
    }

    func rememberRemoteSnapshot(_ latest: MultiplayerSnapshot) {
        guard interpolatesRemoteSnapshots else { return }
        previousRemoteSnapshot = latestRemoteSnapshot
        latestRemoteSnapshot = TimedSnapshot(
            value: latest,
            receivedAt: Date.timeIntervalSinceReferenceDate
        )
    }

    func finishRemoteInterpolation() {
        guard interpolatesRemoteSnapshots, let snapshot else { return }
        previousRemoteSnapshot = nil
        latestRemoteSnapshot = TimedSnapshot(
            value: snapshot,
            receivedAt: Date.timeIntervalSinceReferenceDate
        )
    }

    func presentMatchEndIfNeeded() {
        guard matchEndReason != nil, !matchEndScreenWasShown else { return }
        matchEndScreenWasShown = true
        mrts_frontend_set_screen(frontend, Int32(MRTS_SCREEN_MATCH_END.rawValue))
    }

    func handleEvents(
        _ events: [MRTSFrontendEvent],
        allowsReturnToMenu: Bool
    ) -> GameRunOutcome? {
        for event in events {
            if let outcome = handleNavigationEvent(event, allowsReturnToMenu: allowsReturnToMenu) {
                return outcome
            }
            guard matchEndReason == nil else { continue }
            handleGameplayEvent(event)
        }
        return nil
    }

    func handleNavigationEvent(
        _ event: MRTSFrontendEvent,
        allowsReturnToMenu: Bool
    ) -> GameRunOutcome? {
        if event.kind == Int32(MRTS_EVENT_QUIT.rawValue) {
            return .quit
        }
        if event.kind == Int32(MRTS_EVENT_ESCAPE.rawValue) {
            return allowsReturnToMenu || matchEndReason != nil ? .menu : .quit
        }
        guard event.kind == Int32(MRTS_EVENT_MENU_ACTION.rawValue) else { return nil }
        if event.actionID == Int32(MRTS_ACTION_RETURN_TO_MENU.rawValue) { return .menu }
        if event.actionID == Int32(MRTS_ACTION_QUIT_GAME.rawValue) { return .quit }
        return nil
    }

    func handleGameplayEvent(_ event: MRTSFrontendEvent) {
        switch event.kind {
        case Int32(MRTS_EVENT_SELECT_POINT.rawValue):
            selectObject(atX: event.worldX, z: event.worldZ, toggle: event.shiftDown != 0)
        case Int32(MRTS_EVENT_SELECT_RECT.rawValue):
            selectUnits(in: event)
        case Int32(MRTS_EVENT_WORLD_COMMAND.rawValue):
            sendWorldCommand(event)
        case Int32(MRTS_EVENT_ACTION_MODE.rawValue):
            setActionMode(event.actionID)
        case Int32(MRTS_EVENT_HUD_ACTION.rawValue):
            handleHUDAction(event)
        default:
            break
        }
    }

    func sendUnitOrder(_ kind: String) {
        guard !selectedUnits.isEmpty else { return }
        clearPendingCommands()
        submit(MultiplayerCommand(kind: kind, units: selectedUnits))
    }

    func submit(_ command: MultiplayerCommand) {
        if let simulation {
            simulation.apply(command)
        } else {
            session?.sendCommand(command)
        }
    }

    func selectObject(atX x: Float, z: Float, toggle: Bool) {
        guard let snapshot else {
            selectedUnits.removeAll()
            selectedBuilding = nil
            clearPendingCommands()
            return
        }
        let hitRadiusSquared: Float = 3.2 * 3.2
        var bestDistance = hitRadiusSquared
        var bestIndex: Int?
        for (index, unit) in snapshot.units.enumerated() where isFriendly(unit) {
            let dx = unit.x - x
            let dz = unit.z - z
            let distance = dx * dx + dz * dz
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        if let bestIndex {
            selectUnit(bestIndex, toggle: toggle)
            return
        }
        if let building = hitFriendlyBuilding(in: snapshot, atX: x, z: z) {
            selectedUnits.removeAll()
            selectedBuilding = building
            clearPendingCommands()
            return
        }
        if !toggle {
            selectedUnits.removeAll()
            selectedBuilding = nil
            clearPendingCommands()
        }
    }

    func selectUnit(_ index: Int, toggle: Bool) {
        selectedBuilding = nil
        clearPendingCommands()
        if toggle, let selectedIndex = selectedUnits.firstIndex(of: index) {
            selectedUnits.remove(at: selectedIndex)
        } else if toggle {
            selectedUnits.append(index)
        } else {
            selectedUnits = [index]
        }
    }

    func selectUnits(in event: MRTSFrontendEvent) {
        guard let snapshot else { return }
        let minX = min(event.screenX0, event.screenX1)
        let maxX = max(event.screenX0, event.screenX1)
        let minY = min(event.screenY0, event.screenY1)
        let maxY = max(event.screenY0, event.screenY1)
        var hits: [Int] = []
        for (index, unit) in snapshot.units.enumerated() where isFriendly(unit) {
            var screenX: Float = 0
            var screenY: Float = 0
            guard mrts_frontend_project_world(
                frontend, unit.x, unit.y, unit.z, &screenX, &screenY
            ) != 0 else { continue }
            if screenX >= minX, screenX <= maxX, screenY >= minY, screenY <= maxY {
                hits.append(index)
            }
        }
        clearPendingCommands()
        if event.shiftDown != 0 {
            var combined = Set(selectedUnits)
            combined.formUnion(hits)
            selectedUnits = combined.sorted()
            if !hits.isEmpty { selectedBuilding = nil }
        } else {
            selectedUnits = hits
            selectedBuilding = nil
        }
    }

    func sendWorldCommand(_ event: MRTSFrontendEvent) {
        let explicitOrder = pendingWorldOrder
        pendingWorldOrder = nil
        let order: PendingWorldOrder? = event.shiftDown != 0 ? .attackMove : explicitOrder
        sendContextCommand(toX: event.worldX, z: event.worldZ, order: order)
    }

    func sendContextCommand(toX x: Float, z: Float, order: PendingWorldOrder?) {
        guard let snapshot, !selectedUnits.isEmpty else { return }
        if let pendingBuildKind, selectedUnits.contains(where: {
            snapshot.units.indices.contains($0) && snapshot.units[$0].kind == GameRules.workerKind
        }) {
            if isLineBuilding(pendingBuildKind), pendingBuildLineStart == nil {
                pendingBuildLineStart = (x, z)
                return
            }
            if let start = pendingBuildLineStart {
                submit(MultiplayerCommand(
                    kind: "buildLine", units: selectedUnits,
                    x: start.x, z: start.z, endX: x, endZ: z,
                    unitKind: pendingBuildKind
                ))
                self.pendingBuildKind = nil
                pendingBuildLineStart = nil
                return
            }
            submit(MultiplayerCommand(
                kind: "build", units: selectedUnits, x: x, z: z,
                unitKind: pendingBuildKind
            ))
            self.pendingBuildKind = nil
            return
        }
        if let order {
            let kind = order == .patrol ? "patrol" : "attackMove"
            submit(MultiplayerCommand(kind: kind, units: selectedUnits, x: x, z: z))
            return
        }
        if let target = hitUnit(in: snapshot, atX: x, z: z, hostile: true) {
            submit(MultiplayerCommand(kind: "attackUnit", units: selectedUnits, target: target))
            return
        }
        if selectedUnits.contains(where: { snapshot.units.indices.contains($0) && snapshot.units[$0].kind == 0 }),
           let target = hitResource(in: snapshot, atX: x, z: z) {
            submit(MultiplayerCommand(kind: "gather", units: selectedUnits, target: target))
            return
        }
        if let building = hitFriendlyBuilding(in: snapshot, atX: x, z: z) {
            let kind = snapshot.buildings[building].kind
            let workers = selectedUnits.filter {
                snapshot.units.indices.contains($0)
                    && snapshot.units[$0].kind == GameRules.workerKind
            }
            if (kind == GameRules.fieldKind || kind == GameRules.livestockKind), !workers.isEmpty {
                submit(MultiplayerCommand(
                    kind: "assignFood",
                    units: workers,
                    building: building
                ))
            } else {
                submit(MultiplayerCommand(
                    kind: "garrison",
                    units: selectedUnits,
                    building: building
                ))
            }
            return
        }
        if let building = hitHostileBuilding(in: snapshot, atX: x, z: z) {
            let target = snapshot.buildings[building]
            submit(MultiplayerCommand(
                kind: "attackMove", units: selectedUnits, x: target.x, z: target.z
            ))
            return
        }
        submit(MultiplayerCommand(kind: "move", units: selectedUnits, x: x, z: z))
    }

    func setActionMode(_ actionID: Int32) {
        if actionID == Int32(MRTS_ACTION_ATTACK_MOVE.rawValue) {
            pendingWorldOrder = .attackMove
        } else if actionID == Int32(MRTS_ACTION_PATROL.rawValue) {
            pendingWorldOrder = .patrol
        }
        pendingBuildKind = nil
        pendingBuildLineStart = nil
    }

    func handleHUDAction(_ event: MRTSFrontendEvent) {
        switch event.actionID {
        case Int32(MRTS_ACTION_STOP.rawValue):
            sendUnitOrder("stop")
        case Int32(MRTS_ACTION_HOLD.rawValue):
            sendUnitOrder("hold")
        case Int32(MRTS_ACTION_ATTACK_MOVE.rawValue), Int32(MRTS_ACTION_PATROL.rawValue):
            setActionMode(event.actionID)
        case Int32(MRTS_ACTION_BUILD.rawValue):
            beginBuild(kind: Int(event.argument))
        case Int32(MRTS_ACTION_PRODUCE.rawValue):
            sendBuildingOrder("produce", unitKind: Int(event.argument))
        case Int32(MRTS_ACTION_UNIT_UPGRADE.rawValue):
            sendBuildingOrder("unitUpgrade", unitKind: Int(event.argument))
        case Int32(MRTS_ACTION_UPGRADE.rawValue):
            sendBuildingOrder("upgrade")
        case Int32(MRTS_ACTION_CANCEL_QUEUE.rawValue):
            sendBuildingOrder("cancelQueue")
        case Int32(MRTS_ACTION_EJECT.rawValue):
            sendBuildingOrder("eject")
        case Int32(MRTS_ACTION_CONTINUOUS_PRODUCTION.rawValue):
            sendBuildingOrder("continuousProduce")
        case Int32(MRTS_ACTION_TECHNOLOGY.rawValue):
            sendBuildingOrder("technology", command: Int(event.argument))
        case Int32(MRTS_ACTION_DIPLOMACY_RELATION.rawValue):
            submit(MultiplayerCommand(
                kind: "relation",
                target: Int(event.faction),
                command: Int(event.relation)
            ))
            diplomacyMessage = "Il messaggero è partito: la nuova relazione sarà applicata dall'autorità di gioco."
        case Int32(MRTS_ACTION_DIPLOMACY_TRADE.rawValue):
            submit(MultiplayerCommand(
                kind: "trade",
                units: [
                    Int(event.offerKind), Int(event.offerAmount),
                    Int(event.requestKind), Int(event.requestAmount)
                ],
                target: Int(event.faction)
            ))
            diplomacyMessage = "Proposta inviata: lo scambio sarà registrato nello stato condiviso."
        case Int32(MRTS_ACTION_DIPLOMACY_PROPOSAL.rawValue):
            submit(MultiplayerCommand(
                kind: "diplomacy",
                units: [
                    Int(event.offerKind), Int(event.offerAmount),
                    Int(event.requestKind), Int(event.requestAmount),
                    Int(event.diplomacyFlags)
                ],
                target: Int(event.faction),
                command: Int(event.relation)
            ))
            diplomacyMessage = "Il messaggero è partito; attendi la risposta della fazione."
        default:
            break
        }
    }

    func beginBuild(kind: Int) {
        guard selectedUnitsContainWorker(), GameRules.buildingNames.indices.contains(kind) else { return }
        pendingBuildKind = kind
        pendingBuildLineStart = nil
        pendingWorldOrder = nil
    }

    func clearPendingCommands() {
        pendingBuildKind = nil
        pendingBuildLineStart = nil
        pendingWorldOrder = nil
    }

    func isLineBuilding(_ kind: Int) -> Bool {
        kind == GameRules.palisadeKind || kind == GameRules.wallKind
    }

    func sendBuildingOrder(_ kind: String, unitKind: Int = -1, command: Int = -1) {
        guard let selectedBuilding else { return }
        submit(MultiplayerCommand(
            kind: kind, unitKind: unitKind, building: selectedBuilding, command: command
        ))
    }

    func selectedUnitsContainWorker() -> Bool {
        guard let snapshot else { return false }
        return selectedUnits.contains {
            snapshot.units.indices.contains($0) && snapshot.units[$0].kind == GameRules.workerKind
        }
    }

    func hitUnit(in snapshot: MultiplayerSnapshot, atX x: Float, z: Float, hostile: Bool) -> Int? {
        nearestIndex(snapshot.units, atX: x, z: z, radius: 3.2) { unit in
            unit.health > 0 && unit.garrisonedIn < 0 && (unit.enemy == hostile)
        }
    }

    func hitResource(in snapshot: MultiplayerSnapshot, atX x: Float, z: Float) -> Int? {
        nearestIndex(snapshot.resources, atX: x, z: z, radius: 3.8) { $0.amount > 0 }
    }

    func hitFriendlyBuilding(in snapshot: MultiplayerSnapshot, atX x: Float, z: Float) -> Int? {
        nearestIndex(snapshot.buildings, atX: x, z: z, radius: 4.2) {
            self.isFriendly($0) && $0.constructionProgress >= 1
        }
    }

    func hitHostileBuilding(in snapshot: MultiplayerSnapshot, atX x: Float, z: Float) -> Int? {
        nearestIndex(snapshot.buildings, atX: x, z: z, radius: 5.2) {
            $0.enemy && $0.health > 0
        }
    }

    func publishScene() {
        publishVisibilityMap(from: snapshot)
        guard let renderSnapshot = snapshotForRendering() else {
            mrts_frontend_set_scene(frontend, nil, 0, nil, 0, nil, 0)
            return
        }
        let selection = Set(selectedUnits)
        let units: [MRTSUnitVisual] = renderSnapshot.units.enumerated().compactMap {
            element -> MRTSUnitVisual? in
            guard element.element.health > 0, element.element.garrisonedIn < 0 else { return nil }
            return unitVisual(
                element.element,
                unitID: element.offset,
                selected: selection.contains(element.offset),
                factionChoice: options.factionChoice
            )
        }
        let buildings: [MRTSBuildingVisual] = renderSnapshot.buildings.enumerated().compactMap {
            element -> MRTSBuildingVisual? in
            guard element.element.health > 0 else { return nil }
            return buildingVisual(
                element.element,
                selected: element.offset == selectedBuilding,
                factionChoice: options.factionChoice
            )
        }
        let resources = renderSnapshot.resources.compactMap {
            $0.amount > 0 ? resourceVisual($0) : nil
        }
        units.withUnsafeBufferPointer { unitBuffer in
            buildings.withUnsafeBufferPointer { buildingBuffer in
                resources.withUnsafeBufferPointer { resourceBuffer in
                    mrts_frontend_set_scene(
                        frontend,
                        unitBuffer.baseAddress,
                        Int32(unitBuffer.count),
                        buildingBuffer.baseAddress,
                        Int32(buildingBuffer.count),
                        resourceBuffer.baseAddress,
                        Int32(resourceBuffer.count)
                    )
                }
            }
        }
    }

    func publishTerrainMap() {
        let terrain: (heights: [Int], water: [Bool])
        if let simulation {
            terrain = (simulation.terrainHeights, simulation.terrainWater)
        } else {
            let generated = GameWorldBuilder.makeTerrain()
            terrain = (generated.heights, generated.water)
        }
        let heights = terrain.heights.map { Int8(clamping: $0) }
        let water = terrain.water.map { UInt8($0 ? 1 : 0) }
        heights.withUnsafeBufferPointer { heightBuffer in
            water.withUnsafeBufferPointer { waterBuffer in
                mrts_frontend_set_map(
                    frontend,
                    heightBuffer.baseAddress,
                    waterBuffer.baseAddress,
                    Int32(GameRules.gridSize),
                    Int32(GameRules.gridSize)
                )
            }
        }
    }

    func publishVisibilityMap(from snapshot: MultiplayerSnapshot?) {
        let valid = snapshot.map {
            $0.visibilityViewerFaction == GameRules.playerFaction &&
                $0.visibilityWidth == GameRules.gridSize &&
                $0.visibilityHeight == GameRules.gridSize &&
                $0.visibility.count == GameRules.cellCount
        } ?? false
        guard valid, let visibility = snapshot?.visibility else {
            guard publishedVisibility != [] else { return }
            mrts_frontend_set_visibility(frontend, nil, 0, 0)
            publishedVisibility = []
            return
        }
        guard visibility != publishedVisibility else { return }
        visibility.withUnsafeBufferPointer {
            mrts_frontend_set_visibility(
                frontend,
                $0.baseAddress,
                Int32(GameRules.gridSize),
                Int32(GameRules.gridSize)
            )
        }
        publishedVisibility = visibility
    }

    func publishHUD() {
        guard let snapshot else {
            mrts_frontend_set_hud(frontend, nil)
            mrts_frontend_set_diplomacy(frontend, nil)
            return
        }
        var hud = MRTSHUDState()
        hud.resources.0 = resourceValue(0, in: snapshot)
        hud.resources.1 = resourceValue(1, in: snapshot)
        hud.resources.2 = resourceValue(2, in: snapshot)
        hud.resources.3 = resourceValue(3, in: snapshot)
        hud.population = Int32(clamping: playerPopulation(in: snapshot))
        hud.populationCap = Int32(clamping: snapshot.populationCap)
        hud.elapsedSeconds = Int32(clamping: snapshot.frame / 60)
        hud.selectedCount = Int32(clamping: selectedUnits.count + (selectedBuilding == nil ? 0 : 1))
        let technology: String
        if GameRules.technologies.indices.contains(snapshot.activeTechnology) {
            let definition = GameRules.technologies[snapshot.activeTechnology]
            let progress = max(0, min(1, 1 - snapshot.technologyResearchRemaining / definition.researchSeconds))
            hud.technologyProgressPercent = Int32((progress * 100).rounded())
            technology = "Ricerca: " + definition.name
        } else {
            hud.technologyProgressPercent = -1
            technology = ""
        }
        let status = hudStatusText
        let network = session?.statusText ?? "Partita locale"
        let selection = selectionText(in: snapshot)
        let message = hudMessageText
        let actions = hudActions(in: snapshot)
        withHUDStrings(
            status: status,
            network: network,
            selection: selection,
            message: message,
            technology: technology,
            actions: actions
        ) { statusPointer, networkPointer, selectionPointer, messagePointer, technologyPointer, actionBuffer in
            hud.statusUTF8 = statusPointer
            hud.networkUTF8 = networkPointer
            hud.selectionUTF8 = selectionPointer
            hud.messageUTF8 = messagePointer
            hud.technologyNameUTF8 = technologyPointer
            hud.actions = actionBuffer.baseAddress
            hud.actionCount = Int32(actionBuffer.count)
            mrts_frontend_set_hud(frontend, &hud)
        }
        publishDiplomacy(from: snapshot)
    }

    func publishDiplomacy(from snapshot: MultiplayerSnapshot) {
        var diplomacy = MRTSDiplomacyState()
        if !snapshot.diplomacyMessage.isEmpty { diplomacyMessage = snapshot.diplomacyMessage }
        diplomacy.marketAvailable = snapshot.buildings.contains {
            $0.faction == GameRules.playerFaction && $0.kind == GameRules.marketKind &&
                $0.health > 0 && $0.constructionProgress >= 1
        } ? 1 : 0
        diplomacy.receiveRatePercent = snapshot.researchedTechnologies.contains(
            GameRules.technologyGlassblowing
        ) ? 100 : 80
        let relations = (0..<4).map { relationValue(with: $0, in: snapshot) }
        withUnsafeMutableBytes(of: &diplomacy.relations) { storage in
            let values = storage.bindMemory(to: Int32.self)
            for index in values.indices { values[index] = Int32(relations[index]) }
        }
        var stocks = Array(repeating: Int32(0), count: 16)
        for faction in 0..<4 {
            let source = snapshot.factionResourceStock.indices.contains(faction)
                ? snapshot.factionResourceStock[faction] : []
            for kind in 0..<4 where source.indices.contains(kind) {
                stocks[faction * 4 + kind] = Int32(clamping: source[kind])
            }
        }
        for kind in 0..<4 where snapshot.resourceStock.indices.contains(kind) {
            stocks[kind] = Int32(clamping: snapshot.resourceStock[kind])
        }
        withUnsafeMutableBytes(of: &diplomacy.partnerResources) { storage in
            let values = storage.bindMemory(to: Int32.self)
            for index in values.indices { values[index] = stocks[index] }
        }
        let knowledgeMask = snapshot.factionMapKnowledge.indices.contains(GameRules.playerFaction)
            ? snapshot.factionMapKnowledge[GameRules.playerFaction] : 0
        withUnsafeMutableBytes(of: &diplomacy.mapKnowledge) { storage in
            let values = storage.bindMemory(to: Int32.self)
            for faction in values.indices {
                values[faction] = knowledgeMask & (1 << faction) != 0 ? 1 : 0
            }
        }
        var incoming = Array(repeating: Int32(0), count: 8)
        var outgoing = Array(repeating: Int32(0), count: 8)
        for agreement in snapshot.tributeAgreements {
            if agreement.recipient == GameRules.playerFaction && (1..<4).contains(agreement.payer) {
                incoming[agreement.payer * 2] = Int32(agreement.resourceKind)
                incoming[agreement.payer * 2 + 1] = Int32(clamping: agreement.amount)
            }
            if agreement.payer == GameRules.playerFaction && (1..<4).contains(agreement.recipient) {
                outgoing[agreement.recipient * 2] = Int32(agreement.resourceKind)
                outgoing[agreement.recipient * 2 + 1] = Int32(clamping: agreement.amount)
            }
        }
        withUnsafeMutableBytes(of: &diplomacy.incomingTributes) { storage in
            let values = storage.bindMemory(to: Int32.self)
            for index in values.indices { values[index] = incoming[index] }
        }
        withUnsafeMutableBytes(of: &diplomacy.outgoingTributes) { storage in
            let values = storage.bindMemory(to: Int32.self)
            for index in values.indices { values[index] = outgoing[index] }
        }
        diplomacyMessage.withCString { message in
            diplomacy.messageUTF8 = message
            mrts_frontend_set_diplomacy(frontend, &diplomacy)
        }
    }

    func relationValue(with faction: Int, in snapshot: MultiplayerSnapshot) -> Int {
        if snapshot.factionRelations.indices.contains(GameRules.playerFaction),
           snapshot.factionRelations[GameRules.playerFaction].indices.contains(faction) {
            return snapshot.factionRelations[GameRules.playerFaction][faction]
        }
        if faction == GameRules.playerFaction { return GameDiplomaticStatus.allied.rawValue }
        let playerTeam = snapshot.factionTeams.indices.contains(GameRules.playerFaction)
            ? snapshot.factionTeams[GameRules.playerFaction] : GameRules.playerFaction
        let otherTeam = snapshot.factionTeams.indices.contains(faction)
            ? snapshot.factionTeams[faction] : faction
        return playerTeam == otherTeam
            ? GameDiplomaticStatus.allied.rawValue : GameDiplomaticStatus.hostile.rawValue
    }

    func resourceValue(_ index: Int, in snapshot: MultiplayerSnapshot) -> Int32 {
        guard snapshot.resourceStock.indices.contains(index) else { return 0 }
        return Int32(clamping: snapshot.resourceStock[index])
    }

    func playerPopulation(in snapshot: MultiplayerSnapshot) -> Int {
        let living = snapshot.units.reduce(0) {
            $0 + ($1.faction == GameRules.playerFaction && $1.health > 0 ? 1 : 0)
        }
        return snapshot.buildings.reduce(living) { count, building in
            guard building.faction == GameRules.playerFaction else { return count }
            return count + building.productionQueue.count
        }
    }

    var hudStatusText: String {
        if matchEndReason != nil { return "Partita conclusa" }
        let faction = GameRules.factionProfiles[options.factionChoice].name
        if options.mode.isClient { return "\(faction) · Client multipiattaforma" }
        return "\(faction) · IA \(options.difficulty.label)"
    }

    func selectionText(in snapshot: MultiplayerSnapshot) -> String {
        if selectedUnits.count == 1, let index = selectedUnits.first,
           snapshot.units.indices.contains(index) {
            let unit = snapshot.units[index]
            return "\(unitName(unit.kind)) · salute \(healthPercent(unit.health))%"
        }
        if selectedUnits.count > 1 {
            return "\(selectedUnits.count) unità"
        }
        if let selectedBuilding, snapshot.buildings.indices.contains(selectedBuilding) {
            let building = snapshot.buildings[selectedBuilding]
            let name = buildingName(building.kind)
            let queue = building.productionQueue.isEmpty ? "" : " · coda \(building.productionQueue.count)"
            return "\(name) · livello \(building.level) · salute \(healthPercent(building.health))%\(queue)"
        }
        return "Nessuna selezione"
    }

    var hudMessageText: String {
        if let matchEndReason { return matchMessage(for: matchEndReason) }
        if let pendingBuildKind {
            let name = buildingName(pendingBuildKind)
            if pendingBuildLineStart != nil { return "\(name): scegli il punto finale" }
            if isLineBuilding(pendingBuildKind) { return "\(name): scegli il punto iniziale" }
            return "Posiziona \(name) con RMB"
        }
        if let pendingWorldOrder {
            return pendingWorldOrder == .patrol
                ? "Pattuglia: scegli la destinazione"
                : "Attacco-movimento: scegli la destinazione"
        }
        return "RMB: ordine contestuale · Shift+RMB: attacco-movimento · T: diplomazia"
    }

    func matchMessage(for reason: String) -> String {
        reason == "enemy_annihilated"
            ? "Vittoria: le fazioni nemiche sono state annientate."
            : "Sconfitta: le tue forze sono state annientate."
    }

    func hudActions(in snapshot: MultiplayerSnapshot) -> [HUDActionDescriptor] {
        guard matchEndReason == nil else { return [] }
        if !selectedUnits.isEmpty { return unitActions(in: snapshot) }
        guard let selectedBuilding, snapshot.buildings.indices.contains(selectedBuilding) else {
            return []
        }
        return buildingActions(snapshot.buildings[selectedBuilding], in: snapshot)
    }

    func unitActions(in snapshot: MultiplayerSnapshot) -> [HUDActionDescriptor] {
        var actions = [
            hudAction(MRTS_ACTION_STOP, label: "Stop [S]"),
            hudAction(MRTS_ACTION_HOLD, label: "Mantieni [H]"),
            hudAction(MRTS_ACTION_ATTACK_MOVE, label: "Attacca-muovi [A]"),
            hudAction(MRTS_ACTION_PATROL, label: "Pattuglia [P]")
        ]
        guard selectedUnitsContainWorker() else { return actions }
        for kind in GameRules.buildingNames.indices {
            actions.append(hudAction(
                MRTS_ACTION_BUILD,
                argument: kind,
                enabled: canAfford(GameRules.buildingCost[kind], in: snapshot),
                label: "\(GameRules.buildingNames[kind]) [F\(kind + 1)]"
            ))
        }
        return Array(actions.prefix(16))
    }

    func buildingActions(
        _ building: MultiplayerBuildingState,
        in snapshot: MultiplayerSnapshot
    ) -> [HUDActionDescriptor] {
        if building.kind == GameRules.schoolKind {
            return GameRules.technologies.indices.map { technology in
                let active = snapshot.activeTechnology == technology
                let completed = snapshot.researchedTechnologies.contains(technology)
                let status = completed ? "Completata" : (active ? "In ricerca" : "Ricerca")
                return hudAction(
                    MRTS_ACTION_TECHNOLOGY,
                    argument: technology,
                    enabled: technologyCanResearch(technology, in: snapshot),
                    label: status + " " + GameRules.technologies[technology].name
                )
            }
        }
        guard GameRules.buildingProduces.indices.contains(building.kind) else { return [] }
        let kinds = GameRules.buildingProduces[building.kind]
        var actions: [HUDActionDescriptor] = []
        for kind in kinds {
            let enabled = building.productionQueue.count < GameRules.productionQueueLimit &&
                playerPopulation(in: snapshot) < snapshot.populationCap &&
                canAfford(GameRules.unitCost[kind], in: snapshot)
            actions.append(hudAction(
                MRTS_ACTION_PRODUCE,
                argument: kind,
                enabled: enabled,
                label: "Produci \(unitName(kind)) [\(kind + 1)]"
            ))
        }
        for kind in kinds {
            let level = snapshot.unitUpgradeLevels.indices.contains(kind)
                ? snapshot.unitUpgradeLevels[kind] : 1
            let cost = GameRules.unitUpgradeBaseCost[kind].map { $0 * level }
            actions.append(hudAction(
                MRTS_ACTION_UNIT_UPGRADE,
                argument: kind,
                enabled: level < GameRules.maxUnitUpgradeLevel && canAfford(cost, in: snapshot),
                label: "Migliora \(unitName(kind)) [Shift+\(kind + 1)]"
            ))
        }
        let upgradeTargets = building.kind == GameRules.palisadeKind && building.constructionGroup >= 0
            ? snapshot.buildings.filter {
                $0.health > 0 && $0.kind == GameRules.palisadeKind &&
                    $0.constructionGroup == building.constructionGroup
            }
            : [building]
        let upgradeCost = GameRules.buildingUpgradeBaseCost[building.kind].map {
            $0 * building.level * upgradeTargets.count
        }
        let upgradeLabel = building.kind == GameRules.palisadeKind
            ? "Converti in Mura [U]"
            : "Migliora \(buildingName(building.kind)) [U]"
        actions.append(hudAction(
            MRTS_ACTION_UPGRADE,
            enabled: building.level < GameRules.maxBuildingLevel &&
                upgradeTargets.allSatisfy { $0.constructionProgress >= 1 } &&
                canAfford(upgradeCost, in: snapshot),
            label: upgradeLabel
        ))
        actions.append(hudAction(
            MRTS_ACTION_CONTINUOUS_PRODUCTION,
            enabled: continuousKind(in: snapshot) >= 0 || !building.productionQueue.isEmpty,
            label: continuousKind(in: snapshot) >= 0
                ? "Continuo ON: " + unitName(continuousKind(in: snapshot))
                : "Recluta continuamente"
        ))
        actions.append(hudAction(
            MRTS_ACTION_CANCEL_QUEUE,
            enabled: !building.productionQueue.isEmpty,
            label: "Annulla coda [C]"
        ))
        actions.append(hudAction(
            MRTS_ACTION_EJECT,
            enabled: !building.garrison.isEmpty,
            label: "Espelli guarnigione [E]"
        ))
        return Array(actions.prefix(16))
    }

    func continuousKind(in snapshot: MultiplayerSnapshot) -> Int {
        guard let selectedBuilding,
              snapshot.continuousProductionKinds.indices.contains(selectedBuilding) else { return -1 }
        return snapshot.continuousProductionKinds[selectedBuilding]
    }

    func technologyCanResearch(_ technology: Int, in snapshot: MultiplayerSnapshot) -> Bool {
        guard GameRules.technologies.indices.contains(technology),
              snapshot.activeTechnology < 0,
              !snapshot.researchedTechnologies.contains(technology) else { return false }
        let definition = GameRules.technologies[technology]
        return definition.prerequisites.allSatisfy(snapshot.researchedTechnologies.contains) &&
            canAfford(definition.cost, in: snapshot)
    }

    func hudAction(
        _ action: MRTSFrontendActionID,
        argument: Int = 0,
        enabled: Bool = true,
        label: String
    ) -> HUDActionDescriptor {
        HUDActionDescriptor(
            actionID: Int32(action.rawValue),
            argument: Int32(clamping: argument),
            enabled: enabled,
            label: label
        )
    }

    func canAfford(_ cost: [Int], in snapshot: MultiplayerSnapshot) -> Bool {
        cost.indices.allSatisfy {
            snapshot.resourceStock.indices.contains($0) && snapshot.resourceStock[$0] >= cost[$0]
        }
    }

    func unitName(_ kind: Int) -> String {
        let names = GameRules.factionProfiles[options.factionChoice].unitNames
        return names.indices.contains(kind) ? names[kind] : "Unità"
    }

    func buildingName(_ kind: Int) -> String {
        GameRules.buildingNames.indices.contains(kind) ? GameRules.buildingNames[kind] : "Edificio"
    }

    func healthPercent(_ health: Float) -> Int {
        Int((max(0, min(1, health)) * 100).rounded())
    }

    func snapshotForRendering() -> MultiplayerSnapshot? {
        guard interpolatesRemoteSnapshots, matchEndReason == nil,
              let latestRemoteSnapshot else { return snapshot }
        guard let previousRemoteSnapshot,
              previousRemoteSnapshot.value.frame <= latestRemoteSnapshot.value.frame else {
            return latestRemoteSnapshot.value
        }
        let interval = latestRemoteSnapshot.receivedAt - previousRemoteSnapshot.receivedAt
        guard interval > 0, interval.isFinite else { return latestRemoteSnapshot.value }
        let renderTime = Date.timeIntervalSinceReferenceDate - remoteRenderDelay
        let progress = (renderTime - previousRemoteSnapshot.receivedAt) / interval
        let factor = Float(max(0, min(1, progress)))
        return interpolatedSnapshot(
            from: previousRemoteSnapshot.value,
            to: latestRemoteSnapshot.value,
            factor: factor
        )
    }

    func interpolatedSnapshot(
        from previous: MultiplayerSnapshot,
        to latest: MultiplayerSnapshot,
        factor: Float
    ) -> MultiplayerSnapshot {
        var result = latest
        interpolateUnits(in: &result, from: previous, factor: factor)
        interpolateBuildings(in: &result, from: previous, factor: factor)
        return result
    }

    func interpolateUnits(
        in result: inout MultiplayerSnapshot,
        from previous: MultiplayerSnapshot,
        factor: Float
    ) {
        guard previous.units.count == result.units.count else { return }
        for index in result.units.indices {
            let old = previous.units[index]
            let new = result.units[index]
            guard compatible(old, new) else { continue }
            result.units[index].x = interpolate(old.x, new.x, factor)
            result.units[index].y = interpolate(old.y, new.y, factor)
            result.units[index].z = interpolate(old.z, new.z, factor)
            result.units[index].health = interpolate(old.health, new.health, factor)
            if let oldFacing = old.facing, let newFacing = new.facing {
                result.units[index].facing = interpolateAngle(oldFacing, newFacing, factor)
            }
        }
    }

    func interpolateBuildings(
        in result: inout MultiplayerSnapshot,
        from previous: MultiplayerSnapshot,
        factor: Float
    ) {
        guard previous.buildings.count == result.buildings.count else { return }
        for index in result.buildings.indices {
            let old = previous.buildings[index]
            let new = result.buildings[index]
            guard compatible(old, new) else { continue }
            result.buildings[index].health = interpolate(old.health, new.health, factor)
            result.buildings[index].constructionProgress = interpolate(
                old.constructionProgress,
                new.constructionProgress,
                factor
            )
        }
    }

    func compatible(_ old: MultiplayerUnitState, _ new: MultiplayerUnitState) -> Bool {
        old.health > 0 && new.health > 0 && old.garrisonedIn == new.garrisonedIn &&
            old.kind == new.kind && old.faction == new.faction && old.enemy == new.enemy
    }

    func compatible(_ old: MultiplayerBuildingState, _ new: MultiplayerBuildingState) -> Bool {
        old.health > 0 && new.health > 0 &&
            old.kind == new.kind && old.faction == new.faction && old.enemy == new.enemy &&
            old.constructionGroup == new.constructionGroup
    }

    func interpolate(_ old: Float, _ new: Float, _ factor: Float) -> Float {
        old + (new - old) * factor
    }

    func interpolateAngle(_ old: Float, _ new: Float, _ factor: Float) -> Float {
        var delta = (new - old).truncatingRemainder(dividingBy: .pi * 2)
        if delta > .pi { delta -= .pi * 2 }
        if delta < -.pi { delta += .pi * 2 }
        return old + delta * factor
    }

    var interpolatesRemoteSnapshots: Bool {
        options.mode.isClient
    }

    func refreshTitleIfNeeded() {
        let now = Date.timeIntervalSinceReferenceDate
        guard now - lastTitleUpdate >= 0.25 else { return }
        lastTitleUpdate = now
        let frame = snapshot?.frame ?? 0
        let unitCount = snapshot?.units.reduce(0) {
            $0 + ($1.health > 0 && $1.garrisonedIn < 0 ? 1 : 0)
        } ?? 0
        let stock = snapshot?.resourceStock.map(String.init).joined(separator: "/") ?? "-"
        let population = snapshot?.units.filter(isFriendly).count ?? 0
        let cap = snapshot?.populationCap ?? 0
        let build = pendingBuildKind.map { " · \(buildingName($0)) pronta" } ?? ""
        let result = matchEndReason.map { $0 == "enemy_annihilated" ? " · VITTORIA" : " · PARTITA CONCLUSA" } ?? ""
        let title = "Diadochi RTS · \(modeTitle)\(result) · frame \(frame) · \(unitCount) unità · risorse \(stock) · pop \(population)/\(cap)\(build) · RMB azione"
        setTitle(title)
    }

    func setTitle(_ title: String) {
        title.withCString { mrts_frontend_set_title(frontend, $0) }
    }

    var modeTitle: String {
        switch options.mode {
        case .singlePlayer:
            return "Giocatore singolo"
        case .host:
            let status = session?.statusText ?? "host non disponibile"
            return "Host :\(options.port) · \(status)"
        case let .join(host):
            let status = session?.statusText ?? "client non disponibile"
            return "\(host):\(options.port) · \(status)"
        case let .relayHost(server, _):
            let status = session?.statusText ?? "relay non disponibile"
            return "Relay \(server):\(options.port) · \(status)"
        case let .relayJoin(server, roomCode):
            let status = session?.statusText ?? "relay non disponibile"
            return "Relay \(server):\(options.port) · stanza \(roomCode) · \(status)"
        }
    }

    func isFriendly(_ unit: MultiplayerUnitState) -> Bool {
        !unit.enemy && unit.faction == 0 && unit.health > 0 && unit.garrisonedIn < 0
    }

    func isFriendly(_ building: MultiplayerBuildingState) -> Bool {
        !building.enemy && building.faction == 0 && building.health > 0
    }
}

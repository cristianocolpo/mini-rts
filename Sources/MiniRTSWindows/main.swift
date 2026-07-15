import CWindowsFrontend
import Foundation
import MiniRTSCore

enum LaunchMode {
    case singlePlayer
    case host
    case join(String)
}

struct LaunchOptions {
    var mode: LaunchMode
    var port: UInt16

    static func parse(_ arguments: [String]) -> LaunchOptions? {
        var mode: LaunchMode = .singlePlayer
        var modeWasProvided = false
        var port: UInt16 = 7777
        var index = 1
        while index < arguments.count {
            switch arguments[index] {
            case "--single-player":
                guard !modeWasProvided else { return nil }
                mode = .singlePlayer
                modeWasProvided = true
                index += 1
            case "--host":
                guard !modeWasProvided else { return nil }
                mode = .host
                modeWasProvided = true
                index += 1
            case "--join":
                guard !modeWasProvided, index + 1 < arguments.count,
                      !arguments[index + 1].isEmpty else { return nil }
                mode = .join(arguments[index + 1])
                modeWasProvided = true
                index += 2
            case "--port":
                guard index + 1 < arguments.count,
                      let parsed = UInt16(arguments[index + 1]), parsed > 0 else { return nil }
                port = parsed
                index += 2
            default:
                return nil
            }
        }
        return LaunchOptions(mode: mode, port: port)
    }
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
    var matchEndReason: String?
    var lastTitleUpdate: TimeInterval = 0
    var lastSimulationUpdate = Date.timeIntervalSinceReferenceDate
    var snapshotSendAccumulator: TimeInterval = 0
    var finalStateWasSent = false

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
        snapshot = simulation?.makeSnapshot()
    }

    func run() {
        var input = MRTSFrontendInput()
        while mrts_frontend_poll(frontend, &input) != 0 {
            mrts_windows_audio_update(audio)
            updateGameState()
            handleInput(input)
            publishScene()
            refreshTitleIfNeeded()
            mrts_frontend_render(frontend)
        }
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
        snapshot = simulation.makeSnapshot()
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
        guard session?.role == .host, !finalStateWasSent, let snapshot else { return }
        finalStateWasSent = true
        session?.sendFinalState(snapshot, reason: reason)
    }

    func applyLatestSnapshot() {
        if let latest = session?.drainSnapshots().last {
            snapshot = latest
            selectedUnits.removeAll { index in
                !latest.units.indices.contains(index) || !isFriendly(latest.units[index])
            }
            if let selectedBuilding,
               !latest.buildings.indices.contains(selectedBuilding) ||
               !isFriendly(latest.buildings[selectedBuilding]) {
                self.selectedBuilding = nil
            }
        }
        if let matchEnd = session?.drainMatchEnds().last {
            matchEndReason = matchEnd.reason
            selectedUnits.removeAll()
            selectedBuilding = nil
            pendingBuildKind = nil
        }
    }

    func handleInput(_ input: MRTSFrontendInput) {
        guard matchEndReason == nil else { return }
        if input.leftPressed != 0 {
            selectObject(atX: input.worldX, z: input.worldZ, toggle: input.shiftDown != 0)
        }
        if input.rightPressed != 0 {
            sendContextCommand(toX: input.worldX, z: input.worldZ, attackMove: input.shiftDown != 0)
        }
        if input.stopPressed != 0 { sendUnitOrder("stop") }
        if input.holdPressed != 0 { sendUnitOrder("hold") }
        handleBuildingKeys(input)
    }

    func sendUnitOrder(_ kind: String) {
        guard !selectedUnits.isEmpty else { return }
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
            pendingBuildKind = nil
            return
        }
        if !toggle {
            selectedUnits.removeAll()
            selectedBuilding = nil
            pendingBuildKind = nil
        }
    }

    func selectUnit(_ index: Int, toggle: Bool) {
        selectedBuilding = nil
        pendingBuildKind = nil
        if toggle, let selectedIndex = selectedUnits.firstIndex(of: index) {
            selectedUnits.remove(at: selectedIndex)
        } else if toggle {
            selectedUnits.append(index)
        } else {
            selectedUnits = [index]
        }
    }

    func sendContextCommand(toX x: Float, z: Float, attackMove: Bool) {
        guard let snapshot, !selectedUnits.isEmpty else { return }
        if let pendingBuildKind, selectedUnits.contains(where: {
            snapshot.units.indices.contains($0) && snapshot.units[$0].kind == 0
        }) {
            submit(MultiplayerCommand(
                kind: "build", units: selectedUnits, x: x, z: z,
                unitKind: pendingBuildKind
            ))
            self.pendingBuildKind = nil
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
            submit(MultiplayerCommand(kind: "garrison", units: selectedUnits, building: building))
            return
        }
        submit(MultiplayerCommand(
            kind: attackMove ? "attackMove" : "move",
            units: selectedUnits,
            x: x,
            z: z
        ))
    }

    func handleBuildingKeys(_ input: MRTSFrontendInput) {
        if input.buildKindPressed >= 0, selectedUnitsContainWorker() {
            pendingBuildKind = Int(input.buildKindPressed)
        }
        if input.productionKindPressed >= 0 {
            let kind = input.shiftDown != 0 ? "unitUpgrade" : "produce"
            sendBuildingOrder(kind, unitKind: Int(input.productionKindPressed))
        }
        if input.upgradePressed != 0 { sendBuildingOrder("upgrade") }
        if input.cancelQueuePressed != 0 { sendBuildingOrder("cancelQueue") }
        if input.ejectPressed != 0 { sendBuildingOrder("eject") }
    }

    func sendBuildingOrder(_ kind: String, unitKind: Int = -1) {
        guard let selectedBuilding else { return }
        submit(MultiplayerCommand(
            kind: kind, unitKind: unitKind, building: selectedBuilding
        ))
    }

    func selectedUnitsContainWorker() -> Bool {
        guard let snapshot else { return false }
        return selectedUnits.contains {
            snapshot.units.indices.contains($0) && snapshot.units[$0].kind == 0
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

    func publishScene() {
        guard let snapshot else {
            mrts_frontend_set_scene(frontend, nil, 0, nil, 0, nil, 0)
            return
        }
        let selection = Set(selectedUnits)
        let units = snapshot.units.enumerated().map {
            unitVisual($0.element, selected: selection.contains($0.offset))
        }
        let buildings = snapshot.buildings.enumerated().map {
            buildingVisual($0.element, selected: $0.offset == selectedBuilding)
        }
        let resources = snapshot.resources.map(resourceVisual)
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

    func refreshTitleIfNeeded() {
        let now = Date.timeIntervalSinceReferenceDate
        guard now - lastTitleUpdate >= 0.25 else { return }
        lastTitleUpdate = now
        let frame = snapshot?.frame ?? 0
        let unitCount = snapshot?.units.count ?? 0
        let stock = snapshot?.resourceStock.map(String.init).joined(separator: "/") ?? "-"
        let population = snapshot?.units.filter(isFriendly).count ?? 0
        let cap = snapshot?.populationCap ?? 0
        let build = pendingBuildKind.map { " · costruzione F\($0 + 1) pronta" } ?? ""
        let result = matchEndReason.map { $0 == "enemy_annihilated" ? " · VITTORIA" : " · PARTITA CONCLUSA" } ?? ""
        let title = "Diadochi RTS · \(modeTitle)\(result) · frame \(frame) · \(unitCount) unità · risorse \(stock) · pop \(population)/\(cap)\(build) · RMB azione"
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
        }
    }

    func isFriendly(_ unit: MultiplayerUnitState) -> Bool {
        !unit.enemy && unit.faction == 0 && unit.health > 0 && unit.garrisonedIn < 0
    }

    func isFriendly(_ building: MultiplayerBuildingState) -> Bool {
        !building.enemy && building.faction == 0 && building.health > 0
    }
}

func nearestIndex(
    _ values: [MultiplayerUnitState], atX x: Float, z: Float, radius: Float,
    matches: (MultiplayerUnitState) -> Bool
) -> Int? {
    var result: Int?
    var bestDistance = radius * radius
    for (index, value) in values.enumerated() where matches(value) {
        let distance = squaredDistance(x, z, value.x, value.z)
        if distance < bestDistance {
            bestDistance = distance
            result = index
        }
    }
    return result
}

func nearestIndex(
    _ values: [MultiplayerBuildingState], atX x: Float, z: Float, radius: Float,
    matches: (MultiplayerBuildingState) -> Bool
) -> Int? {
    var result: Int?
    var bestDistance = radius * radius
    for (index, value) in values.enumerated() where matches(value) {
        let distance = squaredDistance(x, z, value.x, value.z)
        if distance < bestDistance {
            bestDistance = distance
            result = index
        }
    }
    return result
}

func nearestIndex(
    _ values: [MultiplayerResourceState], atX x: Float, z: Float, radius: Float,
    matches: (MultiplayerResourceState) -> Bool
) -> Int? {
    var result: Int?
    var bestDistance = radius * radius
    for (index, value) in values.enumerated() where matches(value) {
        let distance = squaredDistance(x, z, value.x, value.z)
        if distance < bestDistance {
            bestDistance = distance
            result = index
        }
    }
    return result
}

func squaredDistance(_ x0: Float, _ z0: Float, _ x1: Float, _ z1: Float) -> Float {
    let dx = x1 - x0
    let dz = z1 - z0
    return dx * dx + dz * dz
}

func unitVisual(_ unit: MultiplayerUnitState, selected: Bool) -> MRTSUnitVisual {
    var visual = MRTSUnitVisual()
    visual.x = unit.x
    visual.y = unit.y
    visual.z = unit.z
    visual.health = unit.health
    visual.kind = Int32(clamping: unit.kind)
    visual.faction = Int32(clamping: unit.faction)
    visual.selected = selected ? 1 : 0
    visual.enemy = unit.enemy ? 1 : 0
    return visual
}

func buildingVisual(_ building: MultiplayerBuildingState, selected: Bool) -> MRTSBuildingVisual {
    var visual = MRTSBuildingVisual()
    visual.x = building.x
    visual.y = building.y
    visual.z = building.z
    visual.health = building.health
    visual.constructionProgress = building.constructionProgress
    visual.rotationY = building.rotationY
    visual.kind = Int32(clamping: building.kind)
    visual.faction = Int32(clamping: building.faction)
    visual.level = Int32(clamping: building.level)
    visual.selected = selected ? 1 : 0
    visual.enemy = building.enemy ? 1 : 0
    return visual
}

func resourceVisual(_ resource: MultiplayerResourceState) -> MRTSResourceVisual {
    var visual = MRTSResourceVisual()
    visual.x = resource.x
    visual.y = resource.y
    visual.z = resource.z
    visual.amount = Int32(clamping: resource.amount)
    visual.kind = Int32(clamping: resource.kind)
    visual.style = Int32(clamping: resource.style)
    return visual
}

func printUsage() {
    print("Uso:")
    print("  MiniRTSWindows [--single-player]")
    print("  MiniRTSWindows --host [--port 7777]")
    print("  MiniRTSWindows --join HOST [--port 7777]")
    print("Mouse: selezione e ordini · F1-F11: costruisci · 1-4: produci · U/C/E: edificio")
    print("S: stop · H: mantieni posizione · ESC: esci")
}

func runWindowsGame() {
    guard let options = LaunchOptions.parse(CommandLine.arguments) else {
        printUsage()
        return
    }

    let session: MultiplayerSession?
    let simulation: GameSimulation?
    let initialTitle: String
    switch options.mode {
    case .singlePlayer:
        session = nil
        simulation = GameSimulation()
        initialTitle = "Diadochi RTS · Giocatore singolo"
    case .host:
        guard let host = MultiplayerSession.host(port: options.port) else {
            print("Impossibile ospitare la partita sulla porta \(options.port).")
            return
        }
        session = host
        simulation = GameSimulation()
        initialTitle = "Diadochi RTS · Host sulla porta \(options.port)"
    case let .join(host):
        guard let client = MultiplayerSession.client(host: host, port: options.port) else {
            print("Impossibile inizializzare il client per \(host):\(options.port).")
            return
        }
        session = client
        simulation = nil
        initialTitle = "Diadochi RTS · connessione a \(host):\(options.port)"
    }

    guard let frontend = initialTitle.withCString({ mrts_frontend_create(1280, 800, $0) }) else {
        session?.stop()
        print("Frontend Windows non disponibile su questa piattaforma.")
        return
    }
    let audio = mrts_windows_audio_create()
    defer {
        mrts_windows_audio_destroy(audio)
        session?.stop()
        mrts_frontend_destroy(frontend)
    }
    WindowsGameClient(
        frontend: frontend,
        audio: audio,
        options: options,
        session: session,
        simulation: simulation
    ).run()
}

runWindowsGame()

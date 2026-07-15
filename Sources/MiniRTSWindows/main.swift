import CWindowsFrontend
import Foundation
import MiniRTSCore

struct LaunchOptions {
    var host: String
    var port: UInt16

    static func parse(_ arguments: [String]) -> LaunchOptions? {
        var host: String?
        var port: UInt16 = 7777
        var index = 1
        while index < arguments.count {
            switch arguments[index] {
            case "--join":
                guard index + 1 < arguments.count else { return nil }
                host = arguments[index + 1]
                index += 2
            case "--port":
                guard index + 1 < arguments.count,
                      let parsed = UInt16(arguments[index + 1]) else { return nil }
                port = parsed
                index += 2
            default:
                return nil
            }
        }
        guard let host, !host.isEmpty else { return nil }
        return LaunchOptions(host: host, port: port)
    }
}

final class WindowsOnlineClient {
    let frontend: OpaquePointer
    let session: MultiplayerSession
    let options: LaunchOptions
    var snapshot: MultiplayerSnapshot?
    var selectedUnits: [Int] = []
    var selectedBuilding: Int?
    var pendingBuildKind: Int?
    var matchEndReason: String?
    var lastTitleUpdate: TimeInterval = 0

    init(frontend: OpaquePointer, session: MultiplayerSession, options: LaunchOptions) {
        self.frontend = frontend
        self.session = session
        self.options = options
    }

    func run() {
        var input = MRTSFrontendInput()
        while mrts_frontend_poll(frontend, &input) != 0 {
            applyLatestSnapshot()
            handleInput(input)
            publishScene()
            refreshTitleIfNeeded()
            mrts_frontend_render(frontend)
        }
    }

    func applyLatestSnapshot() {
        if let latest = session.drainSnapshots().last {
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
        if let matchEnd = session.drainMatchEnds().last {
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
        session.sendCommand(MultiplayerCommand(kind: kind, units: selectedUnits))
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
            session.sendCommand(MultiplayerCommand(
                kind: "build", units: selectedUnits, x: x, z: z,
                unitKind: pendingBuildKind
            ))
            self.pendingBuildKind = nil
            return
        }
        if let target = hitUnit(in: snapshot, atX: x, z: z, hostile: true) {
            session.sendCommand(MultiplayerCommand(kind: "attackUnit", units: selectedUnits, target: target))
            return
        }
        if selectedUnits.contains(where: { snapshot.units.indices.contains($0) && snapshot.units[$0].kind == 0 }),
           let target = hitResource(in: snapshot, atX: x, z: z) {
            session.sendCommand(MultiplayerCommand(kind: "gather", units: selectedUnits, target: target))
            return
        }
        if let building = hitFriendlyBuilding(in: snapshot, atX: x, z: z) {
            session.sendCommand(MultiplayerCommand(kind: "garrison", units: selectedUnits, building: building))
            return
        }
        session.sendCommand(MultiplayerCommand(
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
        session.sendCommand(MultiplayerCommand(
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
        let title = "Diadochi RTS · \(options.host):\(options.port) · \(session.statusText)\(result) · frame \(frame) · \(unitCount) unità · risorse \(stock) · pop \(population)/\(cap)\(build) · RMB azione"
        title.withCString { mrts_frontend_set_title(frontend, $0) }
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
    print("Uso: MiniRTSWindows --join HOST [--port 7777]")
    print("Mouse: selezione e ordini · F1-F11: costruisci · 1-4: produci · U/C/E: edificio")
    print("S: stop · H: mantieni posizione · ESC: esci")
}

func runWindowsClient() {
    guard let options = LaunchOptions.parse(CommandLine.arguments) else {
        printUsage()
        return
    }
    guard let session = MultiplayerSession.client(host: options.host, port: options.port) else {
        print("Impossibile inizializzare il client per \(options.host):\(options.port).")
        return
    }
    let initialTitle = "Diadochi RTS · connessione a \(options.host):\(options.port)"
    guard let frontend = initialTitle.withCString({ mrts_frontend_create(1280, 800, $0) }) else {
        session.stop()
        print("Frontend Windows non disponibile su questa piattaforma.")
        return
    }
    defer {
        session.stop()
        mrts_frontend_destroy(frontend)
    }
    WindowsOnlineClient(frontend: frontend, session: session, options: options).run()
}

runWindowsClient()

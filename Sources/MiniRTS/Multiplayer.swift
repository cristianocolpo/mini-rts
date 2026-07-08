import AppKit
import Foundation
import Network
import simd

enum MultiplayerRole {
    case host
    case client
}

struct MultiplayerCommand: Codable {
    var kind: String
    var units: [Int]
    var x: Float
    var z: Float
    var target: Int
    var unitKind: Int
    var building: Int
    var command: Int

    init(kind: String, units: [Int] = [], x: Float = 0, z: Float = 0, target: Int = -1, unitKind: Int = -1, building: Int = -1, command: Int = -1) {
        self.kind = kind
        self.units = units
        self.x = x
        self.z = z
        self.target = target
        self.unitKind = unitKind
        self.building = building
        self.command = command
    }
}

struct MultiplayerUnitState: Codable {
    var x: Float
    var y: Float
    var z: Float
    var kind: Int
    var health: Float
    var enemy: Bool
    var faction: Int
    var goal: Int
    var order: Int
    var attackMove: Bool
    var attackTarget: Int
    var holdPosition: Bool
    var patrolStart: Int
    var patrolEnd: Int
    var resourceTarget: Int
    var carrying: Int
    var carryingKind: Int
    var returningResource: Bool
    var garrisonedIn: Int
    var garrisonTarget: Int
}

struct MultiplayerBuildingState: Codable {
    var x: Float
    var y: Float
    var z: Float
    var kind: Int
    var level: Int
    var health: Float
    var enemy: Bool
    var faction: Int
    var garrison: [Int]
    var productionQueue: [Int]
    var productionTimer: Float
}

struct MultiplayerSnapshot: Codable {
    var frame: Int
    var units: [MultiplayerUnitState]
    var buildings: [MultiplayerBuildingState]
    var resourceAmounts: [Int]
    var resourceStock: [Int]
    var factionResourceStock: [[Int]]
    var factionPopulationCaps: [Int]
    var factionTeams: [Int]
    var unitUpgradeLevels: [Int]
    var populationCap: Int
}

struct MultiplayerEnvelope: Codable {
    var command: MultiplayerCommand?
    var snapshot: MultiplayerSnapshot?
}

final class MultiplayerSession {
    static let defaultPort: UInt16 = 7777

    let role: MultiplayerRole
    private let queue = DispatchQueue(label: "MiniRTS.Multiplayer")
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var listener: NWListener?
    private var server: NWConnection?
    private var clients: [NWConnection] = []
    private var buffers: [ObjectIdentifier: Data] = [:]
    private var pendingCommands: [MultiplayerCommand] = []
    private var pendingSnapshots: [MultiplayerSnapshot] = []
    private var status = "Online"

    var statusText: String {
        lock.lock()
        defer { lock.unlock() }
        return status
    }

    private init(role: MultiplayerRole) {
        self.role = role
    }

    static func host(port: UInt16 = defaultPort) -> MultiplayerSession? {
        guard let nwPort = NWEndpoint.Port(rawValue: port),
              let listener = try? NWListener(using: .tcp, on: nwPort) else {
            return nil
        }
        let session = MultiplayerSession(role: .host)
        session.listener = listener
        session.setStatus("Host online :\(port) - 0 client")
        listener.newConnectionHandler = { [weak session] connection in
            session?.addClient(connection, port: port)
        }
        listener.stateUpdateHandler = { [weak session] state in
            if case .failed = state { session?.setStatus("Host errore rete") }
        }
        listener.start(queue: session.queue)
        return session
    }

    static func client(host: String, port: UInt16 = defaultPort) -> MultiplayerSession? {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let session = MultiplayerSession(role: .client)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        session.server = connection
        session.setStatus("Client: connessione...")
        connection.stateUpdateHandler = { [weak session] state in
            switch state {
            case .ready:
                session?.setStatus("Client connesso")
            case .failed, .cancelled:
                session?.setStatus("Client disconnesso")
            default:
                break
            }
        }
        session.receive(on: connection)
        connection.start(queue: session.queue)
        return session
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.server?.cancel()
            for client in self.clients { client.cancel() }
            self.clients.removeAll()
        }
        setStatus("Offline")
    }

    func drainCommands() -> [MultiplayerCommand] {
        lock.lock()
        defer { lock.unlock() }
        let commands = pendingCommands
        pendingCommands.removeAll()
        return commands
    }

    func drainSnapshots() -> [MultiplayerSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        let snapshots = pendingSnapshots
        pendingSnapshots.removeAll()
        return snapshots
    }

    func sendCommand(_ command: MultiplayerCommand) {
        guard role == .client else { return }
        let envelope = MultiplayerEnvelope(command: command, snapshot: nil)
        queue.async { [weak self] in
            guard let self, let server = self.server else { return }
            self.send(envelope, to: server)
        }
    }

    func sendSnapshot(_ snapshot: MultiplayerSnapshot) {
        guard role == .host else { return }
        let envelope = MultiplayerEnvelope(command: nil, snapshot: snapshot)
        queue.async { [weak self] in
            guard let self else { return }
            for client in self.clients {
                self.send(envelope, to: client)
            }
        }
    }

    private func addClient(_ connection: NWConnection, port: UInt16) {
        clients.append(connection)
        setStatus("Host online :\(port) - \(clients.count) client")
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            if case .failed = state { self.removeClient(connection, port: port) }
            if case .cancelled = state { self.removeClient(connection, port: port) }
        }
        receive(on: connection)
        connection.start(queue: queue)
    }

    private func removeClient(_ connection: NWConnection, port: UInt16) {
        clients.removeAll { $0 === connection }
        buffers[ObjectIdentifier(connection)] = nil
        setStatus("Host online :\(port) - \(clients.count) client")
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1_000_000) { [weak self, weak connection] data, _, isComplete, error in
            guard let self, let connection else { return }
            if let data, !data.isEmpty {
                self.read(data, from: connection)
            }
            if error == nil && !isComplete {
                self.receive(on: connection)
            }
        }
    }

    private func read(_ data: Data, from connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        var buffer = buffers[key] ?? Data()
        buffer.append(data)
        let newline = Data([10])
        while let range = buffer.firstRange(of: newline) {
            let frame = Data(buffer[..<range.lowerBound])
            buffer.removeSubrange(..<range.upperBound)
            decode(frame)
        }
        buffers[key] = buffer
    }

    private func decode(_ frame: Data) {
        guard let envelope = try? decoder.decode(MultiplayerEnvelope.self, from: frame) else { return }
        lock.lock()
        if role == .host, let command = envelope.command {
            pendingCommands.append(command)
        }
        if role == .client, let snapshot = envelope.snapshot {
            pendingSnapshots.append(snapshot)
        }
        lock.unlock()
    }

    private func send(_ envelope: MultiplayerEnvelope, to connection: NWConnection) {
        guard var data = try? encoder.encode(envelope) else { return }
        data.append(10)
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func setStatus(_ text: String) {
        lock.lock()
        status = text
        lock.unlock()
    }
}

extension Renderer {
    var isNetworkClient: Bool { multiplayer?.role == .client }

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
            multiplayer?.sendCommand(MultiplayerCommand(kind: "gather", units: selectedWorkers(), target: resource))
            pendingCommand = -1
            clearBuildPreview()
            unitSummary?.needsDisplay = true
            return
        }
        if let index = hitBuilding(origin: ray.origin, direction: ray.direction, enemy: false) {
            if hasSelectedUnits() {
                multiplayer?.sendCommand(MultiplayerCommand(kind: "garrison", units: selectedNetworkUnits(), building: index))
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
        pendingCommand = -1
        clearBuildPreview()
        if let kind = buildKind(for: command) {
            multiplayer?.sendCommand(MultiplayerCommand(kind: "build", units: selectedWorkers(), x: target.x, z: target.z, unitKind: kind))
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
        multiplayer?.sendCommand(MultiplayerCommand(kind: kind, units: selectedNetworkUnits(), x: target.x, z: target.z))
        pendingCommand = -1
        clearBuildPreview()
        unitSummary?.needsDisplay = true
    }

    func sendUnitCommand(_ kind: String, target: Int) {
        multiplayer?.sendCommand(MultiplayerCommand(kind: kind, units: selectedNetworkUnits(), target: target))
        pendingCommand = -1
        clearBuildPreview()
        unitSummary?.needsDisplay = true
    }

    func processMultiplayerCommands() {
        guard multiplayer?.role == .host else { return }
        for command in multiplayer?.drainCommands() ?? [] {
            applyMultiplayerCommand(command)
        }
    }

    func applyMultiplayerCommand(_ command: MultiplayerCommand) {
        let point = SIMD3<Float>(command.x, 0, command.z)
        switch command.kind {
        case "move":
            withNetworkUnits(command.units) { setGroupPath(to: point) }
        case "attackMove":
            withNetworkUnits(command.units) { setGroupPath(to: point, attackMove: true) }
        case "patrol":
            withNetworkUnits(command.units) { setGroupPath(to: point, patrol: true) }
        case "attackUnit":
            guard units.indices.contains(command.target) else { return }
            withNetworkUnits(command.units) { setGroupPath(to: units[command.target].position, attackMove: true, attackTarget: command.target) }
        case "gather":
            withNetworkUnits(command.units) { _ = assignSelectedWorkers(to: command.target) }
        case "garrison":
            withNetworkUnits(command.units) { _ = garrisonSelectedUnits(in: command.building) }
        case "stop":
            withNetworkUnits(command.units) { stopSelectedUnits(hold: false) }
        case "hold":
            withNetworkUnits(command.units) { stopSelectedUnits(hold: true) }
        case "build":
            guard command.unitKind >= 0 else { return }
            withNetworkUnits(command.units) { placeBuilding(kind: command.unitKind, near: point) }
        case "produce":
            withNetworkBuilding(command.building) { produceUnit(kind: command.unitKind) }
        case "upgrade":
            withNetworkBuilding(command.building) { upgradeSelectedBuilding() }
        case "unitUpgrade":
            withNetworkBuilding(command.building) { upgradeUnit(kind: command.unitKind) }
        case "cancelQueue":
            withNetworkBuilding(command.building) { cancelSelectedBuildingQueue() }
        case "eject":
            withNetworkBuilding(command.building) { ejectSelectedBuildingGarrison() }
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
        guard buildings.indices.contains(index), !buildings[index].enemy else { return }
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
        guard multiplayer?.role == .host else { return }
        multiplayerSnapshotTimer += dt
        guard multiplayerSnapshotTimer >= 0.10 else { return }
        multiplayerSnapshotTimer = 0
        multiplayer?.sendSnapshot(makeMultiplayerSnapshot())
    }

    func makeMultiplayerSnapshot() -> MultiplayerSnapshot {
        MultiplayerSnapshot(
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
                    garrisonTarget: unit.garrisonTarget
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
                    productionTimer: building.productionTimer
                )
            },
            resourceAmounts: resourceNodes.map(\.amount),
            resourceStock: resourceStock,
            factionResourceStock: factionResourceStock,
            factionPopulationCaps: factionPopulationCaps,
            factionTeams: factionTeams,
            unitUpgradeLevels: unitUpgradeLevels,
            populationCap: populationCap
        )
    }

    func applyPendingMultiplayerSnapshots() -> Bool {
        guard let snapshot = multiplayer?.drainSnapshots().last else { return false }
        applyMultiplayerSnapshot(snapshot)
        return true
    }

    func applyMultiplayerSnapshot(_ snapshot: MultiplayerSnapshot) {
        let selectedUnits = Set(units.indices.filter { units[$0].selected })
        let selectedBuilding = selectedBuildingIndex()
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
            return unit
        }
        buildings = snapshot.buildings.enumerated().map { index, state in
            var building = Building(position: SIMD3<Float>(state.x, state.y, state.z), kind: state.kind)
            building.level = state.level
            building.selected = (selectedBuilding.map { $0 == index } ?? false) && !state.enemy && state.health > 0
            building.health = state.health
            building.enemy = state.enemy
            building.faction = state.faction
            building.garrison = state.garrison
            building.productionQueue = state.productionQueue
            building.productionTimer = state.productionTimer
            return building
        }
        for i in resourceNodes.indices where i < snapshot.resourceAmounts.count {
            resourceNodes[i].amount = snapshot.resourceAmounts[i]
        }
        for i in resourceStock.indices where i < snapshot.resourceStock.count {
            resourceStock[i] = snapshot.resourceStock[i]
        }
        factionResourceStock = snapshot.factionResourceStock
        factionPopulationCaps = snapshot.factionPopulationCaps
        factionTeams = snapshot.factionTeams
        for i in unitUpgradeLevels.indices where i < snapshot.unitUpgradeLevels.count {
            unitUpgradeLevels[i] = snapshot.unitUpgradeLevels[i]
        }
        populationCap = snapshot.populationCap
        frameIndex = max(frameIndex, snapshot.frame)
        refreshBlockedCells()
    }
}

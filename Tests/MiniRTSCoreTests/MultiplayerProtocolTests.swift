import Foundation
import CSharedUI
import MiniRTSCore

#if os(Windows)
import WinSDK
import ucrt
#elseif canImport(Darwin)
import Darwin
#else
import Glibc
#endif

var failures = 0

func check(_ label: String, _ condition: Bool) {
    guard !condition else { return }
    failures += 1
    print("FAIL: \(label)")
}

func eq<T: Equatable>(_ got: T, _ expected: T, _ label: String) {
    guard got != expected else { return }
    failures += 1
    print("FAIL \(label): got \(got), expected \(expected)")
}

func squaredDistance(_ lhs: SIMD3<Float>, _ rhs: SIMD3<Float>) -> Float {
    let dx = lhs.x - rhs.x
    let dz = lhs.z - rhs.z
    return dx * dx + dz * dz
}

func testSharedUILayoutMatchesReferenceCanvas() {
    let resources = mrts_ui_game_resource_bar(900, 900)
    eq(resources.x, 14, "resource bar x")
    eq(resources.y, 14, "resource bar y")
    eq(resources.width, 674, "resource bar width")
    eq(resources.height, 54, "resource bar height")

    let minimap = mrts_ui_game_minimap(900, 900)
    eq(minimap.x, 702, "minimap x")
    eq(minimap.y, 14, "minimap y")
    eq(minimap.width, 184, "minimap width")

    let panel = mrts_ui_game_bottom_panel(900, 900)
    eq(panel.x, 14, "bottom panel x")
    eq(panel.y, 666, "bottom panel y")
    eq(panel.width, 872, "bottom panel width")
    eq(panel.height, 220, "bottom panel height")

    let firstAction = mrts_ui_game_action_button(900, 900, 0)
    let lastAction = mrts_ui_game_action_button(900, 900, 15)
    check("HUD actions start inside bottom panel", firstAction.x >= panel.x && firstAction.y >= panel.y)
    check(
        "HUD actions end inside bottom panel",
        lastAction.x + lastAction.width <= panel.x + panel.width &&
            lastAction.y + lastAction.height <= panel.y + panel.height
    )

    let trade = mrts_ui_diplomacy_execute_trade()
    eq(trade.x, 232, "shared diplomacy trade x")
    eq(trade.y, 414, "shared diplomacy trade y")
    eq(trade.width, 238, "shared diplomacy trade width")
    eq(trade.height, 36, "shared diplomacy trade height")
}

func testProtocolConstants() {
    eq(MultiplayerProtocol.version, 1, "protocol version")
    eq(MultiplayerProtocol.maxPayloadBytes, 1_000_000, "payload limit")
    eq(MultiplayerProtocol.maxSnapshotUnits, 720, "snapshot unit limit")
    eq(MultiplayerProtocol.maxSnapshotBuildings, 240, "snapshot building limit")
    eq(MultiplayerProtocol.maxSnapshotResources, 256, "snapshot resource limit")
    eq(MultiplayerProtocol.mapGridSize, GameRules.gridSize, "visibility grid size")
    eq(MultiplayerProtocol.maxMapCells, GameRules.cellCount, "visibility cell limit")
}

func testCommandInitializerKeepsLegacyDefaults() {
    let command = MultiplayerCommand(kind: "move")

    eq(command.units, [], "default units")
    eq(command.x, 0, "default x")
    eq(command.z, 0, "default z")
    eq(command.endX, 0, "default endX")
    eq(command.endZ, 0, "default endZ")
    eq(command.target, -1, "default target")
    eq(command.unitKind, -1, "default unit kind")
    eq(command.building, -1, "default building")
    eq(command.command, -1, "default command")
    check("default command is valid", command.isValid)
}

func testCommandValidationRejectsMalformedValues() {
    var command = MultiplayerCommand(kind: "  ")
    eq(command.validationError, .emptyCommandKind, "empty command kind")

    command = MultiplayerCommand(kind: "move", units: [-1])
    eq(command.validationError, .invalidUnitID(-1), "negative unit ID")

    command = MultiplayerCommand(kind: "move", x: .infinity)
    eq(command.validationError, .nonFiniteCoordinate("x"), "non-finite coordinate")

    command = MultiplayerCommand(kind: "attack", target: -2)
    eq(
        command.validationError,
        .invalidCommandValue(field: "target", value: -2),
        "index below sentinel"
    )
}

func testHandshakeFactoriesCarryVersionAndSequence() {
    let hello = MultiplayerHello(clientName: "Windows player")
    let helloEnvelope = MultiplayerEnvelope.makeHello(hello, sequence: 3)
    eq(helloEnvelope.protocolVersion, 1, "hello protocol version")
    eq(helloEnvelope.sequence, 3, "hello sequence")
    eq(helloEnvelope.hello, hello, "hello payload")
    check("hello envelope is valid", helloEnvelope.isValid)

    let welcome = MultiplayerWelcome(playerID: 2)
    let welcomeEnvelope = MultiplayerEnvelope.makeWelcome(welcome, sequence: 4)
    eq(welcomeEnvelope.welcome, welcome, "welcome payload")
    check("welcome envelope is valid", welcomeEnvelope.isValid)

    let rejection = MultiplayerRejection(reason: "Versione non supportata")
    let rejectionEnvelope = MultiplayerEnvelope.makeRejection(rejection, sequence: 5)
    eq(rejectionEnvelope.rejection, rejection, "rejection payload")
    check("rejection envelope is valid", rejectionEnvelope.isValid)

    let matchEnd = MultiplayerMatchEnd(reason: "enemy_annihilated", finalFrame: 120)
    let matchEndEnvelope = MultiplayerEnvelope.makeMatchEnd(matchEnd, sequence: 6)
    eq(matchEndEnvelope.matchEnd, matchEnd, "match end payload")
    check("match end envelope is valid", matchEndEnvelope.isValid)
}

func testEnvelopeRequiresCurrentVersionAndOnePayload() {
    let empty = MultiplayerEnvelope(sequence: 1)
    eq(empty.validationError, .invalidEnvelopePayloadCount(0), "empty envelope")

    let mixed = MultiplayerEnvelope(
        sequence: 2,
        hello: MultiplayerHello(clientName: "player"),
        command: MultiplayerCommand(kind: "move")
    )
    eq(mixed.validationError, .invalidEnvelopePayloadCount(2), "mixed envelope")

    let old = MultiplayerEnvelope(
        protocolVersion: 0,
        sequence: 3,
        hello: MultiplayerHello(protocolVersion: 0, clientName: "player")
    )
    eq(old.validationError, .unsupportedVersion(0), "unsupported envelope version")
}

func testSnapshotValidationRejectsUnsafeState() {
    var snapshot = emptySnapshot(frame: 1)
    snapshot.resources = [MultiplayerResourceState(x: 0, y: 0, z: 0, amount: 1, kind: 99, style: 0)]
    eq(snapshot.validationError, .invalidSnapshotValue("resource.kind"), "invalid resource kind")

    snapshot.resources = [MultiplayerResourceState(x: .greatestFiniteMagnitude, y: 0, z: 0, amount: 1, kind: 0, style: 0)]
    eq(snapshot.validationError, .invalidSnapshotValue("resource.position"), "out-of-map position")

    snapshot.resources = []
    snapshot.buildings = [MultiplayerBuildingState(
        x: 0, y: 0, z: 0, kind: 0, level: 1, health: .greatestFiniteMagnitude,
        enemy: false, faction: 0, garrison: [], productionQueue: [],
        productionTimer: 0, constructionProgress: 1, rotationY: 0,
        constructionGroup: -1
    )]
    eq(snapshot.validationError, .invalidSnapshotValue("building.state"), "unsafe building health")

    snapshot = emptySnapshot(frame: 1)
    snapshot.units = [MultiplayerUnitState(
        x: 0, y: 0, z: 0, kind: 0, health: 1, enemy: false, faction: 0,
        goal: -1, order: 0, attackMove: false, attackTarget: -1,
        holdPosition: false, patrolStart: -1, patrolEnd: -1,
        resourceTarget: -1, carrying: 0, carryingKind: -1,
        returningResource: false, garrisonedIn: -1, garrisonTarget: -1,
        constructionTarget: -1, facing: .greatestFiniteMagnitude
    )]
    eq(snapshot.validationError, .invalidSnapshotValue("unit.facing"), "unsafe unit facing")

    snapshot = emptySnapshot(frame: 1)
    snapshot.visibilityViewerFaction = 0
    eq(snapshot.validationError, .invalidSnapshotValue("visibility.empty"), "empty visibility metadata")

    snapshot = emptySnapshot(frame: 1)
    snapshot.visibilityViewerFaction = 0
    snapshot.visibilityWidth = GameRules.gridSize - 1
    snapshot.visibilityHeight = GameRules.gridSize
    snapshot.visibility = [MultiplayerProtocol.visibilityUnseen]
    eq(snapshot.validationError, .invalidSnapshotValue("visibility.dimensions"), "visibility dimensions")

    snapshot = emptySnapshot(frame: 1)
    snapshot.visibilityViewerFaction = 0
    snapshot.visibilityWidth = GameRules.gridSize
    snapshot.visibilityHeight = GameRules.gridSize
    snapshot.visibility = [MultiplayerProtocol.visibilityUnseen]
    eq(snapshot.validationError, .invalidSnapshotValue("visibility.count"), "visibility cell count")

    snapshot.visibility = Array(
        repeating: MultiplayerProtocol.visibilityUnseen,
        count: GameRules.cellCount
    )
    snapshot.visibility[0] = MultiplayerProtocol.visibilityVisible + 1
    eq(snapshot.validationError, .invalidSnapshotValue("visibility.value"), "visibility state value")

    snapshot.visibility[0] = MultiplayerProtocol.visibilityVisible
    snapshot.visibilityViewerFaction = MultiplayerProtocol.maxSnapshotFactions
    eq(snapshot.validationError, .invalidSnapshotValue("visibility.viewerFaction"), "visibility viewer")

    snapshot = emptySnapshot(frame: 1)
    snapshot.factionRelations = [[GameDiplomaticStatus.allied.rawValue, 9]]
    eq(snapshot.validationError, .invalidSnapshotValue("factionRelations"), "diplomacy relation value")

    let longName = String(repeating: "x", count: MultiplayerProtocol.maxClientNameBytes + 1)
    let envelope = MultiplayerEnvelope.makeHello(MultiplayerHello(clientName: longName))
    eq(
        envelope.validationError,
        .stringTooLong(field: "clientName", count: longName.utf8.count),
        "oversized client name"
    )
}

func testSnapshotEnvelopeRoundTripsEveryStateField() {
    let unit = MultiplayerUnitState(
        x: 1, y: 2, z: 3, kind: 3, health: 0.75, enemy: true, faction: 2,
        goal: 9, order: 10, attackMove: true, attackTarget: 0,
        holdPosition: true, patrolStart: 12, patrolEnd: 13,
        resourceTarget: 0, carrying: 15, carryingKind: 1,
        returningResource: true, garrisonedIn: 0, garrisonTarget: 0,
        constructionTarget: 0, workBuilding: 0, facing: 1.25,
        workAnimation: GameUnitWorkAnimation.farm.rawValue,
        visualAnimation: GameUnitVisualAnimation.farm.rawValue
    )
    let building = MultiplayerBuildingState(
        x: 20, y: 21, z: 22, kind: 3, level: 4, health: 0.5,
        enemy: false, faction: 1, garrison: [0], productionQueue: [3],
        productionTimer: 1.25, constructionProgress: 0.8, rotationY: 0.4,
        constructionGroup: 7
    )
    let resource = MultiplayerResourceState(
        x: 23, y: 24, z: 25, amount: 420, kind: 2, style: 1
    )
    var visibility = Array(
        repeating: MultiplayerProtocol.visibilityExplored,
        count: GameRules.cellCount
    )
    visibility[0] = MultiplayerProtocol.visibilityVisible
    let snapshot = MultiplayerSnapshot(
        frame: 42,
        units: [unit],
        buildings: [building],
        continuousProductionKinds: [2],
        resourceAmounts: [100, 200],
        resourceStock: [10, 20, 30, 40],
        factionResourceStock: [[1, 2], [3, 4]],
        factionPopulationCaps: [100, 120],
        factionTeams: [0, 1],
        factionRelations: [[0, 2], [2, 0]],
        unitUpgradeLevels: [1, 2, 3, 1],
        populationCap: 200,
        resources: [resource],
        visibilityViewerFaction: 2,
        visibilityWidth: GameRules.gridSize,
        visibilityHeight: GameRules.gridSize,
        visibility: visibility
    )
    let envelope = MultiplayerEnvelope.makeSnapshot(snapshot, sequence: 99)

    do {
        let data = try JSONEncoder().encode(envelope)
        check("snapshot stays within payload limit", data.count < MultiplayerProtocol.maxPayloadBytes)
        let decoded = try JSONDecoder().decode(MultiplayerEnvelope.self, from: data)
        eq(decoded, envelope, "snapshot JSON round-trip")
        check("decoded snapshot envelope is valid", decoded.isValid)

        var legacyObject = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(emptySnapshot(frame: 7))
        ) as? [String: Any] ?? [:]
        legacyObject.removeValue(forKey: "visibilityViewerFaction")
        legacyObject.removeValue(forKey: "visibilityWidth")
        legacyObject.removeValue(forKey: "visibilityHeight")
        legacyObject.removeValue(forKey: "visibility")
        legacyObject.removeValue(forKey: "factionRelations")
        legacyObject.removeValue(forKey: "continuousProductionKinds")
        let legacyData = try JSONSerialization.data(withJSONObject: legacyObject)
        let legacySnapshot = try JSONDecoder().decode(MultiplayerSnapshot.self, from: legacyData)
        eq(legacySnapshot.visibilityViewerFaction, -1, "legacy snapshot viewer default")
        eq(legacySnapshot.visibility, [], "legacy snapshot visibility default")
        eq(legacySnapshot.factionRelations, [], "legacy snapshot diplomacy default")
        eq(legacySnapshot.continuousProductionKinds, [], "legacy continuous production default")

        var legacyUnitObject = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(unit)
        ) as? [String: Any] ?? [:]
        legacyUnitObject.removeValue(forKey: "workBuilding")
        legacyUnitObject.removeValue(forKey: "facing")
        legacyUnitObject.removeValue(forKey: "workAnimation")
        legacyUnitObject.removeValue(forKey: "visualAnimation")
        let legacyUnitData = try JSONSerialization.data(withJSONObject: legacyUnitObject)
        let legacyUnit = try JSONDecoder().decode(MultiplayerUnitState.self, from: legacyUnitData)
        eq(legacyUnit.workBuilding, nil, "legacy unit work-building default")
        eq(legacyUnit.facing, nil, "legacy unit facing default")
        eq(legacyUnit.workAnimation, nil, "legacy unit animation default")
        eq(legacyUnit.visualAnimation, nil, "legacy unit visual animation default")
    } catch {
        failures += 1
        print("FAIL snapshot JSON round-trip: \(error)")
    }
}

func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
    let deadline = Date.timeIntervalSinceReferenceDate + timeout
    repeat {
        if condition() { return true }
        Thread.sleep(forTimeInterval: 0.01)
    } while Date.timeIntervalSinceReferenceDate < deadline
    return condition()
}

func emptySnapshot(frame: Int) -> MultiplayerSnapshot {
    MultiplayerSnapshot(
        frame: frame,
        units: [],
        buildings: [],
        resourceAmounts: [],
        resourceStock: [],
        factionResourceStock: [],
        factionPopulationCaps: [],
        factionTeams: [],
        unitUpgradeLevels: [],
        populationCap: 0
    )
}

func maximumSnapshot(frame: Int) -> MultiplayerSnapshot {
    let unit = MultiplayerUnitState(
        x: 1, y: 0, z: 2, kind: 1, health: 1, enemy: false, faction: 0,
        goal: -1, order: 0, attackMove: false, attackTarget: -1,
        holdPosition: false, patrolStart: -1, patrolEnd: -1,
        resourceTarget: -1, carrying: 0, carryingKind: -1,
        returningResource: false, garrisonedIn: -1, garrisonTarget: -1,
        constructionTarget: -1, workBuilding: 0, facing: 1.5,
        workAnimation: GameUnitWorkAnimation.woodcut.rawValue,
        visualAnimation: GameUnitVisualAnimation.woodcut.rawValue
    )
    let building = MultiplayerBuildingState(
        x: 3, y: 0, z: 4, kind: 0, level: 1, health: 1,
        enemy: false, faction: 0, garrison: [], productionQueue: [],
        productionTimer: 0, constructionProgress: 1, rotationY: 0,
        constructionGroup: -1
    )
    let resource = MultiplayerResourceState(
        x: 5, y: 0, z: 6, amount: 420, kind: 1, style: 0
    )
    return MultiplayerSnapshot(
        frame: frame,
        units: Array(repeating: unit, count: MultiplayerProtocol.maxSnapshotUnits),
        buildings: Array(repeating: building, count: MultiplayerProtocol.maxSnapshotBuildings),
        resourceAmounts: [], resourceStock: [], factionResourceStock: [],
        factionPopulationCaps: [], factionTeams: [], unitUpgradeLevels: [],
        populationCap: 0,
        resources: Array(repeating: resource, count: MultiplayerProtocol.maxSnapshotResources),
        visibilityViewerFaction: 0,
        visibilityWidth: GameRules.gridSize,
        visibilityHeight: GameRules.gridSize,
        visibility: Array(
            repeating: MultiplayerProtocol.visibilityVisible,
            count: GameRules.cellCount
        )
    )
}

func testENetLoopback() {
    let port: UInt16 = 37_779
    guard let host = MultiplayerSession.host(port: port) else {
        check("ENet loopback host starts", false)
        return
    }
    defer { host.stop() }
    guard let client = MultiplayerSession.client(host: "127.0.0.1", port: port) else {
        check("ENet loopback client starts", false)
        return
    }
    defer { client.stop() }

    check("ENet handshake completes", waitUntil(timeout: 2) {
        client.statusText.contains("connesso")
    })

    let sentCommand = MultiplayerCommand(kind: "move", units: [0], x: 4, z: 7)
    client.sendCommand(sentCommand)
    var receivedCommand: MultiplayerCommand?
    check("reliable command reaches host", waitUntil(timeout: 2) {
        receivedCommand = host.drainCommands().last ?? receivedCommand
        return receivedCommand != nil
    })
    eq(receivedCommand, sentCommand, "reliable command payload")

    host.sendSnapshot(emptySnapshot(frame: 123))
    var receivedSnapshot: MultiplayerSnapshot?
    check("sequenced snapshot reaches client", waitUntil(timeout: 2) {
        receivedSnapshot = client.drainSnapshots().last ?? receivedSnapshot
        return receivedSnapshot != nil
    })
    eq(receivedSnapshot?.frame, 123, "snapshot frame")

    host.sendSnapshot(maximumSnapshot(frame: 456))
    check("fragmented snapshot reaches client", waitUntil(timeout: 5) {
        receivedSnapshot = client.drainSnapshots().last ?? receivedSnapshot
        return receivedSnapshot?.frame == 456
    })
    eq(receivedSnapshot?.units.count, MultiplayerProtocol.maxSnapshotUnits, "fragmented unit count")

    host.sendFinalSnapshot(maximumSnapshot(frame: 789))
    check("reliable final snapshot reaches client", waitUntil(timeout: 5) {
        receivedSnapshot = client.drainSnapshots().last ?? receivedSnapshot
        return receivedSnapshot?.frame == 789
    })

    host.sendFinalState(maximumSnapshot(frame: 900), reason: "enemy_annihilated")
    var receivedMatchEnd: MultiplayerMatchEnd?
    var exposedMatchEndBeforeFinalSnapshot = false
    check("ordered final state reaches client", waitUntil(timeout: 5) {
        receivedSnapshot = client.drainSnapshots().last ?? receivedSnapshot
        receivedMatchEnd = client.drainMatchEnds().last ?? receivedMatchEnd
        if receivedMatchEnd != nil && receivedSnapshot?.frame != 900 {
            exposedMatchEndBeforeFinalSnapshot = true
        }
        return receivedSnapshot?.frame == 900 && receivedMatchEnd != nil
    })
    check("match end waits for final snapshot", !exposedMatchEndBeforeFinalSnapshot)
    eq(receivedMatchEnd?.finalFrame, 900, "match end final frame")
}

func testRelayPacketRoundTrip() {
    let payload = Data("relay-payload".utf8)
    let packet = RelayPacket(kind: .toClient, peerID: 42, payload: payload)
    guard let encoded = packet.encoded else {
        check("relay packet encodes", false)
        return
    }
    eq(RelayPacket(data: encoded), packet, "relay packet round-trips")
    check("relay packet rejects truncated data", RelayPacket(data: encoded.dropLast()) == nil)
    check("relay room code normalizes", RelayProtocol.normalizedRoomCode(" abcd23 ") == "ABCD23")
    check("relay room code validates alphabet", RelayProtocol.isValidRoomCode("TEST2345"))
    check("relay room code rejects ambiguous characters", !RelayProtocol.isValidRoomCode("ROOM1234"))
    let generated = RelayProtocol.makeRoomCode()
    check("relay generates a valid room code", RelayProtocol.isValidRoomCode(generated))
}

func testENetRelayLoopback() {
    var relay: RelayServer?
    var selectedPort: UInt16?
    for candidate in UInt16(37_830)...UInt16(37_850) {
        if let server = RelayServer(port: candidate, maximumRooms: 4) {
            relay = server
            selectedPort = candidate
            break
        }
    }
    guard let relay, let selectedPort else {
        check("relay loopback finds a free UDP port", false)
        return
    }
    defer { relay.stopImmediately() }

    guard let host = MultiplayerSession.relayHost(
        server: "127.0.0.1",
        port: selectedPort,
        roomCode: "TEST2345"
    ) else {
        check("relay host starts", false)
        return
    }
    defer { host.stopImmediately() }
    check("relay host registers room", waitUntil(timeout: 2) {
        host.activeRoomCode == "TEST2345"
    })

    guard let client = MultiplayerSession.relayClient(
        server: "127.0.0.1",
        port: selectedPort,
        roomCode: "TEST2345"
    ) else {
        check("relay client starts", false)
        return
    }
    defer { client.stopImmediately() }
    check("relay application handshake completes", waitUntil(timeout: 2) {
        client.statusText.contains("connesso") || client.statusText.contains("Client Internet")
    })

    let sentCommand = MultiplayerCommand(kind: "move", units: [0], x: 8, z: 9)
    client.sendCommand(sentCommand)
    var receivedCommand: MultiplayerCommand?
    check("relay forwards reliable command", waitUntil(timeout: 2) {
        receivedCommand = host.drainCommands().last ?? receivedCommand
        return receivedCommand != nil
    })
    eq(receivedCommand, sentCommand, "relay command payload")

    host.sendSnapshot(maximumSnapshot(frame: 654))
    var receivedSnapshot: MultiplayerSnapshot?
    check("relay forwards fragmented snapshot", waitUntil(timeout: 5) {
        receivedSnapshot = client.drainSnapshots().last ?? receivedSnapshot
        return receivedSnapshot?.frame == 654
    })
    eq(receivedSnapshot?.units.count, MultiplayerProtocol.maxSnapshotUnits, "relay snapshot payload")

    guard let rejected = MultiplayerSession.relayClient(
        server: "127.0.0.1",
        port: selectedPort,
        roomCode: "WRNG2345"
    ) else {
        check("unknown-room relay client starts transport", false)
        return
    }
    defer { rejected.stopImmediately() }
    check("relay rejects an unknown room", waitUntil(timeout: 2) {
        rejected.statusText.contains("rifiutato")
    })

    host.stopImmediately()
    check("relay closes clients when the room host leaves", waitUntil(timeout: 2) {
        client.statusText.contains("disconnesso")
    })
}

func testImmediateStopReleasesHostPort() {
    var firstHost: MultiplayerSession?
    var selectedPort: UInt16?
    for candidate in UInt16(37_800)...UInt16(37_820) {
        if let host = MultiplayerSession.host(port: candidate) {
            firstHost = host
            selectedPort = candidate
            break
        }
    }
    guard let firstHost, let selectedPort else {
        check("immediate-stop test finds a free UDP port", false)
        return
    }

    firstHost.stopImmediately()
    guard let secondHost = MultiplayerSession.host(port: selectedPort) else {
        check("immediate stop releases the UDP port", false)
        return
    }
    check("host can immediately bind the same UDP port", true)
    secondHost.stopImmediately()
}

func testMaximumSnapshotFitsPayload() {
    var snapshot = maximumSnapshot(frame: 1)
    snapshot.units[0].order = -10_001
    check("worker sentinel order is valid", snapshot.isValid)
    do {
        let envelope = MultiplayerEnvelope.makeSnapshot(snapshot, sequence: 1)
        let data = try JSONEncoder().encode(envelope)
        check("maximum snapshot is valid", envelope.isValid)
        check("maximum snapshot fits payload", data.count < MultiplayerProtocol.maxPayloadBytes)
        print("Maximum snapshot JSON: \(data.count) bytes")
    } catch {
        failures += 1
        print("FAIL maximum snapshot encoding: \(error)")
    }
}

func testSharedWorldIsDeterministic() {
    let first = GameWorldBuilder.makeWorld(initialUnitCount: 5)
    let second = GameWorldBuilder.makeWorld(initialUnitCount: 5)

    eq(first.terrainHeights, second.terrainHeights, "deterministic terrain heights")
    eq(first.terrainWater, second.terrainWater, "deterministic terrain water")
    eq(first.terrainObstacles, second.terrainObstacles, "deterministic terrain obstacles")
    eq(first.blockedCells, second.blockedCells, "deterministic blocked cells")
    eq(first.terrainHeights.count, GameRules.cellCount, "shared terrain cell count")
    eq(first.buildings.count, 3, "shared initial building count")
    eq(first.resources.count, 11, "shared resource node count")
    eq(first.units.filter { $0.faction == GameRules.playerFaction }.count, 5, "shared player unit count")
    eq(first.units.filter(\.enemy).count, GameRules.enemyCount, "shared enemy unit count")
    check("shared units start outside blocked cells", first.units.allSatisfy {
        !first.blockedCells.contains(GameWorldBuilder.cell(for: $0.position))
    })
}

func testSharedBFSFlowAvoidsBlockedCells() {
    let gridSize = 5
    let start = GamePathing.index(x: 0, z: 2, gridSize: gridSize)
    let goal = GamePathing.index(x: 4, z: 2, gridSize: gridSize)
    let wall = Set((0..<4).map { GamePathing.index(x: 2, z: $0, gridSize: gridSize) })
    let flow = GamePathing.makeFlow(goals: [goal], blocked: wall, gridSize: gridSize)
    var current = start
    var visited: Set<Int> = [current]

    while current != goal, let next = GamePathing.nextFlowCell(
        from: current,
        goal: goal,
        flow: flow,
        blocked: wall,
        reserved: [],
        gridSize: gridSize
    ) {
        check("BFS avoids blocked cell", !wall.contains(next))
        check("BFS does not loop", visited.insert(next).inserted)
        current = next
    }
    eq(current, goal, "BFS reaches goal around wall")
}

func testSharedSimulationMovesDeterministically() {
    let first = GameSimulation(initialUnitCount: 1)
    let second = GameSimulation(initialUnitCount: 1)
    first.enemyAIEnabled = false
    second.enemyAIEnabled = false
    let target = GameWorldBuilder.cellCenter(GameWorldBuilder.index(x: 34, z: 34))
    let command = MultiplayerCommand(kind: "move", units: [0], x: target.x, z: target.z)
    let initial = first.units[0].position

    first.apply(command)
    second.apply(command)
    for _ in 0..<240 {
        first.step()
        second.step()
    }

    check("shared simulation advances its frame", first.frame == 240)
    check("shared simulation moves an ordered unit", first.units[0].position != initial)
    eq(first.makeSnapshot(), second.makeSnapshot(), "deterministic simulation snapshot")
    check("authoritative simulation snapshot is valid", first.makeSnapshot().isValid)
    eq(
        first.resourceStock,
        first.factionResourceStock[GameRules.playerFaction],
        "player resource stock invariant"
    )
    eq(
        first.populationCap,
        first.factionPopulationCaps[GameRules.playerFaction],
        "player population cap invariant"
    )
}

func testSnapshotCarriesObservableUnitAnimation() {
    let simulation = GameSimulation(initialUnitCount: 1)
    eq(
        simulation.makeSnapshot().units[0].visualAnimation,
        GameUnitVisualAnimation.idle.rawValue,
        "idle unit publishes idle animation"
    )

    var movingWorld = GameWorldBuilder.makeWorld(initialUnitCount: 1)
    movingWorld.units[0].goal = GameWorldBuilder.index(x: 34, z: 34)
    let moving = GameSimulation(initialWorld: movingWorld)
    eq(
        moving.makeSnapshot().units[0].visualAnimation,
        GameUnitVisualAnimation.move.rawValue,
        "ordered unit publishes movement animation"
    )

    var attackingWorld = movingWorld
    attackingWorld.units[0].cooldown = GameRules.attackCooldown
    let attacking = GameSimulation(initialWorld: attackingWorld)
    eq(
        attacking.makeSnapshot().units[0].visualAnimation,
        GameUnitVisualAnimation.attack.rawValue,
        "combat cooldown publishes attack animation"
    )

    var workingWorld = attackingWorld
    workingWorld.units[0].workAnimation = GameUnitWorkAnimation.farm.rawValue
    let working = GameSimulation(initialWorld: workingWorld)
    eq(
        working.makeSnapshot().units[0].visualAnimation,
        GameUnitVisualAnimation.farm.rawValue,
        "worker activity publishes its observable animation"
    )
}

func testViewerSnapshotVisibilityIsDeterministicAndRedacted() {
    let first = GameSimulation(initialUnitCount: 2)
    let second = GameSimulation(initialUnitCount: 2)
    first.enemyAIEnabled = false
    second.enemyAIEnabled = false

    let firstViewer = first.makeSnapshot(forViewer: GameRules.playerFaction)
    let secondViewer = second.makeSnapshot(forViewer: GameRules.playerFaction)
    let authority = first.makeSnapshot()

    eq(firstViewer, secondViewer, "deterministic viewer snapshot")
    eq(firstViewer.visibilityViewerFaction, GameRules.playerFaction, "viewer faction")
    eq(firstViewer.visibilityWidth, GameRules.gridSize, "visibility width")
    eq(firstViewer.visibilityHeight, GameRules.gridSize, "visibility height")
    eq(firstViewer.visibility.count, GameRules.cellCount, "visibility grid cell count")
    check("visibility contains visible terrain", firstViewer.visibility.contains(
        MultiplayerProtocol.visibilityVisible
    ))
    check("visibility contains unseen terrain", firstViewer.visibility.contains(
        MultiplayerProtocol.visibilityUnseen
    ))
    check("viewer snapshot is valid", firstViewer.isValid)
    eq(authority.visibility, [], "authority snapshot omits viewer visibility")
    eq(
        firstViewer.units.count,
        MultiplayerProtocol.maxSnapshotUnits,
        "viewer snapshot pads unit IDs"
    )
    eq(
        firstViewer.buildings.count,
        MultiplayerProtocol.maxSnapshotBuildings,
        "viewer snapshot pads building IDs"
    )
    eq(firstViewer.resourceStock, authority.factionResourceStock[0], "viewer receives own stock")
    eq(firstViewer.populationCap, authority.factionPopulationCaps[0], "viewer receives own cap")
    check("other faction stocks are hidden", firstViewer.factionResourceStock.indices.allSatisfy {
        $0 == GameRules.playerFaction || firstViewer.factionResourceStock[$0].allSatisfy { $0 == 0 }
    })
    check("other faction caps are hidden", firstViewer.factionPopulationCaps.indices.allSatisfy {
        $0 == GameRules.playerFaction || firstViewer.factionPopulationCaps[$0] == 0
    })

    if let hostile = authority.units.firstIndex(where: {
        $0.faction != GameRules.playerFaction && $0.health > 0
    }) {
        check("authority retains hidden hostile unit", authority.units[hostile].health > 0)
        eq(firstViewer.units[hostile].health, 0, "hidden hostile unit is redacted")
        eq(firstViewer.units[hostile].x, 0, "hidden hostile position is redacted")
        eq(
            firstViewer.units[hostile],
            firstViewer.units[MultiplayerProtocol.maxSnapshotUnits - 1],
            "hidden hostile slot matches an unused unit slot"
        )
    } else {
        check("world contains a hostile unit", false)
    }
    check("explored resource remains in viewer snapshot", firstViewer.resources[0].amount > 0)
    eq(firstViewer.resources[1].amount, 0, "unseen resource is redacted")

    var seeded = authority
    let enemyBuildingPosition = GameWorldBuilder.cellCenter(
        GameWorldBuilder.index(x: 180, z: 180)
    )
    seeded.buildings.append(MultiplayerBuildingState(
        x: enemyBuildingPosition.x, y: enemyBuildingPosition.y, z: enemyBuildingPosition.z,
        kind: 0, level: 1, health: 1, enemy: true, faction: 1,
        garrison: [], productionQueue: [], productionTimer: 0,
        constructionProgress: 1, rotationY: 0, constructionGroup: -1
    ))
    let seededReplica = GameSimulation(initialUnitCount: 0)
    seededReplica.applySnapshot(seeded)
    let buildingViewer = seededReplica.makeSnapshot(forViewer: GameRules.playerFaction)
    let enemyBuilding = seeded.buildings.count - 1
    eq(
        buildingViewer.buildings.count,
        MultiplayerProtocol.maxSnapshotBuildings,
        "viewer snapshot fixes the building slot count"
    )
    eq(buildingViewer.buildings[enemyBuilding].health, 0, "hidden hostile building is redacted")
    eq(
        buildingViewer.buildings[enemyBuilding],
        buildingViewer.buildings[MultiplayerProtocol.maxSnapshotBuildings - 1],
        "hidden hostile building matches an unused slot"
    )

    do {
        let payload = try JSONEncoder().encode(
            MultiplayerEnvelope.makeSnapshot(firstViewer, sequence: 1)
        )
        check("padded viewer snapshot fits payload", payload.count < MultiplayerProtocol.maxPayloadBytes)
    } catch {
        failures += 1
        print("FAIL padded viewer snapshot encoding: \(error)")
    }
}

func testSharedPrivacyFilterMatchesAuthorityViewerSnapshot() {
    let simulation = GameSimulation(initialUnitCount: 2)
    simulation.enemyAIEnabled = false
    let authority = simulation.makeSnapshot()
    let visibility = MultiplayerSnapshotPrivacy.updatedVisibility(
        [],
        from: authority,
        forViewer: GameRules.playerFaction
    )
    var knownResourceAmounts: [Int] = []
    let filtered = MultiplayerSnapshotPrivacy.redactedSnapshot(
        authority,
        visibility: visibility,
        knownResourceAmounts: &knownResourceAmounts,
        forViewer: GameRules.playerFaction
    )

    eq(
        filtered,
        simulation.makeSnapshot(forViewer: GameRules.playerFaction),
        "shared privacy filter matches the simulation viewer snapshot"
    )
}

func testVisibleHostileIntentAndGarrisonStayPrivate() {
    var world = GameWorldBuilder.makeWorld(initialUnitCount: 1)
    let hostileBuilding = world.buildings.count
    let hostileGarrison = 1
    let visibleHostile = 2
    let position = world.units[0].position
    world.buildings.append(GameBuilding(
        position: position, kind: 1, enemy: true, faction: 1,
        garrison: [hostileGarrison]
    ))
    world.buildingCells = GameWorldBuilder.makeBuildingCells(world.buildings)
    world.blockedCells.formUnion(world.buildingCells)

    world.units[hostileGarrison].position = position
    world.units[hostileGarrison].kind = 3
    world.units[hostileGarrison].health = 0.6
    world.units[hostileGarrison].garrisonedIn = hostileBuilding

    world.units[visibleHostile].position = position
    world.units[visibleHostile].goal = GameWorldBuilder.index(x: 40, z: 40)
    world.units[visibleHostile].order = 91
    world.units[visibleHostile].attackMove = true
    world.units[visibleHostile].attackTarget = 0
    world.units[visibleHostile].holdPosition = true
    world.units[visibleHostile].patrolStart = GameWorldBuilder.index(x: 41, z: 40)
    world.units[visibleHostile].patrolEnd = GameWorldBuilder.index(x: 42, z: 40)
    world.units[visibleHostile].resourceTarget = 0
    world.units[visibleHostile].carrying = 12
    world.units[visibleHostile].carryingKind = GameRules.wood
    world.units[visibleHostile].returningResource = true
    world.units[visibleHostile].garrisonTarget = 0
    world.units[visibleHostile].constructionTarget = 0
    world.units[visibleHostile].cooldown = GameRules.attackCooldown

    let simulation = GameSimulation(initialWorld: world)
    simulation.enemyAIEnabled = false
    let authority = simulation.makeSnapshot()
    let viewer = simulation.makeSnapshot(forViewer: GameRules.playerFaction)
    let visible = viewer.units[visibleHostile]

    check("visible hostile unit keeps public health", visible.health > 0)
    eq(visible.kind, authority.units[visibleHostile].kind, "visible hostile keeps its kind")
    eq(visible.x, authority.units[visibleHostile].x, "visible hostile keeps its position")
    eq(visible.goal, -1, "visible hostile goal is private")
    eq(visible.order, 0, "visible hostile order is private")
    check("visible hostile attack mode is private", !visible.attackMove)
    eq(visible.attackTarget, -1, "visible hostile target is private")
    check("visible hostile hold order is private", !visible.holdPosition)
    eq(visible.patrolStart, -1, "visible hostile patrol start is private")
    eq(visible.patrolEnd, -1, "visible hostile patrol end is private")
    eq(visible.resourceTarget, -1, "visible hostile resource target is private")
    eq(visible.carrying, 0, "visible hostile carried amount is private")
    eq(visible.carryingKind, -1, "visible hostile carried kind is private")
    check("visible hostile return state is private", !visible.returningResource)
    eq(visible.garrisonTarget, -1, "visible hostile garrison target is private")
    eq(visible.constructionTarget, -1, "visible hostile construction target is private")
    eq(
        visible.visualAnimation,
        GameUnitVisualAnimation.attack.rawValue,
        "visible hostile keeps its observable animation"
    )

    eq(
        viewer.units[hostileGarrison],
        viewer.units[MultiplayerProtocol.maxSnapshotUnits - 1],
        "hostile garrison unit matches an unused slot"
    )
    eq(viewer.buildings[hostileBuilding].garrison, [], "hostile garrison composition is private")

    let enemyViewer = simulation.makeSnapshot(forViewer: 1)
    eq(enemyViewer.resourceStock, authority.factionResourceStock[1], "nonzero viewer gets own stock")
    eq(enemyViewer.populationCap, authority.factionPopulationCaps[1], "nonzero viewer gets own cap")
    check("nonzero viewer hides other stocks", enemyViewer.factionResourceStock.indices.allSatisfy {
        $0 == 1 || enemyViewer.factionResourceStock[$0].allSatisfy { $0 == 0 }
    })
    check("nonzero viewer hides other caps", enemyViewer.factionPopulationCaps.indices.allSatisfy {
        $0 == 1 || enemyViewer.factionPopulationCaps[$0] == 0
    })

    let replica = GameSimulation(initialUnitCount: 0)
    replica.applySnapshot(enemyViewer)
    eq(replica.resourceStock, authority.factionResourceStock[1], "replica keeps viewer stock")
    eq(replica.factionResourceStock[1], replica.resourceStock, "replica assigns stock to viewer faction")
    eq(replica.factionResourceStock[0], [0, 0, 0, 0], "replica does not relabel stock as player zero")
}

func testVisibilityPreservesExploredCellsBetweenTicks() {
    let simulation = GameSimulation(initialUnitCount: 1)
    simulation.enemyAIEnabled = false
    let firstCell = GameWorldBuilder.index(x: 45, z: 35)
    let secondCell = GameWorldBuilder.index(x: 65, z: 35)
    check("first visibility waypoint is open", !simulation.blockedCells.contains(firstCell))
    check("second visibility waypoint is open", !simulation.blockedCells.contains(secondCell))

    let firstTarget = GameWorldBuilder.cellCenter(firstCell)
    simulation.apply(MultiplayerCommand(
        kind: "move", units: [0], x: firstTarget.x, z: firstTarget.z
    ))
    for _ in 0..<1_500 where GameWorldBuilder.cell(for: simulation.units[0].position) != firstCell {
        simulation.step()
    }
    eq(GameWorldBuilder.cell(for: simulation.units[0].position), firstCell, "unit reaches reveal point")
    eq(
        simulation.visibilityState(at: firstCell),
        MultiplayerProtocol.visibilityVisible,
        "unit reveals its current cell"
    )

    let secondTarget = GameWorldBuilder.cellCenter(secondCell)
    simulation.apply(MultiplayerCommand(
        kind: "move", units: [0], x: secondTarget.x, z: secondTarget.z
    ))
    for _ in 0..<900 where GameWorldBuilder.cell(for: simulation.units[0].position) != secondCell {
        simulation.step()
    }
    eq(GameWorldBuilder.cell(for: simulation.units[0].position), secondCell, "unit reaches second point")
    eq(
        simulation.visibilityState(at: firstCell),
        MultiplayerProtocol.visibilityExplored,
        "previously visible cell remains explored"
    )
}

func testExploredResourceAmountStaysAtLastKnownValue() {
    let observerCell = GameWorldBuilder.index(x: 50, z: 96)
    let retreatCell = GameWorldBuilder.index(x: 30, z: 96)
    let resourceCell = GameWorldBuilder.index(x: 60, z: 96)
    let resource = GameResourceNode(
        position: GameWorldBuilder.cellCenter(resourceCell),
        amount: 120,
        kind: GameRules.food,
        style: 0
    )
    let resources = [resource]
    let resourceCells = GameWorldBuilder.makeResourceCells(resources)
    let world = GameWorld(
        terrainHeights: Array(repeating: 0, count: GameRules.cellCount),
        terrainWater: Array(repeating: false, count: GameRules.cellCount),
        terrainObstacles: Array(repeating: 0, count: GameRules.cellCount),
        obstacleCells: [],
        buildingCells: [],
        resourceCells: resourceCells,
        blockedCells: Set(resourceCells),
        buildings: [],
        resources: resources,
        units: [
            GameUnit(position: GameWorldBuilder.cellCenter(observerCell)),
            GameUnit(
                position: resource.position,
                kind: GameRules.workerKind,
                enemy: true,
                faction: 1,
                resourceTarget: 0,
                harvestTimer: 2
            )
        ]
    )
    let simulation = GameSimulation(initialWorld: world)
    simulation.enemyAIEnabled = false

    let firstViewer = simulation.makeSnapshot(forViewer: GameRules.playerFaction)
    eq(firstViewer.resources[0].amount, 120, "visible resource starts with its live amount")

    let retreat = GameWorldBuilder.cellCenter(retreatCell)
    simulation.apply(MultiplayerCommand(
        kind: "move", units: [0], x: retreat.x, z: retreat.z
    ))
    for _ in 0..<240 { simulation.step() }

    let authority = simulation.makeSnapshot()
    let exploredViewer = simulation.makeSnapshot(forViewer: GameRules.playerFaction)
    check("hidden enemy gathering changes authority", authority.resources[0].amount < 120)
    eq(
        exploredViewer.visibility[resourceCell],
        MultiplayerProtocol.visibilityExplored,
        "resource cell becomes explored"
    )
    eq(
        exploredViewer.resources[0].amount,
        120,
        "explored resource keeps its last observed amount"
    )
    eq(
        exploredViewer.resourceAmounts[0],
        120,
        "legacy resource amount also keeps its last observed value"
    )

    let replica = GameSimulation(initialUnitCount: 0)
    replica.applySnapshot(exploredViewer)
    let forwardedViewer = replica.makeSnapshot(forViewer: GameRules.playerFaction)
    eq(
        forwardedViewer.resources[0].amount,
        120,
        "replica preserves an explored resource's authoritative last-known amount"
    )

    let returnPoint = GameWorldBuilder.cellCenter(observerCell)
    simulation.apply(MultiplayerCommand(
        kind: "move", units: [0], x: returnPoint.x, z: returnPoint.z
    ))
    for _ in 0..<240 { simulation.step() }
    let visibleAgain = simulation.makeSnapshot(forViewer: GameRules.playerFaction)
    eq(
        visibleAgain.resources[0].amount,
        authority.resources[0].amount,
        "visible resource refreshes to its current amount"
    )
}

func testReplicaAppliesAuthoritativeVisibility() {
    let authoritative = GameSimulation(initialUnitCount: 2)
    authoritative.enemyAIEnabled = false
    let snapshot = authoritative.makeSnapshot(forViewer: GameRules.playerFaction)
    let replica = GameSimulation(initialUnitCount: 0)

    replica.applySnapshot(snapshot)
    let before = replica.visibility
    replica.step()
    replica.step(dt: 1)

    eq(replica.visibilityViewerFaction, GameRules.playerFaction, "replica visibility viewer")
    eq(replica.visibility, snapshot.visibility, "replica applies visibility grid")
    eq(replica.visibility, before, "replica does not advance visibility")
}

func testSimulationReplicaDoesNotAdvance() {
    let authoritative = GameSimulation(initialUnitCount: 2)
    authoritative.enemyAIEnabled = false
    for _ in 0..<30 { authoritative.step() }
    let snapshot = authoritative.makeSnapshot()
    let replica = GameSimulation(initialUnitCount: 0)

    replica.applySnapshot(snapshot)
    let before = replica.makeSnapshot()
    replica.apply(MultiplayerCommand(kind: "move", units: [0], x: 20, z: 20))
    replica.step()
    replica.step(dt: 1)

    check("snapshot-backed simulation is marked as replica", replica.isReplica)
    eq(replica.makeSnapshot(), before, "replica ignores commands and time")
}

func testSimulationGatheringLoop() {
    let simulation = GameSimulation(initialUnitCount: 1)
    simulation.enemyAIEnabled = false
    let initialAmount = simulation.resourceNodes[0].amount
    simulation.apply(MultiplayerCommand(kind: "gather", units: [0], target: 0))

    for _ in 0..<1_800 where simulation.resourceStock[GameRules.food] == 0 {
        simulation.step()
    }

    check("worker completes a gather-and-return loop", simulation.resourceStock[GameRules.food] > 0)
    check("gathering removes resources from the node", simulation.resourceNodes[0].amount < initialAmount)
    eq(
        simulation.resourceStock,
        simulation.factionResourceStock[GameRules.playerFaction],
        "gathering preserves player stock invariant"
    )
    check("gathering snapshot remains valid", simulation.makeSnapshot().isValid)
}

func testWorkersUseNearbyDepotForResourceDelivery() {
    var world = GameWorldBuilder.makeWorld(initialUnitCount: 1)
    let resource = world.resources[0]
    let depotX = resource.position.x < GameRules.terrainHalf - 12
        ? resource.position.x + 8 : resource.position.x - 8
    let depot = GameBuilding(
        position: SIMD3<Float>(depotX, resource.position.y, resource.position.z),
        kind: GameRules.depotKind
    )
    world.buildings.append(depot)
    world.buildingCells = GameWorldBuilder.makeBuildingCells(world.buildings)
    world.blockedCells = Set(world.obstacleCells)
    world.blockedCells.formUnion(world.buildingCells)
    world.blockedCells.formUnion(world.resourceCells)
    world.units[0].position = resource.position + SIMD3<Float>(0, 0, 4)
    world.units[0].carrying = 10
    world.units[0].carryingKind = resource.kind

    let simulation = GameSimulation(initialUnitCount: 1, initialWorld: world)
    simulation.enemyAIEnabled = false
    simulation.apply(MultiplayerCommand(kind: "gather", units: [0], target: 0))
    simulation.step()

    let goalPosition = GameWorldBuilder.cellCenter(simulation.units[0].goal)
    let basePosition = world.buildings.first { $0.kind == 0 }?.position ?? .zero
    check(
        "loaded worker targets the nearby depot",
        squaredDistance(goalPosition, depot.position) < squaredDistance(goalPosition, basePosition)
    )
    for _ in 0..<900 where simulation.resourceStock[resource.kind] == 0 { simulation.step() }
    eq(simulation.resourceStock[resource.kind], 12, "depot receives delivery and applies its bonus")
}

func testFoodBuildingWorkerAssignmentProducesIncome() {
    let workerCell = GameWorldBuilder.index(x: 50, z: 96)
    let fieldCell = GameWorldBuilder.index(x: 60, z: 96)
    let enemyCell = GameWorldBuilder.index(x: 170, z: 170)
    let buildings = [GameBuilding(
        position: GameWorldBuilder.cellCenter(fieldCell),
        kind: GameRules.fieldKind
    )]
    let buildingCells = GameWorldBuilder.makeBuildingCells(buildings)
    let world = GameWorld(
        terrainHeights: Array(repeating: 0, count: GameRules.cellCount),
        terrainWater: Array(repeating: false, count: GameRules.cellCount),
        terrainObstacles: Array(repeating: 0, count: GameRules.cellCount),
        obstacleCells: [],
        buildingCells: buildingCells,
        resourceCells: [],
        blockedCells: Set(buildingCells),
        buildings: buildings,
        resources: [],
        units: [
            GameUnit(position: GameWorldBuilder.cellCenter(workerCell)),
            GameUnit(
                position: GameWorldBuilder.cellCenter(enemyCell),
                kind: GameRules.workerKind,
                enemy: true,
                faction: 1
            )
        ]
    )
    let simulation = GameSimulation(initialWorld: world)
    simulation.enemyAIEnabled = false
    simulation.apply(MultiplayerCommand(
        kind: "assignFood",
        units: [0],
        building: 0
    ))

    for _ in 0..<600 where simulation.resourceStock[GameRules.food] == 0 {
        simulation.step()
    }

    eq(simulation.units[0].workBuilding, 0, "worker remains assigned after reaching the field")
    eq(simulation.units[0].goal, -1, "assigned worker becomes stationary at the field")
    check("assigned field worker produces food", simulation.resourceStock[GameRules.food] > 0)

    let retreat = GameWorldBuilder.cellCenter(GameWorldBuilder.index(x: 40, z: 96))
    simulation.apply(MultiplayerCommand(kind: "move", units: [0], x: retreat.x, z: retreat.z))
    simulation.step()
    eq(simulation.units[0].workBuilding, -1, "new order clears the food-building assignment")
}

func testDestroyedFoodBuildingReleasesAssignedWorkers() {
    let workerCell = GameWorldBuilder.index(x: 20, z: 20)
    let fieldCell = GameWorldBuilder.index(x: 60, z: 96)
    let attackerCell = GameWorldBuilder.index(x: 64, z: 96)
    let buildings = [GameBuilding(
        position: GameWorldBuilder.cellCenter(fieldCell),
        kind: GameRules.fieldKind
    )]
    let buildingCells = GameWorldBuilder.makeBuildingCells(buildings)
    let world = GameWorld(
        terrainHeights: Array(repeating: 0, count: GameRules.cellCount),
        terrainWater: Array(repeating: false, count: GameRules.cellCount),
        terrainObstacles: Array(repeating: 0, count: GameRules.cellCount),
        obstacleCells: [],
        buildingCells: buildingCells,
        resourceCells: [],
        blockedCells: Set(buildingCells),
        buildings: buildings,
        resources: [],
        units: [
            GameUnit(
                position: GameWorldBuilder.cellCenter(workerCell),
                workBuilding: 0,
                workAnimation: GameUnitWorkAnimation.farm.rawValue
            ),
            GameUnit(
                position: GameWorldBuilder.cellCenter(attackerCell),
                kind: 1,
                enemy: true,
                faction: 1
            )
        ]
    )
    let simulation = GameSimulation(initialWorld: world)
    simulation.enemyAIEnabled = false

    for _ in 0..<1_200 where simulation.buildings[0].health > 0 {
        simulation.step()
    }

    eq(simulation.buildings[0].health, 0, "enemy destroys the assigned food building")
    eq(simulation.units[0].workBuilding, -1, "destroyed food building releases its worker")
    eq(
        simulation.units[0].workAnimation,
        GameUnitWorkAnimation.none.rawValue,
        "released worker stops its work animation"
    )
}

func testLargeFormationCompletesSharedFlow() {
    let playerCount = 50
    let simulation = GameSimulation(initialUnitCount: playerCount)
    simulation.enemyAIEnabled = false
    let selected = Array(0..<playerCount)
    let targetCell = GameWorldBuilder.index(x: 50, z: 50)
    let target = GameWorldBuilder.cellCenter(targetCell)
    check("large formation target is open", !simulation.blockedCells.contains(targetCell))

    simulation.apply(MultiplayerCommand(
        kind: "move", units: selected, x: target.x, z: target.z
    ))
    for _ in 0..<3_600 where selected.contains(where: { simulation.units[$0].goal >= 0 }) {
        simulation.step()
    }

    check("large formation completes every shared-flow order", selected.allSatisfy {
        simulation.units[$0].goal < 0 && simulation.units[$0].path.isEmpty
    })
    let finalCells = Set(selected.map {
        GameWorldBuilder.cell(for: simulation.units[$0].position)
    })
    eq(finalCells.count, playerCount, "large formation keeps distinct final cells")
}

func goalConflictSimulation(patrol: Bool = false, construction: Bool = false) -> GameSimulation {
    var world = GameWorldBuilder.makeWorld(initialUnitCount: 0)
    let firstGoal = GameWorldBuilder.index(x: 60, z: 60)
    let secondGoal = GameWorldBuilder.index(x: 61, z: 60)
    let firstStart = GameWorldBuilder.index(x: 55, z: 60)
    let secondStart = GameWorldBuilder.index(x: 56, z: 60)
    var first = GameUnit(
        position: GameWorldBuilder.cellCenter(secondGoal),
        goal: firstGoal, order: 77
    )
    var second = GameUnit(
        position: GameWorldBuilder.cellCenter(secondStart),
        goal: secondGoal, order: 77
    )
    if patrol {
        first.patrolStart = firstStart
        first.patrolEnd = firstGoal
        second.patrolStart = secondStart
        second.patrolEnd = secondGoal
    }
    if construction {
        first.constructionTarget = 0
        second.constructionTarget = 0
    }
    world.units = [first, second]
    let simulation = GameSimulation(initialWorld: world)
    simulation.enemyAIEnabled = false
    return simulation
}

func testGoalSwappingOnlyAppliesToCompatibleFormations() {
    let firstGoal = GameWorldBuilder.index(x: 60, z: 60)
    let secondGoal = GameWorldBuilder.index(x: 61, z: 60)

    let formation = goalConflictSimulation()
    formation.step()
    eq(formation.units[1].goal, firstGoal, "formation units can exchange compatible goals")

    let patrol = goalConflictSimulation(patrol: true)
    patrol.step()
    eq(patrol.units[1].goal, secondGoal, "patrol keeps its own endpoint")
    check("patrol leaves a foreign zero-cost goal", !patrol.units[0].path.isEmpty)

    let construction = goalConflictSimulation(construction: true)
    construction.step()
    eq(construction.units[1].goal, secondGoal, "builder keeps its assigned approach goal")
    check("builder leaves a foreign zero-cost goal", !construction.units[0].path.isEmpty)
}

func testBuilderEscapesNewBuildingFootprint() {
    let simulation = GameSimulation(
        initialUnitCount: 1,
        startingResourceStock: [100, 100, 0, 0]
    )
    simulation.enemyAIEnabled = false
    let worker = 0
    let requested = simulation.units[worker].position
    let firstBuilding = simulation.buildings.count

    simulation.apply(MultiplayerCommand(
        kind: "build", units: [worker], x: requested.x, z: requested.z,
        unitKind: GameRules.fieldKind
    ))
    simulation.step()

    check("building is placed over its selected builder", simulation.buildings.count == firstBuilding + 1)
    guard simulation.buildings.indices.contains(firstBuilding) else { return }
    let footprint = Set(GameWorldBuilder.buildingFootprintCells(
        kind: simulation.buildings[firstBuilding].kind,
        center: GameWorldBuilder.cell(for: simulation.buildings[firstBuilding].position),
        yaw: simulation.buildings[firstBuilding].rotationY
    ))
    check("builder starts inside the new footprint", footprint.contains(
        GameWorldBuilder.cell(for: simulation.units[worker].position)
    ))

    for _ in 0..<1_800 where simulation.buildings[firstBuilding].constructionProgress < 1 {
        simulation.step()
    }

    check("builder escapes and completes the overlapped building",
          simulation.buildings[firstBuilding].constructionProgress >= 1)
    check("builder finishes outside the completed footprint", !footprint.contains(
        GameWorldBuilder.cell(for: simulation.units[worker].position)
    ))
}

func testInvalidBuildingSiteIsRejectedWithoutRelocation() {
    let simulation = GameSimulation(
        initialUnitCount: 1,
        startingResourceStock: [500, 500, 500, 500]
    )
    simulation.enemyAIEnabled = false
    let initialBuildings = simulation.buildings.count
    let initialResources = simulation.resourceStock
    guard let occupied = simulation.buildings.first(where: { $0.health > 0 }) else {
        check("world contains an occupied building site", false)
        return
    }

    simulation.apply(MultiplayerCommand(
        kind: "build", units: [0], x: occupied.position.x, z: occupied.position.z,
        unitKind: GameRules.fieldKind
    ))
    simulation.step()

    eq(simulation.buildings.count, initialBuildings, "invalid building site is not relocated")
    eq(simulation.resourceStock, initialResources, "rejected building site costs no resources")
}

func testWallLineReassignsBuildersUntilComplete() {
    let simulation = GameSimulation(
        initialUnitCount: 2,
        startingResourceStock: [0, 500, 100, 0]
    )
    simulation.enemyAIEnabled = false
    let workers = [0, 1]
    let start = GameWorldBuilder.cellCenter(GameWorldBuilder.index(x: 2, z: 2))
    let end = GameWorldBuilder.cellCenter(GameWorldBuilder.index(x: 30, z: 2))
    let firstBuilding = simulation.buildings.count

    simulation.apply(MultiplayerCommand(
        kind: "buildLine", units: workers,
        x: start.x, z: start.z, endX: end.x, endZ: end.z,
        unitKind: GameRules.palisadeKind
    ))
    simulation.step()

    let wall = Array(firstBuilding..<simulation.buildings.count)
    check("wall regression creates a long construction group", wall.count >= 5)
    let footprint = Set(wall.flatMap {
        GameWorldBuilder.buildingFootprintCells(
            kind: simulation.buildings[$0].kind,
            center: GameWorldBuilder.cell(for: simulation.buildings[$0].position),
            yaw: simulation.buildings[$0].rotationY
        )
    })
    check("wall starts over at least one selected builder", workers.contains {
        footprint.contains(GameWorldBuilder.cell(for: simulation.units[$0].position))
    })

    for _ in 0..<3_600 where wall.contains(where: {
        simulation.buildings[$0].constructionProgress < 1
    }) {
        simulation.step()
    }

    check("few builders complete every wall segment", wall.allSatisfy {
        simulation.buildings[$0].constructionProgress >= 1
    })
    check("wall builders are released after the group completes", workers.allSatisfy {
        simulation.units[$0].constructionTarget < 0
    })
}

func testEnemyAIResumesAbandonedSiteWithoutCrossingCompletedSegment() {
    var world = GameWorldBuilder.makeWorld(initialUnitCount: 0)
    let completedPosition = GameWorldBuilder.cellCenter(GameWorldBuilder.index(x: 180, z: 180))
    let targetPosition = GameWorldBuilder.cellCenter(GameWorldBuilder.index(x: 180, z: 188))
    let group = 77
    world.buildings.append(GameBuilding(
        position: completedPosition, kind: GameRules.palisadeKind,
        enemy: true, faction: 1, constructionProgress: 1,
        rotationY: 0, constructionGroup: group
    ))
    let completed = world.buildings.count - 1
    world.buildings.append(GameBuilding(
        position: targetPosition, kind: GameRules.palisadeKind, health: 0.1,
        enemy: true, faction: 1, constructionProgress: 0,
        rotationY: 0, constructionGroup: group
    ))
    let abandoned = world.buildings.count - 1
    world.buildingCells = GameWorldBuilder.makeBuildingCells(world.buildings)
    world.blockedCells.formUnion(world.buildingCells)
    world.units = [
        GameUnit(position: GameWorldBuilder.cellCenter(GameWorldBuilder.index(x: 50, z: 30))),
        GameUnit(
            position: GameWorldBuilder.cellCenter(GameWorldBuilder.index(x: 180, z: 179)),
            enemy: true, faction: 1
        )
    ]

    let simulation = GameSimulation(aiDifficulty: .moltoDifficile, initialWorld: world)
    let worker = 1
    for _ in 0..<120 where simulation.units[worker].constructionTarget != abandoned {
        simulation.step()
    }
    eq(
        simulation.units[worker].constructionTarget,
        abandoned,
        "AI assigns an idle worker to an abandoned incomplete site"
    )

    let completedFootprint = Set(GameWorldBuilder.buildingFootprintCells(
        kind: simulation.buildings[completed].kind,
        center: GameWorldBuilder.cell(for: simulation.buildings[completed].position),
        yaw: simulation.buildings[completed].rotationY
    ))
    check("escape path does not unlock a completed segment", simulation.units[worker].path.allSatisfy {
        !completedFootprint.contains(GameWorldBuilder.cell(for: $0))
    })

    for _ in 0..<3_600 where simulation.buildings[abandoned].constructionProgress < 1 {
        simulation.step()
    }
    check(
        "reassigned AI worker completes the abandoned site",
        simulation.buildings[abandoned].constructionProgress >= 1
    )
}

func testEnemyAIConstructsProducesAndTargetsBuildingsDeterministically() {
    let first = GameSimulation(initialUnitCount: 0, aiDifficulty: .moltoDifficile)
    let second = GameSimulation(initialUnitCount: 0, aiDifficulty: .moltoDifficile)
    let factions = Set(first.units.map(\.faction)).filter {
        $0 != GameRules.playerFaction
    }.sorted()
    let startingResources = first.factionResourceStock

    for _ in 0..<60 {
        first.step()
        second.step()
    }

    for faction in factions {
        let workers = first.units.filter {
            $0.health > 0 && $0.faction == faction && $0.kind == GameRules.workerKind
        }
        check("AI workers stay out of assault orders for faction \(faction)", workers.allSatisfy {
            !$0.attackMove && $0.attackTarget < 0
        })
        check("AI spends wood for faction \(faction)",
              first.factionResourceStock[faction][GameRules.wood]
                < startingResources[faction][GameRules.wood])
        check("AI spends stone for faction \(faction)",
              first.factionResourceStock[faction][GameRules.stone]
                < startingResources[faction][GameRules.stone])
        check("AI starts an essential production building for faction \(faction)",
              first.buildings.contains {
                  $0.health > 0 && $0.faction == faction && $0.kind == 1
                      && $0.constructionProgress < 1
              })
    }

    for _ in 60..<900 {
        first.step()
        second.step()
    }

    eq(first.makeSnapshot(), second.makeSnapshot(), "enemy AI remains deterministic")
    check("enemy AI snapshot remains valid", first.makeSnapshot().isValid)
    for faction in factions {
        check("AI completes a production building for faction \(faction)",
              first.buildings.contains {
                  $0.health > 0 && $0.faction == faction && $0.kind == 1
                      && $0.constructionProgress >= 1
              })
        check("AI produces a military unit for faction \(faction)", first.units.contains {
            $0.health > 0 && $0.faction == faction && $0.kind != GameRules.workerKind
        })
    }
    check("AI targets a hostile building when no hostile units remain", first.units.contains {
        $0.health > 0 && $0.faction != GameRules.playerFaction
            && $0.kind != GameRules.workerKind && $0.attackMove
            && $0.attackTarget < 0 && $0.goal >= 0
    })
}

func testPlayerCommandsCannotControlEnemyUnits() {
    let simulation = GameSimulation(
        initialUnitCount: 1,
        startingResourceStock: [500, 500, 500, 500]
    )
    simulation.enemyAIEnabled = false
    guard let enemy = simulation.units.firstIndex(where: {
        $0.faction != GameRules.playerFaction && $0.health > 0
    }) else {
        check("world contains an enemy for command isolation", false)
        return
    }
    let initialPosition = simulation.units[enemy].position
    let initialBuildings = simulation.buildings.count
    let target = GameWorldBuilder.cellCenter(GameWorldBuilder.index(x: 60, z: 60))

    simulation.apply(MultiplayerCommand(
        kind: "move", units: [enemy], x: target.x, z: target.z
    ))
    simulation.apply(MultiplayerCommand(
        kind: "build", units: [enemy], x: initialPosition.x, z: initialPosition.z,
        unitKind: GameRules.fieldKind
    ))
    simulation.step()

    eq(simulation.units[enemy].position, initialPosition, "player cannot move an enemy unit")
    eq(simulation.units[enemy].goal, -1, "player cannot assign an enemy goal")
    eq(simulation.buildings.count, initialBuildings, "player cannot build with an enemy worker")
}

func testSimulationRejectsUnaffordableAndOutOfBoundsCommands() {
    let simulation = GameSimulation(initialUnitCount: 1)
    simulation.enemyAIEnabled = false
    let initialPosition = simulation.units[0].position
    let initialBuildings = simulation.buildings.count
    simulation.apply(MultiplayerCommand(
        kind: "move", units: [0], x: GameRules.terrainHalf + 1, z: 0
    ))
    simulation.apply(MultiplayerCommand(
        kind: "build", units: [0], x: 30, z: 30, unitKind: 0
    ))
    simulation.step()

    eq(simulation.units[0].position, initialPosition, "out-of-bounds order is ignored")
    eq(simulation.buildings.count, initialBuildings, "unaffordable building is rejected")
    eq(simulation.resourceStock, [0, 0, 0, 0], "rejected commands do not change resources")

    let seeded = GameSimulation(
        initialUnitCount: 0,
        startingResourceStock: [-1, Int.max]
    )
    eq(
        seeded.resourceStock,
        [0, MultiplayerProtocol.maxResourceAmount, 0, 0],
        "seeded resources stay within protocol limits"
    )
    check("seeded resource snapshot remains valid", seeded.makeSnapshot().isValid)
}

func testSchoolTechnologyResearchRespectsPrerequisitesAndSnapshots() {
    var world = GameWorldBuilder.makeWorld(initialUnitCount: 1)
    let schoolCell = GameWorldBuilder.index(x: 32, z: 32)
    world.buildings.append(GameBuilding(
        position: GameWorldBuilder.cellCenter(schoolCell), kind: GameRules.schoolKind
    ))
    world.buildingCells = GameWorldBuilder.makeBuildingCells(world.buildings)
    world.blockedCells.formUnion(world.buildingCells)
    let simulation = GameSimulation(
        initialUnitCount: 1,
        startingResourceStock: [2_000, 2_000, 2_000, 2_000],
        initialWorld: world
    )
    simulation.enemyAIEnabled = false
    let school = world.buildings.count - 1

    simulation.apply(MultiplayerCommand(
        kind: "technology", building: school,
        command: GameRules.technologyPrecisionGears
    ))
    simulation.step()
    eq(simulation.activeTechnology, -1, "technology prerequisites block research")

    simulation.apply(MultiplayerCommand(
        kind: "technology", building: school,
        command: GameRules.technologyChordTables
    ))
    simulation.step()
    eq(simulation.activeTechnology, GameRules.technologyChordTables, "school starts valid research")
    for _ in 0..<1_000 { simulation.step() }
    check(
        "completed school technology is retained",
        simulation.researchedTechnologies.contains(GameRules.technologyChordTables)
    )
    let snapshot = simulation.makeSnapshot()
    check(
        "technology is synchronized in snapshot",
        snapshot.researchedTechnologies.contains(GameRules.technologyChordTables)
    )
}

func testDiplomacyAndMarketTradeAreAuthoritative() {
    let baseWorld = GameWorldBuilder.makeWorld(initialUnitCount: 1)
    let withoutMarket = GameSimulation(
        initialUnitCount: 1,
        startingResourceStock: [500, 500, 500, 500],
        initialWorld: baseWorld
    )
    withoutMarket.enemyAIEnabled = false
    withoutMarket.apply(MultiplayerCommand(
        kind: "relation", target: 1, command: GameDiplomaticStatus.allied.rawValue
    ))
    withoutMarket.apply(MultiplayerCommand(
        kind: "trade", units: [0, 50, 1, 40], target: 1
    ))
    withoutMarket.step()
    eq(withoutMarket.resourceStock, [500, 500, 500, 500], "market is required for trade")

    var world = baseWorld
    world.buildings.append(GameBuilding(
        position: GameWorldBuilder.cellCenter(GameWorldBuilder.index(x: 30, z: 30)),
        kind: GameRules.marketKind
    ))
    world.buildingCells = GameWorldBuilder.makeBuildingCells(world.buildings)
    world.blockedCells.formUnion(world.buildingCells)
    let simulation = GameSimulation(
        initialUnitCount: 1,
        startingResourceStock: [500, 500, 500, 500],
        initialWorld: world
    )
    simulation.enemyAIEnabled = false

    simulation.apply(MultiplayerCommand(
        kind: "trade", units: [0, 50, 1, 40], target: 1
    ))
    simulation.step()
    eq(simulation.resourceStock, [500, 500, 500, 500], "hostile faction cannot trade")

    simulation.apply(MultiplayerCommand(
        kind: "relation", target: 1, command: GameDiplomaticStatus.allied.rawValue
    ))
    simulation.apply(MultiplayerCommand(
        kind: "trade", units: [0, 50, 1, 40], target: 1
    ))
    simulation.step()
    eq(
        simulation.relation(between: GameRules.playerFaction, 1),
        .allied,
        "relation command is authoritative"
    )
    let alliedView = simulation.makeSnapshot(forViewer: GameRules.playerFaction)
    check(
        "allied resource ledger is visible",
        alliedView.factionResourceStock.indices.contains(1) &&
            alliedView.factionResourceStock[1].contains(where: { $0 > 0 })
    )

    eq(simulation.resourceStock, [450, 540, 500, 500], "valid market trade changes player stock")
    let snapshot = simulation.makeSnapshot()
    eq(snapshot.factionRelations[0][1], GameDiplomaticStatus.allied.rawValue, "relation is synchronized")
    eq(snapshot.factionResourceStock[1][0], 310, "partner receives offered resources")
    eq(snapshot.factionResourceStock[1][1], 280, "partner pays requested resources")
}

func testDiplomaticProposalsMapInformationAndTributes() {
    let simulation = GameSimulation(
        initialUnitCount: 1,
        startingResourceStock: [500, 500, 500, 500]
    )
    simulation.enemyAIEnabled = false

    simulation.apply(MultiplayerCommand(
        kind: "diplomacy",
        units: [0, 50, 1, 40, 0],
        target: 1,
        command: GameDiplomaticStatus.allied.rawValue
    ))
    simulation.step()
    eq(simulation.relation(between: 0, 1), .hostile, "unsupported alliance request is refused")

    simulation.apply(MultiplayerCommand(
        kind: "relation", target: 1, command: GameDiplomaticStatus.neutral.rawValue
    ))
    simulation.apply(MultiplayerCommand(
        kind: "diplomacy",
        units: [GameRules.gold, 50, GameRules.food, 10,
                GameDiplomacyProposalFlag.offerRegularTribute],
        target: 1,
        command: GameDiplomaticStatus.allied.rawValue
    ))
    simulation.step()
    eq(simulation.relation(between: 0, 1), .allied, "tribute supports an alliance proposal")
    eq(simulation.tributeAgreements.count, 1, "accepted regular tribute is synchronized")

    simulation.apply(MultiplayerCommand(
        kind: "diplomacy",
        units: [GameRules.food, 10, GameRules.wood, 10,
                GameDiplomacyProposalFlag.requestMapInformation],
        target: 1
    ))
    simulation.step()
    check(
        "accepted geographic information is retained",
        simulation.factionMapKnowledge[0] & (1 << 1) != 0
    )

    for _ in 0..<3_600 { simulation.step() }
    eq(simulation.resourceStock[GameRules.gold], 450, "regular tribute is paid every minute")
    let snapshot = simulation.makeSnapshot()
    eq(snapshot.tributeAgreements, simulation.tributeAgreements, "tribute appears in snapshot")
    eq(snapshot.factionMapKnowledge, simulation.factionMapKnowledge, "map agreement appears in snapshot")

    simulation.apply(MultiplayerCommand(
        kind: "relation", target: 1, command: GameDiplomaticStatus.hostile.rawValue
    ))
    simulation.step()
    check("war cancels regular tribute", simulation.tributeAgreements.isEmpty)
}

func testContinuousProductionRepeatsAndSynchronizes() {
    let simulation = GameSimulation(
        initialUnitCount: 1,
        startingResourceStock: [500, 500, 500, 500]
    )
    simulation.enemyAIEnabled = false
    simulation.apply(MultiplayerCommand(kind: "produce", unitKind: 0, building: 0))
    simulation.apply(MultiplayerCommand(kind: "continuousProduce", building: 0))
    simulation.step()
    eq(simulation.continuousProductionKinds[0], 0, "continuous production remembers current unit")
    eq(simulation.makeSnapshot().continuousProductionKinds[0], 0, "continuous production is synchronized")

    for _ in 0..<70 { simulation.step() }
    check("continuous production queues a replacement", !simulation.buildings[0].productionQueue.isEmpty)

    simulation.apply(MultiplayerCommand(kind: "continuousProduce", building: 0))
    simulation.step()
    eq(simulation.continuousProductionKinds[0], -1, "continuous production can be disabled")
}

print("Running multiplayer protocol tests...")
testSharedUILayoutMatchesReferenceCanvas()
testProtocolConstants()
testCommandInitializerKeepsLegacyDefaults()
testCommandValidationRejectsMalformedValues()
testHandshakeFactoriesCarryVersionAndSequence()
testEnvelopeRequiresCurrentVersionAndOnePayload()
testSnapshotValidationRejectsUnsafeState()
testSnapshotEnvelopeRoundTripsEveryStateField()
testENetLoopback()
testRelayPacketRoundTrip()
testENetRelayLoopback()
testImmediateStopReleasesHostPort()
testMaximumSnapshotFitsPayload()
testSharedWorldIsDeterministic()
testSharedBFSFlowAvoidsBlockedCells()
testSharedSimulationMovesDeterministically()
testSnapshotCarriesObservableUnitAnimation()
testViewerSnapshotVisibilityIsDeterministicAndRedacted()
testSharedPrivacyFilterMatchesAuthorityViewerSnapshot()
testVisibleHostileIntentAndGarrisonStayPrivate()
testVisibilityPreservesExploredCellsBetweenTicks()
testExploredResourceAmountStaysAtLastKnownValue()
testReplicaAppliesAuthoritativeVisibility()
testSimulationReplicaDoesNotAdvance()
testSimulationGatheringLoop()
testWorkersUseNearbyDepotForResourceDelivery()
testFoodBuildingWorkerAssignmentProducesIncome()
testDestroyedFoodBuildingReleasesAssignedWorkers()
testLargeFormationCompletesSharedFlow()
testGoalSwappingOnlyAppliesToCompatibleFormations()
testBuilderEscapesNewBuildingFootprint()
testInvalidBuildingSiteIsRejectedWithoutRelocation()
testWallLineReassignsBuildersUntilComplete()
testEnemyAIResumesAbandonedSiteWithoutCrossingCompletedSegment()
testEnemyAIConstructsProducesAndTargetsBuildingsDeterministically()
testPlayerCommandsCannotControlEnemyUnits()
testSimulationRejectsUnaffordableAndOutOfBoundsCommands()
testSchoolTechnologyResearchRespectsPrerequisitesAndSnapshots()
testDiplomacyAndMarketTradeAreAuthoritative()
testDiplomaticProposalsMapInformationAndTributes()
testContinuousProductionRepeatsAndSynchronizes()

if failures == 0 {
    print("ALL OK")
} else {
    print("\(failures) FAILURE(S)")
    exit(1)
}

import Foundation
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

func testProtocolConstants() {
    eq(MultiplayerProtocol.version, 1, "protocol version")
    eq(MultiplayerProtocol.maxPayloadBytes, 1_000_000, "payload limit")
    eq(MultiplayerProtocol.maxSnapshotUnits, 720, "snapshot unit limit")
    eq(MultiplayerProtocol.maxSnapshotBuildings, 240, "snapshot building limit")
    eq(MultiplayerProtocol.maxSnapshotResources, 256, "snapshot resource limit")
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
        constructionTarget: 0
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
    let snapshot = MultiplayerSnapshot(
        frame: 42,
        units: [unit],
        buildings: [building],
        resourceAmounts: [100, 200],
        resourceStock: [10, 20, 30, 40],
        factionResourceStock: [[1, 2], [3, 4]],
        factionPopulationCaps: [100, 120],
        factionTeams: [0, 1],
        unitUpgradeLevels: [1, 2, 3, 1],
        populationCap: 200,
        resources: [resource]
    )
    let envelope = MultiplayerEnvelope.makeSnapshot(snapshot, sequence: 99)

    do {
        let data = try JSONEncoder().encode(envelope)
        check("snapshot stays within payload limit", data.count < MultiplayerProtocol.maxPayloadBytes)
        let decoded = try JSONDecoder().decode(MultiplayerEnvelope.self, from: data)
        eq(decoded, envelope, "snapshot JSON round-trip")
        check("decoded snapshot envelope is valid", decoded.isValid)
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
        constructionTarget: -1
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
        resources: Array(repeating: resource, count: MultiplayerProtocol.maxSnapshotResources)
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
}

print("Running multiplayer protocol tests...")
testProtocolConstants()
testCommandInitializerKeepsLegacyDefaults()
testCommandValidationRejectsMalformedValues()
testHandshakeFactoriesCarryVersionAndSequence()
testEnvelopeRequiresCurrentVersionAndOnePayload()
testSnapshotValidationRejectsUnsafeState()
testSnapshotEnvelopeRoundTripsEveryStateField()
testENetLoopback()
testMaximumSnapshotFitsPayload()
testSharedWorldIsDeterministic()
testSharedBFSFlowAvoidsBlockedCells()
testSharedSimulationMovesDeterministically()
testSimulationReplicaDoesNotAdvance()
testSimulationGatheringLoop()
testSimulationRejectsUnaffordableAndOutOfBoundsCommands()

if failures == 0 {
    print("ALL OK")
} else {
    print("\(failures) FAILURE(S)")
    exit(1)
}

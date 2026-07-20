import CENet
import Dispatch
import Foundation

enum ENetRuntime {
    private static let lock = NSLock()
    private static var userCount = 0

    static func acquire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if userCount == 0, enet_initialize() != 0 { return false }
        userCount += 1
        return true
    }

    static func release() {
        lock.lock()
        defer { lock.unlock() }
        guard userCount > 0 else { return }
        userCount -= 1
        if userCount == 0 { enet_deinitialize() }
    }
}

private final class MultiplayerPeerState {
    let peer: UnsafeMutablePointer<ENetPeer>?
    let relayPeerID: UInt32
    let connectedAt = DispatchTime.now().uptimeNanoseconds
    var playerID = 0
    var accepted = false
    var lastCommandSequence: UInt32?

    init(peer: UnsafeMutablePointer<ENetPeer>) {
        self.peer = peer
        self.relayPeerID = 0
    }

    init(relayPeerID: UInt32) {
        self.peer = nil
        self.relayPeerID = relayPeerID
    }
}

public final class MultiplayerSession {
    public static let defaultPort: UInt16 = 7777

    private static let channelCount = 3
    private static let reliableChannel: UInt8 = 0
    private static let snapshotChannel: UInt8 = 1
    private static let reliableSnapshotChannel: UInt8 = 2
    private static let maximumPeers = 8
    private static let maximumEventsPerService = 64
    private static let maximumPendingCommands = 256
    private static let reliableSnapshotInterval: UInt64 = 50
    private static let handshakeTimeoutNanoseconds: UInt64 = 5_000_000_000
    private static let gracefulShutdownTimeoutNanoseconds: UInt64 = 5_000_000_000
    private static let gracefulShutdownCheckInterval = DispatchTimeInterval.milliseconds(50)
    private static let finalSnapshotWaitTimeout = DispatchTimeInterval.seconds(5)
    private static let serviceInterval = DispatchTimeInterval.milliseconds(2)
    // These are ENet's stable packet flag bits, expressed as UInt32 on every importer.
    private static let reliablePacketFlags: UInt32 = 1 << 0
    private static let unreliableFragmentPacketFlags: UInt32 = 1 << 3

    public let role: MultiplayerRole

    private let port: UInt16
    private let usesRelay: Bool
    private let requestedRelayRoomCode: String
    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var host: UnsafeMutablePointer<ENetHost>?
    private var serverPeer: UnsafeMutablePointer<ENetPeer>?
    private var peers: [UInt: MultiplayerPeerState] = [:]
    private var pendingCommands: [MultiplayerCommand] = []
    private var pendingSnapshots: [MultiplayerSnapshot] = []
    private var pendingMatchEnds: [MultiplayerMatchEnd] = []
    private var pendingOutgoingSnapshot: MultiplayerSnapshot?
    private var pendingOutgoingSnapshotReliable = false
    private var snapshotSendScheduled = false
    private var connectedPeerCount = 0
    private var endingMatch = false
    private var status: String
    private var running = true
    private var stopping = false
    private var ownsRuntime = true
    private var clientReady = false
    private var clientWasRejected = false
    private var matchHasEnded = false
    private var deferredMatchEnd: MultiplayerMatchEnd?
    private var highestReceivedSnapshotFrame = -1
    private var nextPlayerID = 1
    private var outgoingSequence: UInt32 = 1
    private var lastSnapshotSequence: UInt32?
    private var sentSnapshotCount: UInt64 = 0
    private var gracefulShutdownDeadline: UInt64?
    private var relayReady = false
    private var relayRoomCode = ""
    private var relayAssignedPeerID: UInt32 = 0

    public var statusText: String {
        lock.lock()
        defer { lock.unlock() }
        return status
    }

    public var hasConnectedPeers: Bool {
        lock.lock()
        defer { lock.unlock() }
        return connectedPeerCount > 0
    }

    public var activeRoomCode: String {
        lock.lock()
        defer { lock.unlock() }
        return relayRoomCode
    }

    private init(
        role: MultiplayerRole,
        port: UInt16,
        host: UnsafeMutablePointer<ENetHost>,
        serverPeer: UnsafeMutablePointer<ENetPeer>? = nil,
        usesRelay: Bool = false,
        requestedRelayRoomCode: String = ""
    ) {
        self.role = role
        self.port = port
        self.host = host
        self.serverPeer = serverPeer
        self.usesRelay = usesRelay
        self.requestedRelayRoomCode = RelayProtocol.normalizedRoomCode(requestedRelayRoomCode)
        self.status = usesRelay
            ? "Relay: connessione..."
            : (role == .host ? "Host LAN :\(port) - 0 client" : "Client LAN: connessione...")
        self.queue = DispatchQueue(label: "MiniRTS.Multiplayer.ENet.\(role)")
        queue.setSpecific(key: queueKey, value: 1)
        encoder.outputFormatting = [.sortedKeys]
        scheduleService()
    }

    deinit {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            shutDownNetwork()
        } else {
            queue.sync { shutDownNetwork() }
        }
    }

    public static func host(port: UInt16 = defaultPort) -> MultiplayerSession? {
        guard ENetRuntime.acquire() else { return nil }
        var address = ENetAddress()
        address.host = 0
        address.port = port
        guard let host = enet_host_create(
            &address,
            maximumPeers,
            channelCount,
            0,
            0
        ) else {
            ENetRuntime.release()
            return nil
        }
        guard configure(host, maximumPacketSize: MultiplayerProtocol.maxPayloadBytes) else {
            enet_host_destroy(host)
            ENetRuntime.release()
            return nil
        }
        return MultiplayerSession(role: .host, port: port, host: host)
    }

    public static func client(host hostName: String, port: UInt16 = defaultPort) -> MultiplayerSession? {
        guard !hostName.isEmpty, ENetRuntime.acquire() else { return nil }
        guard let host = enet_host_create(nil, 1, channelCount, 0, 0) else {
            ENetRuntime.release()
            return nil
        }
        guard configure(host, maximumPacketSize: MultiplayerProtocol.maxPayloadBytes) else {
            enet_host_destroy(host)
            ENetRuntime.release()
            return nil
        }
        var address = ENetAddress()
        address.port = port
        let resolved = hostName.withCString { enet_address_set_host(&address, $0) }
        guard resolved == 0,
              let peer = enet_host_connect(host, &address, channelCount, 0) else {
            enet_host_destroy(host)
            ENetRuntime.release()
            return nil
        }
        return MultiplayerSession(role: .client, port: port, host: host, serverPeer: peer)
    }

    public static func relayHost(
        server hostName: String,
        port: UInt16 = RelayProtocol.defaultPort,
        roomCode: String = ""
    ) -> MultiplayerSession? {
        connectToRelay(role: .host, server: hostName, port: port, roomCode: roomCode)
    }

    public static func relayClient(
        server hostName: String,
        port: UInt16 = RelayProtocol.defaultPort,
        roomCode: String
    ) -> MultiplayerSession? {
        guard RelayProtocol.isValidRoomCode(roomCode) else { return nil }
        return connectToRelay(role: .client, server: hostName, port: port, roomCode: roomCode)
    }

    private static func connectToRelay(
        role: MultiplayerRole,
        server hostName: String,
        port: UInt16,
        roomCode: String
    ) -> MultiplayerSession? {
        guard !hostName.isEmpty, ENetRuntime.acquire() else { return nil }
        guard let host = enet_host_create(nil, 1, channelCount, 0, 0) else {
            ENetRuntime.release()
            return nil
        }
        guard configure(host, maximumPacketSize: RelayProtocol.maxPacketBytes) else {
            enet_host_destroy(host)
            ENetRuntime.release()
            return nil
        }
        var address = ENetAddress()
        address.port = port
        let resolved = hostName.withCString { enet_address_set_host(&address, $0) }
        guard resolved == 0,
              let peer = enet_host_connect(host, &address, channelCount, 0) else {
            enet_host_destroy(host)
            ENetRuntime.release()
            return nil
        }
        return MultiplayerSession(
            role: role,
            port: port,
            host: host,
            serverPeer: peer,
            usesRelay: true,
            requestedRelayRoomCode: roomCode
        )
    }

    public func stop() {
        setStatus("Offline")
        queue.async { [self] in beginGracefulShutdown() }
    }

    /// Releases the ENet host before returning. Use this when the application
    /// must be able to bind the same UDP port again immediately.
    public func stopImmediately() {
        setStatus("Offline")
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            forceShutdownNetwork()
        } else {
            queue.sync { forceShutdownNetwork() }
        }
    }

    public func drainCommands() -> [MultiplayerCommand] {
        lock.lock()
        defer { lock.unlock() }
        let commands = pendingCommands
        pendingCommands.removeAll(keepingCapacity: true)
        return commands
    }

    public func drainSnapshots() -> [MultiplayerSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        let snapshots = pendingSnapshots
        pendingSnapshots.removeAll(keepingCapacity: true)
        return snapshots
    }

    public func drainMatchEnds() -> [MultiplayerMatchEnd] {
        lock.lock()
        defer { lock.unlock() }
        let matchEnds = pendingMatchEnds
        pendingMatchEnds.removeAll(keepingCapacity: true)
        return matchEnds
    }

    public func sendCommand(_ command: MultiplayerCommand) {
        guard role == .client, command.isValid else { return }
        queue.async { [weak self] in
            guard let self, self.running, self.clientReady, let peer = self.serverPeer else { return }
            let envelope = MultiplayerEnvelope(
                protocolVersion: MultiplayerProtocol.version,
                sequence: self.takeSequence(),
                hello: nil,
                welcome: nil,
                rejection: nil,
                command: command,
                snapshot: nil
            )
            guard let data = self.encode(envelope) else { return }
            if self.usesRelay {
                self.sendRelayApplication(
                    data,
                    kind: .toHost,
                    peerID: 0,
                    to: peer,
                    channel: Self.reliableChannel,
                    flags: Self.reliablePacketFlags
                )
            } else {
                self.sendData(
                    data,
                    to: peer,
                    channel: Self.reliableChannel,
                    flags: Self.reliablePacketFlags
                )
            }
        }
    }

    public func sendSnapshot(_ snapshot: MultiplayerSnapshot) {
        enqueueSnapshot(snapshot, forceReliable: false)
    }

    public func sendFinalSnapshot(_ snapshot: MultiplayerSnapshot) {
        enqueueSnapshot(snapshot, forceReliable: true)
    }

    public func sendFinalState(_ snapshot: MultiplayerSnapshot, reason: String) {
        let matchEnd = MultiplayerMatchEnd(reason: reason, finalFrame: snapshot.frame)
        guard role == .host, snapshot.isValid,
              MultiplayerEnvelope.makeMatchEnd(matchEnd, sequence: 0).isValid else { return }
        lock.lock()
        endingMatch = true
        pendingOutgoingSnapshot = nil
        pendingOutgoingSnapshotReliable = false
        lock.unlock()
        queue.async { [weak self] in
            guard let self, self.running, !self.stopping else { return }
            let endEnvelope = MultiplayerEnvelope.makeMatchEnd(matchEnd, sequence: self.takeSequence())
            let snapshotEnvelope = MultiplayerEnvelope.makeSnapshot(snapshot, sequence: self.takeSequence())
            guard let snapshotData = self.encode(snapshotEnvelope),
                  let endData = self.encode(endEnvelope) else { return }
            let queuedEnd = self.broadcastApplicationData(
                endData,
                channel: Self.reliableChannel,
                flags: Self.reliablePacketFlags
            )
            let queuedSnapshot = self.broadcastApplicationData(
                snapshotData,
                channel: Self.reliableSnapshotChannel,
                flags: Self.reliablePacketFlags
            )
            let queuedPacket = queuedSnapshot || queuedEnd
            if queuedPacket, let host = self.host { enet_host_flush(host) }
        }
    }

    private func enqueueSnapshot(_ snapshot: MultiplayerSnapshot, forceReliable: Bool) {
        guard role == .host, snapshot.isValid else { return }
        lock.lock()
        if endingMatch {
            lock.unlock()
            return
        }
        pendingOutgoingSnapshot = snapshot
        pendingOutgoingSnapshotReliable = pendingOutgoingSnapshotReliable || forceReliable
        let shouldSchedule = !snapshotSendScheduled
        snapshotSendScheduled = true
        lock.unlock()
        guard shouldSchedule else { return }
        queue.async { [weak self] in self?.drainOutgoingSnapshot() }
    }

    private func drainOutgoingSnapshot() {
        lock.lock()
        let snapshot = pendingOutgoingSnapshot
        let forceReliable = pendingOutgoingSnapshotReliable
        pendingOutgoingSnapshot = nil
        pendingOutgoingSnapshotReliable = false
        lock.unlock()
        defer { scheduleNextOutgoingSnapshotIfNeeded() }
        guard let snapshot, running, !stopping else { return }
        let envelope = MultiplayerEnvelope(
            protocolVersion: MultiplayerProtocol.version,
            sequence: takeSequence(),
            hello: nil,
            welcome: nil,
            rejection: nil,
            command: nil,
            snapshot: snapshot
        )
        guard let data = encode(envelope) else { return }
        let wantsReliable = forceReliable || sentSnapshotCount.isMultiple(of: Self.reliableSnapshotInterval)
        sentSnapshotCount &+= 1
        let queuedPacket: Bool
        if usesRelay {
            let useReliable = forceReliable || (wantsReliable &&
                (serverPeer?.pointee.reliableDataInTransit ?? 0) == 0)
            queuedPacket = broadcastApplicationData(
                data,
                channel: useReliable ? Self.reliableSnapshotChannel : Self.snapshotChannel,
                flags: useReliable ? Self.reliablePacketFlags : Self.unreliableFragmentPacketFlags
            )
        } else {
            var queued = false
            for state in peers.values where state.accepted {
                let useReliable = forceReliable || (wantsReliable &&
                    (state.peer?.pointee.reliableDataInTransit ?? 0) == 0)
                queued = sendApplicationData(
                    data,
                    to: state,
                    channel: useReliable ? Self.reliableSnapshotChannel : Self.snapshotChannel,
                    flags: useReliable ? Self.reliablePacketFlags : Self.unreliableFragmentPacketFlags
                ) || queued
            }
            queuedPacket = queued
        }
        if queuedPacket, let host { enet_host_flush(host) }
    }

    private func scheduleNextOutgoingSnapshotIfNeeded() {
        lock.lock()
        let hasPendingSnapshot = pendingOutgoingSnapshot != nil
        if !hasPendingSnapshot { snapshotSendScheduled = false }
        lock.unlock()
        if hasPendingSnapshot {
            queue.async { [weak self] in self?.drainOutgoingSnapshot() }
        }
    }

    private static func configure(
        _ host: UnsafeMutablePointer<ENetHost>,
        maximumPacketSize: Int
    ) -> Bool {
        host.pointee.maximumPacketSize = maximumPacketSize
        host.pointee.maximumWaitingData = maximumPacketSize * 4
        return enet_host_compress_with_range_coder(host) == 0
    }

    private func scheduleService() {
        queue.async { [weak self] in self?.service() }
    }

    private func service() {
        guard running, let host else { return }
        for _ in 0..<Self.maximumEventsPerService {
            var event = ENetEvent()
            let result = enet_host_service(host, &event, 0)
            if result < 0 {
                setStatus(role == .host ? "Host errore rete" : "Client errore rete")
                shutDownNetwork()
                return
            }
            if result == 0 { break }
            handle(event)
        }
        expirePendingHandshakes()
        guard running else { return }
        queue.asyncAfter(deadline: .now() + Self.serviceInterval) { [weak self] in
            self?.service()
        }
    }

    private func handle(_ event: ENetEvent) {
        switch event.type {
        case ENET_EVENT_TYPE_CONNECT:
            handleConnect(event.peer)
        case ENET_EVENT_TYPE_DISCONNECT:
            handleDisconnect(event.peer)
        case ENET_EVENT_TYPE_RECEIVE:
            handleReceive(event)
        default:
            break
        }
    }

    private func handleConnect(_ peer: UnsafeMutablePointer<ENetPeer>?) {
        guard let peer else { return }
        if usesRelay {
            guard peer == serverPeer else {
                enet_peer_disconnect_now(peer, 0)
                return
            }
            setStatus("Relay: registrazione...")
            sendRelayRegistration(to: peer)
            return
        }
        if role == .host {
            peers[peerKey(peer)] = MultiplayerPeerState(peer: peer)
            updateHostStatus()
            return
        }
        guard peer == serverPeer else {
            enet_peer_disconnect_now(peer, 0)
            return
        }
        setStatus("Client LAN: handshake...")
        sendClientHello(to: peer)
    }

    private func handleDisconnect(_ peer: UnsafeMutablePointer<ENetPeer>?) {
        guard let peer else { return }
        if usesRelay {
            guard peer == serverPeer else { return }
            serverPeer = nil
            relayReady = false
            relayAssignedPeerID = 0
            clientReady = false
            peers.removeAll()
            lock.lock()
            connectedPeerCount = 0
            lock.unlock()
            if let deferredMatchEnd {
                self.deferredMatchEnd = nil
                publishMatchEnd(deferredMatchEnd)
            }
            if !clientWasRejected && !matchHasEnded { setStatus("Relay disconnesso") }
            return
        }
        if role == .host {
            peers[peerKey(peer)] = nil
            updateHostStatus()
            return
        }
        guard peer == serverPeer else { return }
        serverPeer = nil
        clientReady = false
        if let deferredMatchEnd {
            self.deferredMatchEnd = nil
            publishMatchEnd(deferredMatchEnd)
        }
        if !clientWasRejected && !matchHasEnded { setStatus("Client disconnesso") }
    }

    private func handleReceive(_ event: ENetEvent) {
        guard let packet = event.packet else { return }
        defer { enet_packet_destroy(packet) }
        let length = Int(packet.pointee.dataLength)
        let maximumLength = usesRelay ? RelayProtocol.maxPacketBytes : MultiplayerProtocol.maxPayloadBytes
        guard length > 0,
              length <= maximumLength,
              let bytes = packet.pointee.data else {
            rejectOversizedPacket(from: event.peer)
            return
        }
        let data = Data(bytes: bytes, count: length)
        if usesRelay {
            guard event.peer == serverPeer, let frame = RelayPacket(data: data) else {
                rejectRelayConnection("Pacchetto relay non valido")
                return
            }
            handleRelayFrame(frame, channel: event.channelID)
            return
        }
        guard let envelope = try? decoder.decode(MultiplayerEnvelope.self, from: data) else {
            rejectMalformedPacket(from: event.peer)
            return
        }
        guard envelope.isValid else {
            rejectInvalidEnvelope(from: event.peer, error: envelope.validationError)
            return
        }
        if role == .host {
            guard let peer = event.peer, let state = peers[peerKey(peer)] else { return }
            handleHostEnvelope(envelope, from: state, channel: event.channelID)
        } else {
            guard event.peer == serverPeer else { return }
            handleClientEnvelope(envelope, channel: event.channelID)
        }
    }

    private func sendRelayRegistration(to peer: UnsafeMutablePointer<ENetPeer>) {
        let registration = RelayRegistration(
            role: role == .host ? .host : .client,
            roomCode: requestedRelayRoomCode
        )
        guard registration.isValid,
              let payload = try? encoder.encode(registration) else {
            rejectRelayConnection("Codice stanza non valido")
            return
        }
        let kind: RelayPacketKind = role == .host ? .registerHost : .registerClient
        sendRelayFrame(
            RelayPacket(kind: kind, payload: payload),
            to: peer,
            channel: Self.reliableChannel,
            flags: Self.reliablePacketFlags
        )
    }

    private func handleRelayFrame(_ frame: RelayPacket, channel: UInt8) {
        switch frame.kind {
        case .registrationAccepted:
            handleRelayAccepted(frame, channel: channel)
        case .registrationRejected:
            guard channel == Self.reliableChannel,
                  frame.payload.count <= RelayProtocol.maxControlPayloadBytes,
                  let rejection = try? decoder.decode(
                    RelayRegistrationRejected.self,
                    from: frame.payload
                  ), rejection.isValid else {
                rejectRelayConnection("Rifiuto relay non valido")
                return
            }
            rejectRelayConnection(rejection.reason)
        case .clientJoined:
            guard role == .host, relayReady, channel == Self.reliableChannel,
                  frame.peerID > 0, frame.payload.isEmpty else {
                rejectRelayConnection("Ingresso stanza non valido")
                return
            }
            peers[relayPeerKey(frame.peerID)] = MultiplayerPeerState(relayPeerID: frame.peerID)
            updateHostStatus()
        case .clientLeft:
            guard role == .host, relayReady, channel == Self.reliableChannel,
                  frame.peerID > 0, frame.payload.isEmpty else {
                rejectRelayConnection("Uscita stanza non valida")
                return
            }
            peers[relayPeerKey(frame.peerID)] = nil
            updateHostStatus()
        case .toHost:
            guard role == .host, relayReady, frame.peerID > 0,
                  let state = peers[relayPeerKey(frame.peerID)] else {
                rejectRelayConnection("Messaggio client relay non valido")
                return
            }
            guard let envelope = decodeApplicationEnvelope(frame.payload) else {
                reject(state, reason: "Messaggio non valido")
                return
            }
            handleHostEnvelope(envelope, from: state, channel: channel)
        case .toClient:
            guard role == .client, relayReady,
                  frame.peerID == relayAssignedPeerID,
                  let envelope = decodeApplicationEnvelope(frame.payload) else {
                rejectRelayConnection("Messaggio host relay non valido")
                return
            }
            handleClientEnvelope(envelope, channel: channel)
        case .broadcast:
            guard role == .client, relayReady, frame.peerID == 0,
                  let envelope = decodeApplicationEnvelope(frame.payload) else {
                rejectRelayConnection("Broadcast relay non valido")
                return
            }
            handleClientEnvelope(envelope, channel: channel)
        default:
            rejectRelayConnection("Messaggio relay inatteso")
        }
    }

    private func handleRelayAccepted(_ frame: RelayPacket, channel: UInt8) {
        guard !relayReady,
              channel == Self.reliableChannel,
              frame.payload.count <= RelayProtocol.maxControlPayloadBytes,
              let accepted = try? decoder.decode(
                RelayRegistrationAccepted.self,
                from: frame.payload
              ), accepted.isValid,
              (requestedRelayRoomCode.isEmpty || accepted.roomCode == requestedRelayRoomCode),
              (role == .host ? accepted.peerID == 0 : accepted.peerID > 0) else {
            rejectRelayConnection("Conferma relay non valida")
            return
        }
        relayReady = true
        relayAssignedPeerID = accepted.peerID
        lock.lock()
        relayRoomCode = accepted.roomCode
        lock.unlock()
        guard let peer = serverPeer else { return }
        if role == .host {
            updateHostStatus()
        } else {
            setStatus("Stanza \(accepted.roomCode): handshake...")
            sendClientHello(to: peer)
        }
    }

    private func decodeApplicationEnvelope(_ data: Data) -> MultiplayerEnvelope? {
        guard !data.isEmpty,
              data.count <= MultiplayerProtocol.maxPayloadBytes,
              let envelope = try? decoder.decode(MultiplayerEnvelope.self, from: data),
              envelope.isValid else { return nil }
        return envelope
    }

    private func sendClientHello(to peer: UnsafeMutablePointer<ENetPeer>) {
        let hello = MultiplayerHello(
            protocolVersion: MultiplayerProtocol.version,
            clientName: "MiniRTS"
        )
        let envelope = MultiplayerEnvelope.makeHello(hello)
        guard let data = encode(envelope) else { return }
        if usesRelay {
            sendRelayApplication(
                data,
                kind: .toHost,
                peerID: 0,
                to: peer,
                channel: Self.reliableChannel,
                flags: Self.reliablePacketFlags
            )
        } else {
            sendData(
                data,
                to: peer,
                channel: Self.reliableChannel,
                flags: Self.reliablePacketFlags
            )
        }
    }

    private func handleHostEnvelope(
        _ envelope: MultiplayerEnvelope,
        from state: MultiplayerPeerState,
        channel: UInt8
    ) {
        guard channel == Self.reliableChannel else {
            reject(state, reason: "Canale non valido")
            return
        }
        guard envelope.protocolVersion == MultiplayerProtocol.version else {
            reject(state, reason: "Versione protocollo non compatibile")
            return
        }
        guard envelope.validationError == nil else {
            reject(state, reason: "Messaggio non valido")
            return
        }
        if !state.accepted {
            guard let hello = envelope.hello,
                  hello.protocolVersion == MultiplayerProtocol.version else {
                reject(state, reason: "Handshake non valido")
                return
            }
            state.playerID = nextPlayerID
            nextPlayerID += 1
            state.accepted = true
            let welcome = MultiplayerWelcome(
                protocolVersion: MultiplayerProtocol.version,
                playerID: state.playerID
            )
            let response = MultiplayerEnvelope(
                protocolVersion: MultiplayerProtocol.version,
                sequence: 0,
                hello: nil,
                welcome: welcome,
                rejection: nil,
                command: nil,
                snapshot: nil
            )
            send(response, to: state, channel: Self.reliableChannel, flags: Self.reliablePacketFlags)
            updateHostStatus()
            return
        }
        guard let command = envelope.command, command.isValid else {
            reject(state, reason: "Messaggio inatteso")
            return
        }
        guard isNewer(envelope.sequence, than: state.lastCommandSequence) else { return }
        state.lastCommandSequence = envelope.sequence
        lock.lock()
        let canAppend = pendingCommands.count < Self.maximumPendingCommands
        if canAppend { pendingCommands.append(command) }
        lock.unlock()
        if !canAppend { reject(state, reason: "Troppi comandi in attesa") }
    }

    private func handleClientEnvelope(
        _ envelope: MultiplayerEnvelope,
        channel: UInt8
    ) {
        guard envelope.protocolVersion == MultiplayerProtocol.version else {
            rejectServerConnection("Versione protocollo non compatibile")
            return
        }
        guard envelope.validationError == nil else {
            rejectServerConnection("Messaggio non valido")
            return
        }
        if let rejection = envelope.rejection {
            guard rejection.protocolVersion == MultiplayerProtocol.version else {
                rejectServerConnection("Rifiuto non valido")
                return
            }
            rejectServerConnection(rejection.reason)
            return
        }
        if let welcome = envelope.welcome {
            guard channel == Self.reliableChannel,
                  welcome.protocolVersion == MultiplayerProtocol.version else {
                rejectServerConnection("Handshake non valido")
                return
            }
            clientReady = true
            if usesRelay {
                setStatus("Client Internet · stanza \(relayRoomCode) · #\(welcome.playerID)")
            } else {
                setStatus("Client LAN connesso #\(welcome.playerID)")
            }
            return
        }
        if let matchEnd = envelope.matchEnd {
            guard clientReady, channel == Self.reliableChannel else {
                rejectServerConnection("Fine partita non valida")
                return
            }
            matchHasEnded = true
            if highestReceivedSnapshotFrame >= matchEnd.finalFrame {
                publishMatchEnd(matchEnd)
            } else {
                deferredMatchEnd = matchEnd
                setStatus("Partita in conclusione...")
                queue.asyncAfter(deadline: .now() + Self.finalSnapshotWaitTimeout) { [weak self] in
                    self?.publishDeferredMatchEnd(finalFrame: matchEnd.finalFrame)
                }
            }
            return
        }
        guard clientReady,
              channel == Self.reliableChannel ||
                channel == Self.snapshotChannel ||
                channel == Self.reliableSnapshotChannel,
              let snapshot = envelope.snapshot,
              isNewer(envelope.sequence, than: lastSnapshotSequence) else { return }
        lastSnapshotSequence = envelope.sequence
        highestReceivedSnapshotFrame = max(highestReceivedSnapshotFrame, snapshot.frame)
        lock.lock()
        if pendingSnapshots.count >= 4 { pendingSnapshots.removeFirst() }
        pendingSnapshots.append(snapshot)
        lock.unlock()
        if let deferredMatchEnd,
           highestReceivedSnapshotFrame >= deferredMatchEnd.finalFrame {
            self.deferredMatchEnd = nil
            publishMatchEnd(deferredMatchEnd)
        }
    }

    private func publishMatchEnd(_ matchEnd: MultiplayerMatchEnd) {
        lock.lock()
        pendingMatchEnds = [matchEnd]
        status = "Partita conclusa"
        lock.unlock()
    }

    private func publishDeferredMatchEnd(finalFrame: Int) {
        guard let deferredMatchEnd,
              deferredMatchEnd.finalFrame == finalFrame else { return }
        self.deferredMatchEnd = nil
        publishMatchEnd(deferredMatchEnd)
    }

    private func send(
        _ envelope: MultiplayerEnvelope,
        to state: MultiplayerPeerState,
        channel: UInt8,
        flags: UInt32
    ) {
        guard let host, let data = encode(envelope),
              sendApplicationData(data, to: state, channel: channel, flags: flags) else { return }
        enet_host_flush(host)
    }

    private func encode(_ envelope: MultiplayerEnvelope) -> Data? {
        guard let data = try? encoder.encode(envelope),
              !data.isEmpty,
              data.count <= MultiplayerProtocol.maxPayloadBytes else { return nil }
        return data
    }

    private func sendPacket(
        _ data: Data,
        to peer: UnsafeMutablePointer<ENetPeer>,
        channel: UInt8,
        flags: UInt32
    ) -> Bool {
        let packet = data.withUnsafeBytes { bytes in
            enet_packet_create(bytes.baseAddress, data.count, flags)
        }
        guard let packet else { return false }
        guard enet_peer_send(peer, channel, packet) == 0 else {
            enet_packet_destroy(packet)
            return false
        }
        return true
    }

    @discardableResult
    private func sendData(
        _ data: Data,
        to peer: UnsafeMutablePointer<ENetPeer>,
        channel: UInt8,
        flags: UInt32
    ) -> Bool {
        guard let host, sendPacket(data, to: peer, channel: channel, flags: flags) else { return false }
        enet_host_flush(host)
        return true
    }

    @discardableResult
    private func sendRelayFrame(
        _ frame: RelayPacket,
        to peer: UnsafeMutablePointer<ENetPeer>,
        channel: UInt8,
        flags: UInt32
    ) -> Bool {
        guard let data = frame.encoded else { return false }
        return sendData(data, to: peer, channel: channel, flags: flags)
    }

    @discardableResult
    private func sendRelayApplication(
        _ data: Data,
        kind: RelayPacketKind,
        peerID: UInt32,
        to peer: UnsafeMutablePointer<ENetPeer>,
        channel: UInt8,
        flags: UInt32
    ) -> Bool {
        sendRelayFrame(
            RelayPacket(kind: kind, peerID: peerID, payload: data),
            to: peer,
            channel: channel,
            flags: flags
        )
    }

    private func sendApplicationData(
        _ data: Data,
        to state: MultiplayerPeerState,
        channel: UInt8,
        flags: UInt32
    ) -> Bool {
        if usesRelay {
            guard let serverPeer, state.relayPeerID > 0 else { return false }
            return sendRelayApplication(
                data,
                kind: .toClient,
                peerID: state.relayPeerID,
                to: serverPeer,
                channel: channel,
                flags: flags
            )
        }
        guard let peer = state.peer else { return false }
        return sendPacket(data, to: peer, channel: channel, flags: flags)
    }

    private func broadcastApplicationData(
        _ data: Data,
        channel: UInt8,
        flags: UInt32
    ) -> Bool {
        if usesRelay {
            guard relayReady, let serverPeer else { return false }
            return sendRelayApplication(
                data,
                kind: .broadcast,
                peerID: 0,
                to: serverPeer,
                channel: channel,
                flags: flags
            )
        }
        var queued = false
        for state in peers.values where state.accepted {
            queued = sendApplicationData(data, to: state, channel: channel, flags: flags) || queued
        }
        return queued
    }

    private func reject(_ peer: UnsafeMutablePointer<ENetPeer>, reason: String) {
        let rejection = MultiplayerRejection(reason: reason)
        let envelope = MultiplayerEnvelope(
            protocolVersion: MultiplayerProtocol.version,
            sequence: 0,
            hello: nil,
            welcome: nil,
            rejection: rejection,
            command: nil,
            snapshot: nil
        )
        if let data = encode(envelope) {
            sendData(data, to: peer, channel: Self.reliableChannel, flags: Self.reliablePacketFlags)
        }
        enet_peer_disconnect_later(peer, 1)
    }

    private func reject(_ state: MultiplayerPeerState, reason: String) {
        let envelope = MultiplayerEnvelope.makeRejection(MultiplayerRejection(reason: reason))
        send(envelope, to: state, channel: Self.reliableChannel, flags: Self.reliablePacketFlags)
        if usesRelay, let serverPeer, state.relayPeerID > 0 {
            sendRelayFrame(
                RelayPacket(kind: .disconnectClient, peerID: state.relayPeerID),
                to: serverPeer,
                channel: Self.reliableChannel,
                flags: Self.reliablePacketFlags
            )
            peers[relayPeerKey(state.relayPeerID)] = nil
            updateHostStatus()
        } else if let peer = state.peer {
            enet_peer_disconnect_later(peer, 1)
        }
    }

    private func rejectServerConnection(_ reason: String) {
        clientWasRejected = true
        clientReady = false
        setStatus("Client rifiutato: \(reason)")
        if let serverPeer { enet_peer_disconnect_later(serverPeer, 1) }
    }

    private func rejectRelayConnection(_ reason: String) {
        clientWasRejected = true
        clientReady = false
        relayReady = false
        relayAssignedPeerID = 0
        setStatus("Relay rifiutato: \(reason)")
        if let serverPeer { enet_peer_disconnect_later(serverPeer, 1) }
    }

    private func rejectOversizedPacket(from peer: UnsafeMutablePointer<ENetPeer>?) {
        guard let peer else { return }
        if usesRelay {
            rejectRelayConnection("Pacchetto troppo grande")
        } else if role == .host {
            reject(peer, reason: "Pacchetto troppo grande")
        } else {
            rejectServerConnection("Pacchetto troppo grande")
        }
    }

    private func rejectMalformedPacket(from peer: UnsafeMutablePointer<ENetPeer>?) {
        guard let peer else { return }
        if usesRelay {
            rejectRelayConnection("Pacchetto non valido")
        } else if role == .host {
            reject(peer, reason: "Pacchetto non valido")
        } else {
            rejectServerConnection("Pacchetto non valido")
        }
    }

    private func rejectInvalidEnvelope(
        from peer: UnsafeMutablePointer<ENetPeer>?,
        error: MultiplayerProtocolError?
    ) {
        guard let peer else { return }
        let reason: String
        if case .unsupportedVersion? = error {
            reason = "Versione protocollo non compatibile"
        } else {
            reason = "Messaggio non valido"
        }
        if usesRelay {
            rejectRelayConnection(reason)
        } else if role == .host {
            reject(peer, reason: reason)
        } else {
            rejectServerConnection(reason)
        }
    }

    private func takeSequence() -> UInt32 {
        let sequence = outgoingSequence
        outgoingSequence &+= 1
        return sequence
    }

    private func isNewer(_ sequence: UInt32, than previous: UInt32?) -> Bool {
        guard let previous else { return true }
        let distance = sequence &- previous
        return distance != 0 && distance < 0x8000_0000
    }

    private func peerKey(_ peer: UnsafeMutablePointer<ENetPeer>) -> UInt {
        UInt(bitPattern: peer)
    }

    private func relayPeerKey(_ peerID: UInt32) -> UInt {
        UInt(peerID)
    }

    private func expirePendingHandshakes() {
        guard role == .host else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        let expired = peers.values.filter {
            !$0.accepted && now &- $0.connectedAt >= Self.handshakeTimeoutNanoseconds
        }
        guard !expired.isEmpty else { return }
        for state in expired {
            if usesRelay, state.relayPeerID > 0, let serverPeer {
                peers[relayPeerKey(state.relayPeerID)] = nil
                sendRelayFrame(
                    RelayPacket(kind: .disconnectClient, peerID: state.relayPeerID),
                    to: serverPeer,
                    channel: Self.reliableChannel,
                    flags: Self.reliablePacketFlags
                )
            } else if let peer = state.peer {
                peers[peerKey(peer)] = nil
                enet_peer_disconnect_now(peer, 0)
            }
        }
        updateHostStatus()
    }

    private func updateHostStatus() {
        let count = peers.values.lazy.filter(\.accepted).count
        lock.lock()
        connectedPeerCount = count
        if usesRelay {
            let room = relayRoomCode.isEmpty ? "..." : relayRoomCode
            status = "Host Internet · stanza \(room) · \(count) client"
        } else {
            status = "Host LAN :\(port) - \(count) client"
        }
        lock.unlock()
    }

    private func setStatus(_ text: String) {
        lock.lock()
        status = text
        lock.unlock()
    }

    private func beginGracefulShutdown() {
        guard running, !stopping else { return }
        if role == .host { drainOutgoingSnapshot() }
        stopping = true
        if usesRelay, let serverPeer {
            enet_peer_disconnect_later(serverPeer, 0)
        } else if role == .host {
            for state in peers.values {
                if let peer = state.peer { enet_peer_disconnect_later(peer, 0) }
            }
        } else if let serverPeer {
            enet_peer_disconnect_later(serverPeer, 0)
        }
        if let host { enet_host_flush(host) }
        gracefulShutdownDeadline = DispatchTime.now().uptimeNanoseconds &+
            Self.gracefulShutdownTimeoutNanoseconds
        checkGracefulShutdown()
    }

    private func checkGracefulShutdown() {
        guard running, stopping else { return }
        let disconnected = usesRelay
            ? serverPeer == nil
            : (role == .host ? peers.isEmpty : serverPeer == nil)
        let timedOut = DispatchTime.now().uptimeNanoseconds >= (gracefulShutdownDeadline ?? 0)
        if disconnected || timedOut {
            shutDownNetwork()
            return
        }
        queue.asyncAfter(deadline: .now() + Self.gracefulShutdownCheckInterval) { [self] in
            checkGracefulShutdown()
        }
    }

    private func shutDownNetwork() {
        guard running || ownsRuntime else { return }
        running = false
        if !stopping {
            if let serverPeer { enet_peer_disconnect(serverPeer, 0) }
            for state in peers.values {
                if let peer = state.peer { enet_peer_disconnect(peer, 0) }
            }
            if let host { enet_host_flush(host) }
        }
        serverPeer = nil
        peers.removeAll()
        lock.lock()
        connectedPeerCount = 0
        pendingOutgoingSnapshot = nil
        pendingOutgoingSnapshotReliable = false
        lock.unlock()
        if let host {
            enet_host_flush(host)
            enet_host_destroy(host)
            self.host = nil
        }
        if ownsRuntime {
            ownsRuntime = false
            ENetRuntime.release()
        }
    }

    private func forceShutdownNetwork() {
        guard running || ownsRuntime else { return }
        if let serverPeer { enet_peer_disconnect_now(serverPeer, 0) }
        for state in peers.values {
            if let peer = state.peer { enet_peer_disconnect_now(peer, 0) }
        }
        stopping = true
        shutDownNetwork()
    }
}

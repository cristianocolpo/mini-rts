import CENet
import Dispatch
import Foundation

private enum RelayConnectionRole {
    case awaiting
    case host(roomCode: String)
    case client(roomCode: String, peerID: UInt32)
}

private final class RelayConnectionState {
    let peer: UnsafeMutablePointer<ENetPeer>
    let connectedAt = DispatchTime.now().uptimeNanoseconds
    var role = RelayConnectionRole.awaiting

    init(peer: UnsafeMutablePointer<ENetPeer>) {
        self.peer = peer
    }
}

private struct RelayRoomState {
    let hostKey: UInt
    var clientKeys: [UInt32: UInt] = [:]
    var nextPeerID: UInt32 = 1
}

public final class RelayServer {
    public static let defaultMaximumRooms = 256
    public static let maximumClientsPerRoom = 7

    private static let channelCount = 3
    private static let maximumEventsPerService = 256
    private static let serviceInterval = DispatchTimeInterval.milliseconds(2)
    private static let handshakeTimeoutNanoseconds: UInt64 = 5_000_000_000
    private static let reliablePacketFlags: UInt32 = 1 << 0
    private static let forwardedPacketFlags: UInt32 = (1 << 0) | (1 << 1) | (1 << 3)

    public let port: UInt16
    public let maximumRooms: Int

    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var host: UnsafeMutablePointer<ENetHost>?
    private var connections: [UInt: RelayConnectionState] = [:]
    private var rooms: [String: RelayRoomState] = [:]
    private var running = true
    private var ownsRuntime = true
    private var status = ""
    private var publishedRoomCount = 0

    public var statusText: String {
        lock.lock()
        defer { lock.unlock() }
        return status
    }

    public var activeRoomCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return publishedRoomCount
    }

    public init?(port: UInt16 = RelayProtocol.defaultPort, maximumRooms: Int = defaultMaximumRooms) {
        guard port > 0, maximumRooms > 0, ENetRuntime.acquire() else { return nil }
        var address = ENetAddress()
        address.host = 0
        address.port = port
        let peerCapacity = maximumRooms * (Self.maximumClientsPerRoom + 1)
        guard let host = enet_host_create(&address, peerCapacity, Self.channelCount, 0, 0) else {
            ENetRuntime.release()
            return nil
        }
        host.pointee.maximumPacketSize = RelayProtocol.maxPacketBytes
        host.pointee.maximumWaitingData = RelayProtocol.maxPacketBytes * 8
        guard enet_host_compress_with_range_coder(host) == 0 else {
            enet_host_destroy(host)
            ENetRuntime.release()
            return nil
        }
        self.port = port
        self.maximumRooms = maximumRooms
        self.host = host
        self.status = "Relay UDP :\(port) - 0 stanze"
        self.queue = DispatchQueue(label: "MiniRTS.Relay.ENet")
        queue.setSpecific(key: queueKey, value: 1)
        encoder.outputFormatting = [.sortedKeys]
        scheduleService()
    }

    deinit {
        stopImmediately()
    }

    public func stopImmediately() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            shutDown()
        } else {
            queue.sync { shutDown() }
        }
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
                setStatus("Relay errore rete")
                shutDown()
                return
            }
            if result == 0 { break }
            handle(event)
        }
        expirePendingRegistrations()
        guard running else { return }
        queue.asyncAfter(deadline: .now() + Self.serviceInterval) { [weak self] in
            self?.service()
        }
    }

    private func handle(_ event: ENetEvent) {
        switch event.type {
        case ENET_EVENT_TYPE_CONNECT:
            if let peer = event.peer {
                connections[peerKey(peer)] = RelayConnectionState(peer: peer)
            }
        case ENET_EVENT_TYPE_DISCONNECT:
            if let peer = event.peer { removeConnection(peer) }
        case ENET_EVENT_TYPE_RECEIVE:
            handleReceive(event)
        default:
            break
        }
    }

    private func handleReceive(_ event: ENetEvent) {
        guard let peer = event.peer, let packet = event.packet else { return }
        defer { enet_packet_destroy(packet) }
        let length = Int(packet.pointee.dataLength)
        guard length > 0, length <= RelayProtocol.maxPacketBytes,
              let bytes = packet.pointee.data,
              let frame = RelayPacket(data: Data(bytes: bytes, count: length)),
              let connection = connections[peerKey(peer)] else {
            reject(peer, reason: "Pacchetto relay non valido")
            return
        }
        switch connection.role {
        case .awaiting:
            handleRegistration(frame, from: connection, channel: event.channelID)
        case let .host(roomCode):
            handleHostFrame(
                frame,
                roomCode: roomCode,
                channel: event.channelID,
                flags: packet.pointee.flags
            )
        case let .client(roomCode, peerID):
            handleClientFrame(
                frame,
                roomCode: roomCode,
                peerID: peerID,
                channel: event.channelID,
                flags: packet.pointee.flags
            )
        }
    }

    private func handleRegistration(
        _ frame: RelayPacket,
        from connection: RelayConnectionState,
        channel: UInt8
    ) {
        guard channel == 0,
              frame.peerID == 0,
              frame.payload.count <= RelayProtocol.maxControlPayloadBytes,
              frame.kind == .registerHost || frame.kind == .registerClient,
              let registration = try? decoder.decode(RelayRegistration.self, from: frame.payload),
              registration.isValid else {
            reject(connection.peer, reason: "Registrazione relay non valida")
            return
        }
        if frame.kind == .registerHost && registration.role == .host {
            registerHost(connection, requestedCode: registration.roomCode)
        } else if frame.kind == .registerClient && registration.role == .client {
            registerClient(connection, roomCode: registration.roomCode)
        } else {
            reject(connection.peer, reason: "Ruolo relay non valido")
        }
    }

    private func registerHost(_ connection: RelayConnectionState, requestedCode: String) {
        guard rooms.count < maximumRooms else {
            reject(connection.peer, reason: "Relay pieno")
            return
        }
        let roomCode: String
        if requestedCode.isEmpty {
            guard let generated = uniqueRoomCode() else {
                reject(connection.peer, reason: "Codice stanza non disponibile")
                return
            }
            roomCode = generated
        } else {
            guard RelayProtocol.isValidRoomCode(requestedCode), rooms[requestedCode] == nil else {
                reject(connection.peer, reason: "Codice stanza già usato o non valido")
                return
            }
            roomCode = requestedCode
        }
        let key = peerKey(connection.peer)
        rooms[roomCode] = RelayRoomState(hostKey: key)
        connection.role = .host(roomCode: roomCode)
        sendAccepted(roomCode: roomCode, peerID: 0, to: connection.peer)
        updateStatus()
    }

    private func registerClient(_ connection: RelayConnectionState, roomCode: String) {
        guard var room = rooms[roomCode],
              room.clientKeys.count < Self.maximumClientsPerRoom else {
            reject(connection.peer, reason: "Stanza non trovata o piena")
            return
        }
        let peerID = room.nextPeerID
        room.nextPeerID &+= 1
        room.clientKeys[peerID] = peerKey(connection.peer)
        rooms[roomCode] = room
        connection.role = .client(roomCode: roomCode, peerID: peerID)
        sendAccepted(roomCode: roomCode, peerID: peerID, to: connection.peer)
        if let hostPeer = connections[room.hostKey]?.peer {
            sendFrame(RelayPacket(kind: .clientJoined, peerID: peerID), to: hostPeer, channel: 0)
        }
        updateStatus()
    }

    private func handleHostFrame(
        _ frame: RelayPacket,
        roomCode: String,
        channel: UInt8,
        flags: UInt32
    ) {
        guard let room = rooms[roomCode] else { return }
        switch frame.kind {
        case .broadcast:
            guard frame.peerID == 0 else { return }
            for key in room.clientKeys.values {
                guard let peer = connections[key]?.peer else { continue }
                sendFrame(frame, to: peer, channel: channel, flags: forwardedFlags(flags))
            }
        case .toClient:
            guard let key = room.clientKeys[frame.peerID],
                  let peer = connections[key]?.peer else { return }
            sendFrame(frame, to: peer, channel: channel, flags: forwardedFlags(flags))
        case .disconnectClient:
            guard channel == 0,
                  let key = room.clientKeys[frame.peerID],
                  let peer = connections[key]?.peer else { return }
            enet_peer_disconnect_later(peer, 0)
        default:
            rejectRoomHost(room, reason: "Instradamento host non valido")
        }
    }

    private func handleClientFrame(
        _ frame: RelayPacket,
        roomCode: String,
        peerID: UInt32,
        channel: UInt8,
        flags: UInt32
    ) {
        guard frame.kind == .toHost, frame.peerID == 0,
              let room = rooms[roomCode],
              let hostPeer = connections[room.hostKey]?.peer else {
            rejectClient(roomCode: roomCode, peerID: peerID, reason: "Instradamento client non valido")
            return
        }
        let forwarded = RelayPacket(kind: .toHost, peerID: peerID, payload: frame.payload)
        sendFrame(forwarded, to: hostPeer, channel: channel, flags: forwardedFlags(flags))
    }

    private func sendAccepted(roomCode: String, peerID: UInt32, to peer: UnsafeMutablePointer<ENetPeer>) {
        let accepted = RelayRegistrationAccepted(roomCode: roomCode, peerID: peerID)
        guard let payload = try? encoder.encode(accepted) else { return }
        sendFrame(
            RelayPacket(kind: .registrationAccepted, peerID: peerID, payload: payload),
            to: peer,
            channel: 0
        )
    }

    private func reject(_ peer: UnsafeMutablePointer<ENetPeer>, reason: String) {
        let rejection = RelayRegistrationRejected(reason: reason)
        if let payload = try? encoder.encode(rejection) {
            sendFrame(
                RelayPacket(kind: .registrationRejected, payload: payload),
                to: peer,
                channel: 0
            )
        }
        enet_peer_disconnect_later(peer, 0)
    }

    private func rejectRoomHost(_ room: RelayRoomState, reason: String) {
        guard let peer = connections[room.hostKey]?.peer else { return }
        reject(peer, reason: reason)
    }

    private func rejectClient(roomCode: String, peerID: UInt32, reason: String) {
        guard let key = rooms[roomCode]?.clientKeys[peerID],
              let peer = connections[key]?.peer else { return }
        reject(peer, reason: reason)
    }

    private func sendFrame(
        _ frame: RelayPacket,
        to peer: UnsafeMutablePointer<ENetPeer>,
        channel: UInt8,
        flags: UInt32 = reliablePacketFlags
    ) {
        guard let host, let data = frame.encoded else { return }
        let packet = data.withUnsafeBytes { bytes in
            enet_packet_create(bytes.baseAddress, data.count, flags)
        }
        guard let packet else { return }
        if enet_peer_send(peer, channel, packet) != 0 {
            enet_packet_destroy(packet)
            return
        }
        enet_host_flush(host)
    }

    private func removeConnection(_ peer: UnsafeMutablePointer<ENetPeer>) {
        let key = peerKey(peer)
        guard let connection = connections.removeValue(forKey: key) else { return }
        switch connection.role {
        case .awaiting:
            break
        case let .host(roomCode):
            guard let room = rooms.removeValue(forKey: roomCode) else { break }
            for clientKey in room.clientKeys.values {
                if let clientPeer = connections[clientKey]?.peer {
                    enet_peer_disconnect_later(clientPeer, 0)
                }
            }
        case let .client(roomCode, peerID):
            guard var room = rooms[roomCode] else { break }
            room.clientKeys[peerID] = nil
            rooms[roomCode] = room
            if let hostPeer = connections[room.hostKey]?.peer {
                sendFrame(RelayPacket(kind: .clientLeft, peerID: peerID), to: hostPeer, channel: 0)
            }
        }
        updateStatus()
    }

    private func expirePendingRegistrations() {
        let now = DispatchTime.now().uptimeNanoseconds
        let expired = connections.values.filter {
            if case .awaiting = $0.role {
                return now &- $0.connectedAt >= Self.handshakeTimeoutNanoseconds
            }
            return false
        }
        for connection in expired {
            connections[peerKey(connection.peer)] = nil
            enet_peer_disconnect_now(connection.peer, 0)
        }
    }

    private func uniqueRoomCode() -> String? {
        for _ in 0..<32 {
            let code = RelayProtocol.makeRoomCode()
            if rooms[code] == nil { return code }
        }
        return nil
    }

    private func forwardedFlags(_ flags: UInt32) -> UInt32 {
        flags & Self.forwardedPacketFlags
    }

    private func peerKey(_ peer: UnsafeMutablePointer<ENetPeer>) -> UInt {
        UInt(bitPattern: peer)
    }

    private func updateStatus() {
        lock.lock()
        publishedRoomCount = rooms.count
        status = "Relay UDP :\(port) - \(rooms.count) stanze"
        lock.unlock()
    }

    private func setStatus(_ text: String) {
        lock.lock()
        status = text
        lock.unlock()
    }

    private func shutDown() {
        guard running || ownsRuntime else { return }
        running = false
        for connection in connections.values {
            enet_peer_disconnect_now(connection.peer, 0)
        }
        connections.removeAll()
        rooms.removeAll()
        if let host {
            enet_host_destroy(host)
            self.host = nil
        }
        if ownsRuntime {
            ownsRuntime = false
            ENetRuntime.release()
        }
        lock.lock()
        publishedRoomCount = 0
        status = "Relay offline"
        lock.unlock()
    }
}

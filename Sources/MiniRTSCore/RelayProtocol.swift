import Foundation

public enum RelayProtocol {
    public static let version = 1
    public static let defaultPort: UInt16 = 7777
    public static let roomCodeLength = 8
    public static let maxRoomCodeBytes = 12
    public static let maxControlPayloadBytes = 1_024
    public static let headerBytes = 17
    public static let maxPacketBytes = MultiplayerProtocol.maxPayloadBytes + headerBytes

    private static let roomAlphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    public static func normalizedRoomCode(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    public static func isValidRoomCode(_ value: String) -> Bool {
        let code = normalizedRoomCode(value)
        guard (6...maxRoomCodeBytes).contains(code.utf8.count) else { return false }
        return code.allSatisfy { roomAlphabet.contains($0) }
    }

    public static func makeRoomCode() -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<roomCodeLength).map { _ in
            roomAlphabet.randomElement(using: &generator) ?? "X"
        })
    }
}

public enum RelayRegistrationRole: String, Codable, Sendable {
    case host
    case client
}

public struct RelayRegistration: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var role: RelayRegistrationRole
    public var roomCode: String

    public init(
        protocolVersion: Int = RelayProtocol.version,
        role: RelayRegistrationRole,
        roomCode: String = ""
    ) {
        self.protocolVersion = protocolVersion
        self.role = role
        self.roomCode = RelayProtocol.normalizedRoomCode(roomCode)
    }

    public var isValid: Bool {
        guard protocolVersion == RelayProtocol.version else { return false }
        if role == .host && roomCode.isEmpty { return true }
        return RelayProtocol.isValidRoomCode(roomCode)
    }
}

public struct RelayRegistrationAccepted: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var roomCode: String
    public var peerID: UInt32

    public init(roomCode: String, peerID: UInt32) {
        self.protocolVersion = RelayProtocol.version
        self.roomCode = RelayProtocol.normalizedRoomCode(roomCode)
        self.peerID = peerID
    }

    public var isValid: Bool {
        protocolVersion == RelayProtocol.version && RelayProtocol.isValidRoomCode(roomCode)
    }
}

public struct RelayRegistrationRejected: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var reason: String

    public init(reason: String) {
        self.protocolVersion = RelayProtocol.version
        self.reason = reason
    }

    public var isValid: Bool {
        protocolVersion == RelayProtocol.version &&
            !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            reason.utf8.count <= MultiplayerProtocol.maxRejectionReasonBytes
    }
}

public enum RelayPacketKind: UInt8, Sendable {
    case registerHost = 1
    case registerClient = 2
    case registrationAccepted = 3
    case registrationRejected = 4
    case clientJoined = 5
    case clientLeft = 6
    case toHost = 7
    case toClient = 8
    case broadcast = 9
    case disconnectClient = 10
}

public struct RelayPacket: Equatable, Sendable {
    private static let magic: [UInt8] = [0x4D, 0x52, 0x54, 0x53, 0x52, 0x4C, 0x59, 0x31]

    public var kind: RelayPacketKind
    public var peerID: UInt32
    public var payload: Data

    public init(kind: RelayPacketKind, peerID: UInt32 = 0, payload: Data = Data()) {
        self.kind = kind
        self.peerID = peerID
        self.payload = payload
    }

    public var encoded: Data? {
        guard payload.count <= MultiplayerProtocol.maxPayloadBytes else { return nil }
        var result = Data(Self.magic)
        result.append(kind.rawValue)
        appendUInt32(peerID, to: &result)
        appendUInt32(UInt32(payload.count), to: &result)
        result.append(payload)
        return result
    }

    public init?(data: Data) {
        guard data.count >= RelayProtocol.headerBytes,
              Array(data.prefix(Self.magic.count)) == Self.magic,
              let kind = RelayPacketKind(rawValue: data[Self.magic.count]) else { return nil }
        let peerOffset = Self.magic.count + 1
        let lengthOffset = peerOffset + 4
        let peerID = Self.readUInt32(data, at: peerOffset)
        let payloadLength = Int(Self.readUInt32(data, at: lengthOffset))
        guard payloadLength <= MultiplayerProtocol.maxPayloadBytes,
              data.count == RelayProtocol.headerBytes + payloadLength else { return nil }
        self.kind = kind
        self.peerID = peerID
        self.payload = data.subdata(in: RelayProtocol.headerBytes..<data.count)
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24) |
            (UInt32(data[offset + 1]) << 16) |
            (UInt32(data[offset + 2]) << 8) |
            UInt32(data[offset + 3])
    }
}

private func appendUInt32(_ value: UInt32, to data: inout Data) {
    data.append(UInt8((value >> 24) & 0xFF))
    data.append(UInt8((value >> 16) & 0xFF))
    data.append(UInt8((value >> 8) & 0xFF))
    data.append(UInt8(value & 0xFF))
}

import CryptoKit
import Foundation

public struct Peer: Codable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let platform: String

    public init(id: String, label: String, platform: String) {
        self.id = id
        self.label = label
        self.platform = platform
    }
}

/// A device registered on the hub, as the settings screen lists it.
public struct DeviceInfo: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let platform: String
    public let online: Bool

    public init(id: String, label: String, platform: String, online: Bool) {
        self.id = id
        self.label = label
        self.platform = platform
        self.online = online
    }
}

public struct ClipText: Codable, Equatable, Sendable {
    public let id: String
    public let sha256: String
    public let text: String
    public let ts: Int64
    public var from: String?

    public init(text: String, now: Date = Date()) {
        id = UUID().uuidString.lowercased()
        sha256 = LiteBridgeCore.sha256(text)
        self.text = text
        ts = Int64(now.timeIntervalSince1970 * 1000)
    }
}

public struct OtpDetected: Codable, Equatable, Sendable {
    public let code: String
    public let sourceApp: String?
    public let ts: Int64
    public var from: String?
}

public struct FileOffer: Codable, Equatable, Sendable {
    public let id: String
    public let sha256: String
    public let filename: String
    public let mimeType: String
    public let size: Int64
    public let ts: Int64
    public var from: String?

    public init(id: String = UUID().uuidString.lowercased(), sha256: String, filename: String, mimeType: String, size: Int64, now: Date = Date()) {
        self.id = id
        self.sha256 = sha256
        self.filename = filename
        self.mimeType = mimeType
        self.size = size
        ts = Int64(now.timeIntervalSince1970 * 1000)
    }

    /// The peer chose the name, so keep only a plain last path component.
    public var safeFilename: String {
        let last = filename.split(whereSeparator: { $0 == "/" || $0 == "\\" || $0 == ":" }).last.map(String.init) ?? ""
        let cleaned = last.filter { !$0.isNewline && $0 != "\0" }.trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty || cleaned == "." || cleaned == ".." || cleaned.hasPrefix(".") ? "file-\(id.prefix(8))" : String(cleaned.prefix(200))
    }
}

public let maxFileBytes: Int64 = 50 * 1024 * 1024

/// The hub protocol this client speaks; HELLO carries the hub's.
public let protocolVersion = 2

public enum InboundFrame: Equatable, Sendable {
    case hello(protocol: Int, deviceId: String, peers: [Peer], devices: [DeviceInfo])
    case deviceJoined(Peer)
    case clipText(ClipText)
    case otp(OtpDetected)
    case fileOffer(FileOffer)
    /// Control of `target` by the device `from` began or ended; `reason` says why it ended.
    /// When it begins, `udp` names the hub's datagram relay for mouse movement.
    case controlMode(active: Bool, target: String, from: String, reason: String?, udp: UdpOffer?)

    /// Returns nil for frames this client does not handle yet or that fail validation.
    public static func parse(_ data: Data) -> InboundFrame? {
        struct Envelope: Decodable { let type: String }
        struct Hello: Decodable { let `protocol`: Int?; let deviceId: String; let peers: [Peer]; let devices: [DeviceInfo]? }
        struct Joined: Decodable { let device: Peer }
        let decoder = JSONDecoder()
        guard let envelope = try? decoder.decode(Envelope.self, from: data) else { return nil }
        switch envelope.type {
        case "HELLO":
            return (try? decoder.decode(Hello.self, from: data)).map {
                .hello(protocol: $0.protocol ?? 1, deviceId: $0.deviceId, peers: $0.peers, devices: $0.devices ?? [])
            }
        case "DEVICE_JOINED":
            return (try? decoder.decode(Joined.self, from: data)).map { .deviceJoined($0.device) }
        case "CLIP_TEXT":
            guard let clip = try? decoder.decode(ClipText.self, from: data), clip.text.utf8.count <= maxTextBytes else { return nil }
            return .clipText(clip)
        case "CLIP_FILE_OFFER":
            guard let offer = try? decoder.decode(FileOffer.self, from: data),
                  offer.id.wholeMatch(of: /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/) != nil,
                  offer.size >= 0, offer.size <= maxFileBytes else { return nil }
            return .fileOffer(offer)
        case "CONTROL_MODE":
            struct Control: Decodable { let active: Bool; let target: String; let from: String; let reason: String?; let udp: UdpOffer? }
            return (try? decoder.decode(Control.self, from: data)).map {
                .controlMode(active: $0.active, target: $0.target, from: $0.from, reason: $0.reason, udp: $0.udp)
            }
        case "OTP_DETECTED":
            guard let otp = try? decoder.decode(OtpDetected.self, from: data), otp.code.wholeMatch(of: /\d{4,8}/) != nil else { return nil }
            return .otp(otp)
        default:
            return nil
        }
    }
}

/// The hub's UDP relay for one control session: its port and the session's random token (base64).
public struct UdpOffer: Codable, Equatable, Sendable {
    public let token: String
    public let port: Int
}

public let maxTextBytes = 256 * 1024

public func encodeClipText(_ clip: ClipText) -> String {
    struct Wire: Encodable { let type = "CLIP_TEXT"; let id: String; let sha256: String; let text: String; let ts: Int64 }
    let data = try! JSONEncoder().encode(Wire(id: clip.id, sha256: clip.sha256, text: clip.text, ts: clip.ts))
    return String(decoding: data, as: UTF8.self)
}

public func encodeFileOffer(_ offer: FileOffer) -> String {
    struct Wire: Encodable {
        let type = "CLIP_FILE_OFFER"
        let id: String, sha256: String, filename: String, mimeType: String
        let size: Int64, ts: Int64
    }
    let wire = Wire(id: offer.id, sha256: offer.sha256, filename: offer.filename, mimeType: offer.mimeType, size: offer.size, ts: offer.ts)
    return String(decoding: try! JSONEncoder().encode(wire), as: UTF8.self)
}

public func encodeRename(label: String) -> String {
    String(decoding: try! JSONEncoder().encode(["type": "DEVICE_RENAME", "label": label]), as: UTF8.self)
}

public func encodeRemove(deviceID: String) -> String {
    String(decoding: try! JSONEncoder().encode(["type": "DEVICE_REMOVE", "id": deviceID]), as: UTF8.self)
}

/// Asks the hub to start or stop sending this device's input to `target`.
public func encodeControl(active: Bool, target: String) -> String {
    struct Wire: Encodable { let type = "CONTROL_MODE"; let active: Bool; let target: String }
    return String(decoding: try! JSONEncoder().encode(Wire(active: active, target: target)), as: UTF8.self)
}

/// Streams the file through SHA-256 so large files never sit in memory.
public func sha256(fileAt url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

public func sha256(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
}

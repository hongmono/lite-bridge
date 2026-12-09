import Foundation

/// What the user types (`100.x.y.z`, `host:18420`, `https://host`, a Tailscale name) turned into the hub's
/// HTTPS base URL. The hub always speaks TLS; a typed `http`/`ws` scheme is upgraded.
public struct HubAddress: Equatable, Sendable {
    public static let defaultPort = 18420
    public let base: URL

    public init?(_ text: String) {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://\(text)" }
        guard var components = URLComponents(string: text), let host = components.host, !host.isEmpty,
              ["http", "https", "ws", "wss"].contains(components.scheme ?? "") else { return nil }
        components.scheme = "https"
        if components.port == nil { components.port = Self.defaultPort }
        components.path = ""
        components.query = nil
        components.fragment = nil
        guard let url = components.url else { return nil }
        base = url
    }

    public func url(_ path: String) -> URL { base.appendingPathComponent(path) }

    public var webSocket: URL {
        var components = URLComponents(url: url("v1/ws"), resolvingAgainstBaseURL: false)!
        components.scheme = "wss"
        return components.url!
    }

    /// `host:port` for display and storage.
    public var display: String { "\(base.host ?? ""):\(base.port ?? Self.defaultPort)" }
}

extension HubAddress: Codable {
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let address = HubAddress(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad hub address \(text)"))
        }
        self = address
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(base.absoluteString)
    }
}

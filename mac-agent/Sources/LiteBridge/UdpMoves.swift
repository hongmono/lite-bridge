import Foundation
import Network

/// Sends mouse movement to the hub as UDP datagrams during one control session, so a late packet on
/// a mobile network does not hold up the ones behind it as it does on the WebSocket.
/// Datagram: token (16 bytes), kind, body. Movement goes out only after the hub echoed a hello.
@MainActor
final class UdpMoves {
    private(set) var ready = false
    private let token: Data
    private let connection: NWConnection
    private var helloTimer: Timer?

    init?(host: String, port: Int, tokenBase64: String) {
        guard let token = Data(base64Encoded: tokenBase64), token.count == 16, let port = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return nil }
        self.token = token
        connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .udp)
        connection.start(queue: .main)
        receive()
        sendHello()
        helloTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sendHello() }
        }
    }

    /// `packet` is a mouse-total input packet; the datagram is the token followed by it.
    func send(_ packet: Data) {
        connection.send(content: token + packet, completion: .idempotent)
    }

    func close() {
        helloTimer?.invalidate()
        connection.cancel()
    }

    private var hello: Data { token + Data([0x10, 1]) }

    private func sendHello() {
        connection.send(content: hello, completion: .idempotent)
    }

    private func receive() {
        connection.receiveMessage { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self, error == nil else { return }
                if data == self.hello, !self.ready {
                    self.ready = true
                    // Once the path is known, a hello every few seconds keeps it open through NAT.
                    self.helloTimer?.invalidate()
                    self.helloTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                        MainActor.assumeIsolated { self?.sendHello() }
                    }
                }
                self.receive()
            }
        }
    }
}

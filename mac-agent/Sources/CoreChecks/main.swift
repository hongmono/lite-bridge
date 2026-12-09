// Xcode is not installed here, so XCTest and swift-testing are unavailable. Run with `swift run CoreChecks`.
import Foundation
import LiteBridgeCore

var failures = 0
@MainActor func check(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition { failures += 1; print("FAIL line \(line): \(message)") }
}

let relayed = #"{"type":"CLIP_TEXT","id":"1","sha256":"x","text":"안녕","ts":5,"from":"fold8"}"#
if case .clipText(let clip) = InboundFrame.parse(Data(relayed.utf8)) {
    check(clip.text == "안녕" && clip.from == "fold8", "relayed CLIP_TEXT keeps text and sender")
} else {
    check(false, "relayed CLIP_TEXT parses")
}

for code in ["123", "123456789", "12a456"] {
    check(InboundFrame.parse(Data(#"{"type":"OTP_DETECTED","code":"\#(code)","ts":1}"#.utf8)) == nil, "OTP \(code) rejected")
}
check(InboundFrame.parse(Data(#"{"type":"OTP_DETECTED","code":"482910","sourceApp":"sms","ts":1}"#.utf8)) != nil, "6-digit OTP accepted")

let clip = ClipText(text: "hello")
check(clip.sha256 == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824", "sha256 of text")
check(InboundFrame.parse(Data(encodeClipText(clip).utf8)) == .clipText(clip), "encoded CLIP_TEXT round trips")
check(InboundFrame.parse(Data(#"{"type":"CLIP_TEXT","id":"1","sha256":"x","text":"\#(String(repeating: "a", count: maxTextBytes + 1))","ts":1}"#.utf8)) == nil, "oversized text rejected")

var guardian = EchoGuard(window: 3)
let t0 = Date(timeIntervalSince1970: 1000)
guardian.noteReceived("abc", at: t0)
check(guardian.isEcho("abc", at: t0.addingTimeInterval(2)), "echo inside window")
check(!guardian.isEcho("other", at: t0.addingTimeInterval(2)), "other hash is not an echo")
check(!guardian.isEcho("abc", at: t0.addingTimeInterval(4)), "echo expires after window")

let offerJSON = #"{"type":"CLIP_FILE_OFFER","id":"660e8400-e29b-41d4-a716-446655440111","sha256":"ab","filename":"../../.ssh/id_rsa","mimeType":"text/plain","size":12,"ts":1,"from":"fold8"}"#
if case .fileOffer(let offer) = InboundFrame.parse(Data(offerJSON.utf8)) {
    check(offer.safeFilename == "id_rsa", "path components stripped from peer filename, got \(offer.safeFilename)")
    check(offer.from == "fold8", "offer keeps sender")
} else {
    check(false, "file offer parses")
}
for (name, expected) in [("..", "file-660e8400"), (".bashrc", "file-660e8400"), ("사진 1.png", "사진 1.png"), ("a\\b\\c.pdf", "c.pdf")] {
    let offer = FileOffer(id: "660e8400-e29b-41d4-a716-446655440111", sha256: "x", filename: name, mimeType: "x", size: 1)
    check(offer.safeFilename == expected, "safeFilename(\(name)) = \(offer.safeFilename)")
}
check(InboundFrame.parse(Data(#"{"type":"CLIP_FILE_OFFER","id":"../x","sha256":"a","filename":"a","mimeType":"a","size":1,"ts":1}"#.utf8)) == nil, "offer with non-UUID id rejected")
check(InboundFrame.parse(Data(#"{"type":"CLIP_FILE_OFFER","id":"660e8400-e29b-41d4-a716-446655440111","sha256":"a","filename":"a","mimeType":"a","size":52428801,"ts":1}"#.utf8)) == nil, "offer over 50 MB rejected")
let roundTrip = FileOffer(sha256: "s", filename: "a.pdf", mimeType: "application/pdf", size: 3)
check(InboundFrame.parse(Data(encodeFileOffer(roundTrip).utf8)) == .fileOffer(roundTrip), "encoded offer round trips")

let hello = #"{"type":"HELLO","protocol":2,"deviceId":"mac","peers":[{"id":"fold8","label":"Fold8","platform":"android"}],"devices":[{"id":"mac","label":"Mac","platform":"mac","online":true},{"id":"fold8","label":"Fold8","platform":"android","online":true}]}"#
if case .hello(let version, let id, let peers, let devices) = InboundFrame.parse(Data(hello.utf8)) {
    check(version == 2 && id == "mac" && peers.count == 1 && devices.count == 2 && devices[1].online, "HELLO carries protocol and devices")
} else {
    check(false, "HELLO parses")
}
if case .hello(let version, _, _, let devices) = InboundFrame.parse(Data(#"{"type":"HELLO","deviceId":"mac","peers":[]}"#.utf8)) {
    check(version == 1 && devices.isEmpty, "v1 HELLO reads as protocol 1")
} else {
    check(false, "v1 HELLO parses")
}
check(InboundFrame.parse(Data(#"{"type":"DEVICE_JOINED","device":{"id":"tab","label":"Tab","platform":"android"}}"#.utf8)) == .deviceJoined(Peer(id: "tab", label: "Tab", platform: "android")), "DEVICE_JOINED parses")

for (text, expected) in [
    ("100.64.0.1", "https://100.64.0.1:18420"),
    ("ws://100.64.0.1:18420", "https://100.64.0.1:18420"),
    ("https://hub.tail1.ts.net:443/v1/ws", "https://hub.tail1.ts.net:443"),
    (" mac.tail1.ts.net ", "https://mac.tail1.ts.net:18420"),
] {
    check(HubAddress(text)?.base.absoluteString == expected, "HubAddress(\(text)) = \(HubAddress(text)?.base.absoluteString ?? "nil")")
}
check(HubAddress("100.64.0.1")?.webSocket.absoluteString == "wss://100.64.0.1:18420/v1/ws", "websocket URL")
check(HubAddress("") == nil && HubAddress("ftp://x") == nil, "bad addresses rejected")

print(failures == 0 ? "all core checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)

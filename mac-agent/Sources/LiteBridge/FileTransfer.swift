import AppKit
import LiteBridgeCore
import UniformTypeIdentifiers

/// A file ready to upload, already on disk in the cache.
struct PreparedFile: Sendable {
    let url: URL
    let filename: String
    let mimeType: String
    let size: Int64
    let sha256: String
}

enum TransferError: LocalizedError {
    case tooLarge(Int64)
    case http(Int)
    case hashMismatch

    var errorDescription: String? {
        switch self {
        case .tooLarge(let size): "50MB를 넘는 파일은 보내지 않습니다 (\(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)))"
        case .http(let status): "허브 응답 \(status)"
        case .hashMismatch: "받은 파일의 해시가 맞지 않습니다"
        }
    }
}

/// Disk side of file sync: the cache folder, zipping, hashing and HTTP transfers. Nothing here touches the pasteboard.
enum FileTransfer {
    static let cacheRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("LiteBridge", isDirectory: true)

    static func newSlot() throws -> URL {
        let slot = cacheRoot.appendingPathComponent(UUID().uuidString.lowercased(), isDirectory: true)
        try FileManager.default.createDirectory(at: slot, withIntermediateDirectories: true)
        return slot
    }

    /// One plain file goes as is; several files or a folder go as one zip.
    static func prepare(fileURLs: [URL]) throws -> PreparedFile {
        let single = fileURLs.count == 1 && !((try? fileURLs[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false)
        if single { return try describe(fileURLs[0]) }
        let slot = try newSlot()

        let bundleName = fileURLs.count == 1 ? fileURLs[0].lastPathComponent : "파일 \(fileURLs.count)개"
        let staging = slot.appendingPathComponent(bundleName, isDirectory: true)
        let source: URL
        if fileURLs.count == 1 {
            source = fileURLs[0]
        } else {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            for url in fileURLs { try FileManager.default.copyItem(at: url, to: staging.appendingPathComponent(url.lastPathComponent)) }
            source = staging
        }
        let zip = slot.appendingPathComponent("\(bundleName).zip")
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .forUploading, error: &coordinationError) { zipped in
            do { try FileManager.default.copyItem(at: zipped, to: zip) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }
        if fileURLs.count > 1 { try? FileManager.default.removeItem(at: staging) }
        return try describe(zip)
    }

    static func prepare(png: Data) throws -> PreparedFile {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let url = try newSlot().appendingPathComponent("이미지-\(formatter.string(from: Date())).png")
        try png.write(to: url)
        return try describe(url)
    }

    static func describe(_ url: URL) throws -> PreparedFile {
        let size = Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        guard size <= maxFileBytes else { throw TransferError.tooLarge(size) }
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        // APFS hands names back decomposed (NFD); peers compare and display composed Korean.
        let filename = url.lastPathComponent.precomposedStringWithCanonicalMapping
        return PreparedFile(url: url, filename: filename, mimeType: mime, size: size, sha256: try sha256(fileAt: url))
    }

    static func upload(_ file: PreparedFile, as id: String, request: URLRequest, session: URLSession) async throws {
        var request = request
        request.httpMethod = "POST"
        let (_, response) = try await session.upload(for: request, fromFile: file.url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw TransferError.http(status) }
    }

    /// Downloads into a fresh cache slot under the sanitized name and checks the hash.
    static func download(_ offer: FileOffer, request: URLRequest, session: URLSession) async throws -> URL {
        let (temporary, response) = try await session.download(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw TransferError.http(status) }
        let destination = try newSlot().appendingPathComponent(offer.safeFilename)
        try FileManager.default.moveItem(at: temporary, to: destination)
        guard try sha256(fileAt: destination) == offer.sha256 else {
            try? FileManager.default.removeItem(at: destination)
            throw TransferError.hashMismatch
        }
        return destination
    }

    /// Drops cache slots older than 24 hours, then the oldest ones until the cache fits in 500 MB.
    static func prune(now: Date = Date()) {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .totalFileAllocatedSizeKey]
        guard let slots = try? FileManager.default.contentsOfDirectory(at: cacheRoot, includingPropertiesForKeys: Array(keys)) else { return }
        var live: [(url: URL, date: Date, size: Int)] = []
        for slot in slots {
            let date = (try? slot.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
            if now.timeIntervalSince(date) > 24 * 3600 {
                try? FileManager.default.removeItem(at: slot)
                continue
            }
            let size = (FileManager.default.enumerator(at: slot, includingPropertiesForKeys: Array(keys))?.allObjects as? [URL] ?? [])
                .reduce(0) { $0 + ((try? $1.resourceValues(forKeys: keys).totalFileAllocatedSize) ?? 0) }
            live.append((slot, date, size))
        }
        var total = live.reduce(0) { $0 + $1.size }
        for slot in live.sorted(by: { $0.date < $1.date }) where total > 500 * 1024 * 1024 {
            try? FileManager.default.removeItem(at: slot.url)
            total -= slot.size
        }
    }
}

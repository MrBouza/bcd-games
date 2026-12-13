// Fork of BCD (MrBouza/bcd-games), 2026-12-12. Not the official BCD.
// GPL-3.0-or-later. The xz loop follows WineMono.swift's WineMonoInstaller.unpack (BCD); the tar reader
// below is written for this file and adds symbolic links, long link names and file modes.
//
// Wine Linux, step 2: the Linux runtime the engine's games run in, downloaded on the device instead of
// copied from a Mac. It is Zagrios's public Voile release v26.3.0-25 (GPL and other free licences, listed
// in its licenses/ folder): its linux/root (a Debian userland, 1.4 GB unpacked) and linux/windows
// (Neptune's d3d11, dxgi and d3d12 for the game's prefix). v26.3.0-25 is the release whose Neptune matches
// the renderer inside Madeira 0.2.181-eac's ObeliskCore (built 16 Nov, between -25 of 9 Nov and -26 of
// 19 Nov; Madeira saw -26's DLLs stop Rocket League on its first image). Pinned by size and SHA-256
// (Voile's voile-feed.json).

import Foundation
import Compression
import CryptoKit
import SwiftUI

enum ObeliskLinuxRuntimePin {
    static let version = "v26.3.0-25"
    static let url = URL(string: "https://github.com/Zagrios/Voile/releases/download/v26.3.0-25/voile-v26.3.0-25.tar.xz")!
    static let size: Int64 = 505_893_964
    static let sha256 = "7dc0785255779b0aefdbf22da4eea3a49665799ef7c8239fc6653b07b8ad9d6a"
    /// Free space asked for before the download: the archive, the unpacked root and some margin.
    static let neededFree: Int64 = 3 * 1_073_741_824
}

enum ObeliskLinuxRuntimeError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

/// Where the runtime lives: Application Support/ObeliskLinux/runtime/{root,windows}, with runtime/root.etat
/// reading "complète" once unpacked (the same layout and state file as Madeira's cable copy).
enum ObeliskLinuxRuntimeFiles {
    static var support: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ObeliskLinux", isDirectory: true)
    }
    static var runtime: URL { support.appendingPathComponent("runtime", isDirectory: true) }
    static var root: URL { runtime.appendingPathComponent("root", isDirectory: true) }
    static var windows: URL { runtime.appendingPathComponent("windows", isDirectory: true) }
    static var state: URL { runtime.appendingPathComponent("root.etat") }
    static var versionFile: URL { runtime.appendingPathComponent("runtime.json") }

    static var installed: Bool {
        ((try? String(contentsOf: state, encoding: .utf8)) ?? "").hasPrefix("complète")
            && FileManager.default.fileExists(atPath: windows.appendingPathComponent("d3d11.dll").path)
    }
    static var installedVersion: String? {
        guard installed, let data = try? Data(contentsOf: versionFile),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["version"] as? String
    }
    static func freeBytes() -> Int64? {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let important = values.volumeAvailableCapacityForImportantUsage { return important }
        guard let attributes = try? FileManager.default.attributesOfFileSystem(forPath: url.path),
              let count = attributes[.systemFreeSize] as? NSNumber else { return nil }
        return count.int64Value
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Unpacks the downloaded archive: linux/root and linux/windows only, into a staging folder that becomes
    /// the runtime once complete. The mount points the engine needs are made in the root.
    static func install(archive: URL, progress: @escaping (Double) -> Void) throws {
        let fm = FileManager.default
        let staging = support.appendingPathComponent("runtime.partial", isDirectory: true)
        if fm.fileExists(atPath: staging.path) { try fm.removeItem(at: staging) }
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        let unpackedGuess = 1_600_000_000.0
        let files = try ObeliskTarXZ.unpack(archive: archive, into: staging, select: { path in
            // voile-<version>/linux/root/... -> root/..., voile-<version>/linux/windows/... -> windows/...
            var parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 3, parts[1] == "linux", parts[2] == "root" || parts[2] == "windows" else { return nil }
            parts.removeFirst(2)
            return parts.joined(separator: "/")
        }, progress: { bytes in progress(min(0.99, Double(bytes) / unpackedGuess)) })
        let root = staging.appendingPathComponent("root", isDirectory: true)
        guard fm.fileExists(atPath: root.appendingPathComponent("usr/bin").path),
              fm.fileExists(atPath: staging.appendingPathComponent("windows/d3d11.dll").path) else {
            throw ObeliskLinuxRuntimeError.message("The runtime archive did not hold a Linux root and Neptune's DLLs.")
        }
        // Every folder a mount goes to must exist in the root (Obelisk's linux_engine.rs: Wine's CreateProcess lists them).
        for folder in ["opt/wine", "opt/game", "opt/neptune", "home/user", "run/obelisk", "tmp"] {
            try fm.createDirectory(at: root.appendingPathComponent(folder, isDirectory: true), withIntermediateDirectories: true)
        }
        let json = try JSONSerialization.data(withJSONObject: ["version": ObeliskLinuxRuntimePin.version, "files": files,
                                                               "installed": ISO8601DateFormatter().string(from: Date())])
        try json.write(to: staging.appendingPathComponent("runtime.json"))
        if fm.fileExists(atPath: runtime.path) { try fm.removeItem(at: runtime) }
        try fm.moveItem(at: staging, to: runtime)
        try "complète \(ObeliskLinuxRuntimePin.version)\n".write(to: state, atomically: true, encoding: .utf8)
        progress(1)
    }

    static func remove() throws {
        let fm = FileManager.default
        for url in [runtime, support.appendingPathComponent("runtime.partial"), support.appendingPathComponent("runtime-download.tar.xz")]
        where fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
    }
}

/// A streaming .tar.xz reader: directories, regular files, symbolic links, GNU long names and pax paths.
enum ObeliskTarXZ {
    @discardableResult
    static func unpack(archive: URL, into destination: URL, select: @escaping (String) -> String?,
                       progress: (Int64) -> Void) throws -> Int {
        let input = try FileHandle(forReadingFrom: archive)
        defer { try? input.close() }
        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0,
                                        src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK else {
            throw ObeliskLinuxRuntimeError.message("BCD couldn't start the xz decoder.")
        }
        defer { compression_stream_destroy(&stream) }
        let inCap = 1 << 20, outCap = 1 << 20
        let inBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: inCap)
        let outBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: outCap)
        defer { inBuf.deallocate(); outBuf.deallocate() }
        var tar = ObeliskTarReader(destination: destination, select: select)
        var inputDone = false, finished = false, read: Int64 = 0
        while !finished {
            if stream.src_size == 0 && !inputDone {
                let chunk = try input.read(upToCount: inCap) ?? Data()
                if chunk.isEmpty { inputDone = true } else {
                    chunk.copyBytes(to: inBuf, count: chunk.count)
                    stream.src_ptr = UnsafePointer(inBuf)
                    stream.src_size = chunk.count
                }
            }
            stream.dst_ptr = outBuf
            stream.dst_size = outCap
            let status = compression_stream_process(&stream, inputDone ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
            let produced = outCap - stream.dst_size
            if produced > 0 {
                try tar.consume(UnsafeBufferPointer(start: outBuf, count: produced))
                read += Int64(produced)
                progress(read)
            }
            switch status {
            case COMPRESSION_STATUS_END: finished = true
            case COMPRESSION_STATUS_OK:
                if inputDone && produced == 0 && stream.src_size == 0 {
                    throw ObeliskLinuxRuntimeError.message("The download is incomplete.")
                }
            default: throw ObeliskLinuxRuntimeError.message("The download isn't an xz archive BCD can read.")
            }
        }
        try tar.finish()
        return tar.files
    }
}

private struct ObeliskTarReader {
    let destination: URL
    let select: (String) -> String?
    private(set) var files = 0
    private var header = [UInt8]()
    private var remaining: Int64 = 0
    private var padding: Int64 = 0
    private var sink: FileHandle?
    private var sinkPath: String?
    private var sinkMode: mode_t = 0o644
    private var collecting: UInt8 = 0
    private var collected = [UInt8]()
    private var nextName: String?
    private var nextLink: String?
    private var zeroBlocks = 0

    init(destination: URL, select: @escaping (String) -> String?) { self.destination = destination; self.select = select }

    mutating func consume(_ bytes: UnsafeBufferPointer<UInt8>) throws {
        var i = 0
        while i < bytes.count {
            if zeroBlocks >= 2 { return }
            if remaining > 0 {
                let n = Int(min(remaining, Int64(bytes.count - i)))
                let slice = UnsafeBufferPointer(rebasing: bytes[i..<(i + n)])
                if let sink { try sink.write(contentsOf: Data(slice)) }
                else if collecting != 0 { collected.append(contentsOf: slice) }
                remaining -= Int64(n); i += n
                if remaining == 0 { try endData() }
                continue
            }
            if padding > 0 {
                let n = Int(min(padding, Int64(bytes.count - i)))
                padding -= Int64(n); i += n
                continue
            }
            let n = min(512 - header.count, bytes.count - i)
            header.append(contentsOf: bytes[i..<(i + n)]); i += n
            if header.count == 512 { try beginEntry(); header.removeAll(keepingCapacity: true) }
        }
    }

    mutating func finish() throws {
        guard remaining == 0 else { throw ObeliskLinuxRuntimeError.message("The archive stops partway through a file.") }
        try closeSink()
    }

    private func field(_ start: Int, _ length: Int) -> String {
        String(decoding: header[start..<(start + length)].prefix { $0 != 0 }, as: UTF8.self)
    }
    private func octal(_ start: Int, _ length: Int) throws -> Int64 {
        let text = field(start, length).trimmingCharacters(in: CharacterSet(charactersIn: " \0"))
        if text.isEmpty { return 0 }
        guard let value = Int64(text, radix: 8) else { throw ObeliskLinuxRuntimeError.message("One of the archive's headers is damaged.") }
        return value
    }

    /// A path inside the destination, or nil: never absolute, never through "..".
    private func target(_ name: String) -> URL? {
        guard let relative = select(name), !relative.isEmpty else { return nil }
        let parts = relative.split(separator: "/", omittingEmptySubsequences: true)
        guard !relative.hasPrefix("/"), !parts.contains(".."), !parts.contains(".") else { return nil }
        return destination.appendingPathComponent(relative)
    }

    private mutating func beginEntry() throws {
        if header.allSatisfy({ $0 == 0 }) { zeroBlocks += 1; return }
        zeroBlocks = 0
        let size = try octal(124, 12)
        let type = header[156]
        let mode = mode_t(try octal(100, 8) & 0o7777)
        var name = field(0, 100)
        var link = field(157, 100)
        if Array(header[257..<263]) == Array("ustar\0".utf8) || Array(header[257..<263]) == Array("ustar ".utf8) {
            let prefix = field(345, 155)
            if !prefix.isEmpty && Array(header[257..<263]) == Array("ustar\0".utf8) { name = prefix + "/" + name }
        }
        if let long = nextName { name = long; nextName = nil }
        if let long = nextLink { link = long; nextLink = nil }
        remaining = size
        padding = (512 - size % 512) % 512
        collecting = 0
        let fm = FileManager.default
        switch type {
        case UInt8(ascii: "L"), UInt8(ascii: "K"), UInt8(ascii: "x"):
            collecting = type; collected.removeAll(keepingCapacity: true)
        case UInt8(ascii: "g"):
            break
        case UInt8(ascii: "5"):
            if let url = target(name) { try fm.createDirectory(at: url, withIntermediateDirectories: true) }
        case UInt8(ascii: "2"):
            if let url = target(name) {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? url.checkResourceIsReachable()) == true || (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil {
                    try? fm.removeItem(at: url)
                }
                try fm.createSymbolicLink(atPath: url.path, withDestinationPath: link)
                files += 1
            }
        case UInt8(ascii: "1"):
            // A hard link becomes a copy of a file already written (none in Voile's root; kept for safety).
            if let url = target(name), let source = target(link), fm.fileExists(atPath: source.path) {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: url)
                try fm.copyItem(at: source, to: url)
                files += 1
            }
        case UInt8(ascii: "0"), 0, UInt8(ascii: "7"):
            if let url = target(name) {
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.removeItem(at: url)
                guard fm.createFile(atPath: url.path, contents: nil) else {
                    throw ObeliskLinuxRuntimeError.message("BCD couldn't write \(url.lastPathComponent).")
                }
                sink = try FileHandle(forWritingTo: url)
                sinkPath = url.path
                sinkMode = mode == 0 ? 0o644 : mode
                files += 1
            }
        default:
            break
        }
        if remaining == 0 { try endData() }
    }

    private mutating func closeSink() throws {
        if let sink { try sink.close(); self.sink = nil }
        if let sinkPath { chmod(sinkPath, sinkMode); self.sinkPath = nil }
    }

    private mutating func endData() throws {
        try closeSink()
        switch collecting {
        case UInt8(ascii: "L"): nextName = String(decoding: collected.prefix { $0 != 0 }, as: UTF8.self)
        case UInt8(ascii: "K"): nextLink = String(decoding: collected.prefix { $0 != 0 }, as: UTF8.self)
        case UInt8(ascii: "x"):
            for record in String(decoding: collected, as: UTF8.self).split(separator: "\n") {
                guard let space = record.firstIndex(of: " ") else { continue }
                let pair = record[record.index(after: space)...]
                if pair.hasPrefix("path=") { nextName = String(pair.dropFirst(5)) }
                if pair.hasPrefix("linkpath=") { nextLink = String(pair.dropFirst(9)) }
            }
        default: break
        }
        collecting = 0
    }
}

/// The runtime on this device: download, unpack, remove. Shown on the Wine Linux page.
@MainActor final class ObeliskLinuxRuntimeModel: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = ObeliskLinuxRuntimeModel()

    enum Phase: Equatable { case idle, downloading(Double), verifying, installing(Double) }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var installed = ObeliskLinuxRuntimeFiles.installed
    @Published var error: String?
    private var session: URLSession?

    var busy: Bool { phase != .idle }
    var statusText: String {
        switch phase {
        case .downloading(let f): return String(format: "Downloading %.0f %% of 506 MB…", f * 100)
        case .verifying: return "Checking the download…"
        case .installing(let f): return String(format: "Unpacking %.0f %%…", f * 100)
        case .idle:
            if let version = ObeliskLinuxRuntimeFiles.installedVersion { return "Installed (\(version))" }
            return installed ? "Installed" : "Not installed"
        }
    }

    func refresh() { installed = ObeliskLinuxRuntimeFiles.installed }

    func install() {
        guard !busy else { return }
        error = nil
        if let free = ObeliskLinuxRuntimeFiles.freeBytes(), free < ObeliskLinuxRuntimePin.neededFree {
            error = String(format: "The Linux runtime needs about 3 GB free while it installs (2 GB once installed). %.1f GB is free.",
                           Double(free) / 1_073_741_824)
            return
        }
        phase = .downloading(0)
        LogStore.shared.log("[obelisk-linux] runtime \(ObeliskLinuxRuntimePin.version) download starting")
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForResource = 60 * 60
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        self.session = session
        session.downloadTask(with: ObeliskLinuxRuntimePin.url).resume()
    }

    func remove() {
        guard !busy else { return }
        do { try ObeliskLinuxRuntimeFiles.remove(); error = nil } catch { self.error = error.localizedDescription }
        refresh()
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let fraction = Double(totalBytesWritten) / Double(ObeliskLinuxRuntimePin.size)
        Task { @MainActor in if case .downloading = self.phase { self.phase = .downloading(min(1, fraction)) } }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file at `location` is gone once this returns: move it first.
        let archive = ObeliskLinuxRuntimeFiles.support.appendingPathComponent("runtime-download.tar.xz")
        var moveError: Error?
        do {
            try FileManager.default.createDirectory(at: ObeliskLinuxRuntimeFiles.support, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: archive)
            try FileManager.default.moveItem(at: location, to: archive)
        } catch { moveError = error }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        Task { @MainActor in
            if let moveError { self.fail(moveError.localizedDescription); return }
            guard status == 200 else { self.fail("The download failed (HTTP \(status))."); return }
            self.unpack(archive)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        Task { @MainActor in self.fail("The download failed: \(error.localizedDescription)") }
    }

    private func unpack(_ archive: URL) {
        session?.finishTasksAndInvalidate(); session = nil
        phase = .verifying
        Task.detached(priority: .userInitiated) {
            do {
                let size = (try? FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? NSNumber)?.int64Value ?? 0
                guard size == ObeliskLinuxRuntimePin.size, try ObeliskLinuxRuntimeFiles.sha256(of: archive) == ObeliskLinuxRuntimePin.sha256 else {
                    throw ObeliskLinuxRuntimeError.message("The download does not match Voile \(ObeliskLinuxRuntimePin.version) (size or SHA-256).")
                }
                await MainActor.run { self.phase = .installing(0) }
                try ObeliskLinuxRuntimeFiles.install(archive: archive) { fraction in
                    Task { @MainActor in if case .installing = self.phase { self.phase = .installing(fraction) } }
                }
                try? FileManager.default.removeItem(at: archive)
                await MainActor.run {
                    LogStore.shared.log("[obelisk-linux] runtime \(ObeliskLinuxRuntimePin.version) installed")
                    self.phase = .idle
                    self.refresh()
                }
            } catch {
                try? FileManager.default.removeItem(at: archive)
                await MainActor.run { self.fail(error.localizedDescription) }
            }
        }
    }

    private func fail(_ message: String) {
        session?.invalidateAndCancel(); session = nil
        phase = .idle
        error = message
        LogStore.shared.log("[obelisk-linux] runtime install failed: \(message)", level: .error)
        refresh()
    }
}

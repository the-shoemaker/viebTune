import CoreML
import CryptoKit
import Foundation
import Observation

/// The networks that tell voices from instruments, both MIT licensed. They're downloaded once and run on this device only.
/// A small one that's done almost at once: UVR-MDX-NET Voc FT, converted for Core ML. And a big one that hears more, for what comes after:
/// Mel-Band RoFormer (Kim Vocal), converted for Core AI.
@MainActor @Observable
final class KaraokeModel: NSObject {
    static let shared = KaraokeModel()

    enum State: Equatable { case unsupported, missing, downloading(Double), ready, failed(String) }
    /// The small one. Karaoke works as soon as it's there.
    private(set) var state = State.missing
    /// The big one.
    private(set) var fine = State.missing

    private nonisolated static let fineSize: Int64 = 492_607_623, quickSize: Int64 = 33_494_078
    static var size: Int64 { quickSize + (shared.fine == .unsupported ? 0 : fineSize) }
    nonisolated static let quickFile = file.deletingLastPathComponent().appendingPathComponent("Quick.mlmodelc", isDirectory: true)
    private nonisolated static let quickSource = "https://huggingface.co/gyoom/UVR-MDX-CoreML/resolve/aa27ab16896fdb298cdb73cceb76c950e7580c00/UVR-MDX-NET-Voc_FT.mlpackage/"
    private nonisolated static let quickParts = [
        ("Manifest.json", "966971d49a91cbd9d43d15e40ca61e95aac72fcfe0e0acd3ece5df9818680b34"),
        ("Data/com.apple.CoreML/model.mlmodel", "bdd6a5c0b2d3d9eae431f82a58e194c43f08cc3f9da664fdb4daa9d7c4b9bc43"),
        ("Data/com.apple.CoreML/weights/weight.bin", "ee8aeba2251618d8248bfc3bbad49bb5d3b3ee0b6caa47182e08f2e5e3131c22")]
    nonisolated static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("\(AppInfo.folder)/Models/Vocals.aimodel", isDirectory: true)
    private nonisolated static let source = "https://huggingface.co/mlboydaisuke/MelBandRoformer-Vocal-CoreAI/resolve/06f257a0d1d2ee4938595f872a23e9fc4c3fc97d/mbr_full_fp16.aimodel/"
    private nonisolated static let fineParts = [
        ("main.hash", "19e99a1edadeb02958faa9c0278f33fdd3bcb6b5434d9d6db6ab4fa9310880a5"),
        ("metadata.json", "a35924c8333f41c01167b5427176f6dcc3f787719feb7da134b99358578e763e"),
        ("main.mlirb", "bee41aeed2beefaa413bc1531f7dd3aa787655f8053364617fbce76a378e487f")]

    private var work: Task<Void, Never>?

    private override init() {
        super.init()
        check()
        // From before there was a small one.
        if fine == .ready, state == .missing { download() }
    }

    private func check() {
        func there(_ file: URL) -> State { FileManager.default.fileExists(atPath: file.path) ? .ready : .missing }
        state = there(Self.quickFile.appendingPathComponent("weights/weight.bin"))
        #if canImport(CoreAI)
        guard #available(macOS 27, iOS 27, *) else { fine = .unsupported; return }
        fine = there(Self.file.appendingPathComponent("main.mlirb"))
        #else
        fine = .unsupported
        #endif
    }

    func download() {
        guard work == nil else { return }
        if state != .ready { state = .downloading(0) }
        work = Task {
            defer { work = nil }
            if state != .ready {
                do { try await getQuick(); state = .ready; Karaoke.shared.modelArrived() }
                catch { state = Self.told(error); return }
            }
            if fine != .ready, fine != .unsupported {
                fine = .downloading(0)
                do { try await getFine(); fine = .ready; Karaoke.shared.settingChanged() } catch { fine = Self.told(error) }
            }
        }
    }

    private static func told(_ error: Error) -> State { Task.isCancelled ? .missing : .failed(say("The download didn’t work. \(error.localizedDescription)")) }

    private func fetch(_ address: String, to place: URL, size: Int64, digest: String, _ report: @escaping @MainActor (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        let (file, response) = try await URLSession.shared.download(from: URL(string: address)!, delegate: Progress(size) { share in Task { @MainActor in report(share) } })
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        try FileManager.default.moveItem(at: file, to: place)
        guard try await Self.hash(place) == digest else { throw URLError(.cannotDecodeContentData) }
        try Task.checkCancellation()
    }

    /// In place of what was there, and not in backups.
    private func keep(_ new: URL, as file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: new, to: file)
        var target = file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    private func getQuick() async throws {
        let parts = Self.file.deletingLastPathComponent().appendingPathComponent("download-\(UUID().uuidString).mlpackage", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: parts) }
        for (name, digest) in Self.quickParts {
            try await fetch(Self.quickSource + name, to: parts.appendingPathComponent(name), size: Self.quickSize, digest: digest) { share in
                if name.hasSuffix(".bin"), case .downloading = self.state { self.state = .downloading(share) }
            }
        }
        try keep(try await MLModel.compileModel(at: parts), as: Self.quickFile)
    }

    private func getFine() async throws {
        let parts = Self.file.deletingLastPathComponent().appendingPathComponent("download-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: parts) }
        for (name, digest) in Self.fineParts {
            let big = name == "main.mlirb"
            try await fetch(Self.source + name, to: parts.appendingPathComponent(name), size: Self.fineSize, digest: digest) { share in
                if big, case .downloading = self.fine { self.fine = .downloading(share) }
            }
        }
        try keep(parts, as: Self.file)
    }

    func cancel() { work?.cancel() }

    func delete() {
        work?.cancel()
        Karaoke.shared.turnOff()
        for file in [Self.file, Self.quickFile] { try? FileManager.default.removeItem(at: file) }
        check()
    }

    private nonisolated static func hash(_ file: URL) async throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 4 << 20), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private final class Progress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let size: Int64, report: @Sendable (Double) -> Void
        private var last = 0.0
        init(_ size: Int64, _ report: @escaping @Sendable (Double) -> Void) { self.size = size; self.report = report }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            let share = Double(totalBytesWritten) / Double(size)
            if share - last > 0.005 { last = share; report(min(share, 1)) }
        }
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
    }
}

import CoreServices
import Foundation

@MainActor
final class RepositoryMonitor {
    private var stream: FSEventStreamRef?
    private var pending: Task<Void, Never>?
    private let changed: @MainActor () -> Void

    static func relevant(_ path: String) -> Bool {
        if path.hasSuffix(".lock") || path.contains("/.git/objects/") || path.contains("/.git/logs/") { return false }
        guard let range = path.range(of: "/.git/") else { return true }
        let file = path[range.upperBound...]
        return file.hasPrefix("refs/") || ["HEAD", "index", "packed-refs", "MERGE_HEAD", "CHERRY_PICK_HEAD"].contains(file)
    }

    private final class Target {
        weak var monitor: RepositoryMonitor?
    }

    init(path: String, changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        let target = Target()
        target.monitor = self
        var paths = [path]
        let marker = URL(fileURLWithPath: path).appendingPathComponent(".git")
        if let text = try? String(contentsOf: marker, encoding: .utf8), text.hasPrefix("gitdir: ") {
            let dir = URL(fileURLWithPath: String(text.dropFirst(8)).trimmingCharacters(in: .newlines),
                          relativeTo: marker.deletingLastPathComponent()).standardizedFileURL
            paths.append(dir.path)
            if let common = try? String(contentsOf: dir.appendingPathComponent("commondir"), encoding: .utf8) {
                paths.append(dir.appendingPathComponent(common.trimmingCharacters(in: .newlines)).standardizedFileURL.appendingPathComponent("refs").path)
            }
        }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(target).toOpaque(),
            retain: { pointer in
                _ = Unmanaged<Target>.fromOpaque(pointer!).retain()
                return pointer
            }, release: { pointer in Unmanaged<Target>.fromOpaque(pointer!).release() }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, raw, flags, _ in
            guard let info else { return }
            let target = Unmanaged<Target>.fromOpaque(info).takeUnretainedValue()
            let names = raw.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            MainActor.assumeIsolated {
                for i in 0..<count {
                    if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 ||
                        RepositoryMonitor.relevant(String(cString: names[i])) {
                        target.monitor?.schedule()
                        return
                    }
                }
            }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let stream = withExtendedLifetime(target, {
            FSEventStreamCreate(nil, callback, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags)
        }) else { return }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, .main)
        if !FSEventStreamStart(stream) { stop() }
    }

    private func schedule() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { self?.changed() }
        }
    }

    func stop() {
        pending?.cancel()
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

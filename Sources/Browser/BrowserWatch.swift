import CoreServices
import Foundation

// Stream registration and teardown can block in the filesystem daemon.
// Serialize the shared registry, callbacks and subscription lifetimes here.
private let streamQueue = DispatchQueue(label: "phoshor.browser.streams", qos: .utility)

// Keep the callback alive until FSEvents releases its context, even during a tab switch.
private final class DirectoryStream {
    private final class Handler {
        var listeners = [UUID: ([String]) -> Void]()
    }

    private let stream: FSEventStreamRef
    private let handler = Handler()
    func subscribe(_ id: UUID, _ changed: @escaping ([String]) -> Void) { handler.listeners[id] = changed }
    func unsubscribe(_ id: UUID) { handler.listeners[id] = nil }

    init?(paths: [String]) {
        let handler = self.handler
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: {
                _ = Unmanaged<Handler>.fromOpaque($0!).retain(); return $0
            },
            release: { Unmanaged<Handler>.fromOpaque($0!).release() }, copyDescription: nil)
        let flags =
            kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents
            | kFSEventStreamCreateFlagWatchRoot
        guard
            let stream = withExtendedLifetime(
                handler,
                {
                    FSEventStreamCreate(
                        nil,
                        { _, info, count, rawPaths, flags, _ in
                            guard let info, !(count == 1 && flags[0] == kFSEventStreamEventFlagHistoryDone) else {
                                return
                            }
                            let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
                            let rescan = UInt32(
                                kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged)
                            let all = (0..<count).contains { flags[$0] & rescan != 0 }
                            let paths = Unmanaged<CFArray>.fromOpaque(rawPaths).takeUnretainedValue() as? [String]
                            for changed in handler.listeners.values { changed(all ? [] : paths ?? []) }
                        }, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25,
                        UInt32(flags))
                })
        else { return nil }
        FSEventStreamSetDispatchQueue(stream, streamQueue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    deinit {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

private final class Subscription {
    // Windows watching the same root share the recursive stream. The visible
    // directories and their supplemental descriptors are specific to each view.
    private static let streams = NSMapTable<NSArray, DirectoryStream>(
        keyOptions: .strongMemory, valueOptions: .weakMemory)
    private let shared: DirectoryStream
    private let id = UUID()

    init?(paths: [String], changed: @escaping ([String]) -> Void) {
        let key = paths as NSArray
        if let existing = Self.streams.object(forKey: key) {
            shared = existing
        } else {
            guard let stream = DirectoryStream(paths: paths) else { return nil }
            shared = stream
            Self.streams.setObject(stream, forKey: key)
        }
        shared.subscribe(id, changed)
    }

    deinit { shared.unsubscribe(id) }
}

// Supplemental notifications stay independent of recursive stream startup.
private let fileQueue = DispatchQueue(label: "phoshor.browser.files", qos: .utility)

private final class FileNotifications {
    // Local directory notifications also work on volumes that delay recursive events.
    private var sources = [String: DispatchSourceFileSystemObject]()
    func update(_ tree: BrowserTree, visible: Bool, changed: @escaping ([String]) -> Void) {
        var targets = tree.directories
        if visible && tree.repository != nil {
            // Directory writes cover atomic saves. File writes cover in-place edits.
            // Bound supplemental descriptors and leave deeper paths to FSEvents.
            for folder in tree.children.keys.sorted(by: { $0.path < $1.path }) {
                for entry in tree.children[folder] ?? [] where !entry.deleted && !entry.ignored {
                    if targets.count >= 64 { break }
                    targets.insert(entry.url.path)
                }
            }
        }
        for path in sources.keys where !targets.contains(path) {
            sources.removeValue(forKey: path)?.cancel()
        }
        for path in targets where sources[path] == nil {
            let fd = open(path, O_EVTONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .revoke, .attrib], queue: fileQueue)
            source.setCancelHandler { close(fd) }
            source.setEventHandler { [weak self] in
                guard let self, let current = self.sources[path] else { return }
                if !current.data.isDisjoint(with: [.rename, .delete, .revoke]) {
                    self.sources.removeValue(forKey: path)?.cancel()
                }
                changed([path])
            }
            sources[path] = source
            source.resume()
        }
    }

    func stop() {
        for source in sources.values { source.cancel() }
        sources.removeAll()
    }
}

final class BrowserWatch {
    private final class Registration {
        var subscription: Subscription?
    }
    private let registration = Registration()
    private let files = FileNotifications()
    private var scheduled = false
    let paths: [String]

    init(paths: [String]) { self.paths = paths }

    // Only deliver to a browser while this particular watch is still installed.
    private func delivery(_ changed: @escaping ([String]) -> Void) -> ([String]) -> Void {
        { [weak self] paths in
            DispatchQueue.main.async { [weak self] in
                guard self != nil else { return }
                changed(paths)
            }
        }
    }

    func start(changed: @escaping ([String]) -> Void, failed: @escaping () -> Void) {
        let deliver = delivery(changed)
        streamQueue.async { [weak self, registration, paths] in
            guard self != nil else { return }
            registration.subscription = Subscription(paths: paths, changed: deliver)
            guard registration.subscription != nil else {
                DispatchQueue.main.async { failed() }
                return
            }
            // Cover changes between the initial listing and this subscription.
            // Subsequent scans never have to contact the event daemon.
            deliver([])
        }
    }

    func update(_ tree: BrowserTree, visible: Bool, changed: @escaping ([String]) -> Void) {
        let deliver = delivery(changed)
        fileQueue.async { [files] in files.update(tree, visible: visible, changed: deliver) }
    }

    func schedule(_ reload: @escaping () -> Void) {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            self.scheduled = false
            reload()
        }
    }

    deinit {
        streamQueue.async { [registration] in registration.subscription = nil }
        fileQueue.async { [files] in files.stop() }
    }
}

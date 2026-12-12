#if DEBUG
import Foundation
import FriendFinderKit
import UIKit

/// DEBUG-only automation: drives the demo and reports its state as JSON lines on stdout and in
/// `Documents/ff-automation.jsonl` of the app container, so a Mac can use it over the cable
/// without touching the phone. Arguments are read from the argument domain of
/// `UserDefaults.standard`, for example `-FFAutoName Test`. See `install(finder:)`.
///
/// Pull the file with: `xcrun devicectl device copy from --device <id>
/// --domain-type appDataContainer --domain-identifier app.findme.FriendFinderDemo
/// --source Documents/ff-automation.jsonl --destination ./ff-automation.jsonl`
///
/// Without any `-FF...` argument nothing is changed, nothing is printed and no file is written.
/// Never prints a coordinate, a display name, a group key (except the throwaway invite, see below)
/// or packet bytes.
@MainActor
final class AutomationHooks {
    private let finder: any FriendFinder
    private let launchedAt = Date()
    private var tasks: [Task<Void, Never>] = []
    private let monitor = MainThreadMonitor()

    private var status = FriendFinderStatus()
    private var diagnostics = Diagnostics()
    private var friends: [FriendState] = []
    private var me = SelfState()
    private var crowd = CrowdSnapshot.empty
    /// When the me stream brought a new heading value, for the last second or so.
    private var headingTimes: [Date] = []

    private static var hooks: AutomationHooks?

    private static let argumentKeys = [
        "FFAutoName", "FFAutoCreate", "FFAutoJoin", "FFAutoLeave", "FFAutoStart", "FFLogToStdout", "FFAutoPing",
        "FFAutoCrowd",
    ]

    /// Call once, right after the finder exists. Keeps the hooks alive for the process lifetime.
    static func install(finder: any FriendFinder) {
        let defaults = UserDefaults.standard
        let present = argumentKeys.filter { defaults.object(forKey: $0) != nil }
        guard !present.isEmpty else { return }
        // First thing, synchronously: the file exists and holds this line when install returns.
        AutomationLog.shared.open()
        AutomationLog.shared.write([
            "event": "hooks",
            "args": present.sorted(),
            "pid": Int(ProcessInfo.processInfo.processIdentifier),
            "appState": appState(),
        ], syncFile: true)
        let hooks = AutomationHooks(finder: finder)
        Self.hooks = hooks
        hooks.run()
    }

    private init(finder: any FriendFinder) {
        self.finder = finder
    }

    // MARK: - Output

    /// Writes one JSON line to stdout and to the log file. Safe from any thread; never blocks.
    private nonisolated static func emit(_ object: [String: Any]) {
        AutomationLog.shared.write(object)
    }

    /// Error case name only (no associated values, which could carry private data).
    private nonisolated static func caseName(_ error: Error) -> String {
        let text = "\(error)"
        return String(text.prefix { $0 != "(" })
    }

    // MARK: - Run

    private func run() {
        let defaults = UserDefaults.standard
        let leave = defaults.bool(forKey: "FFAutoLeave")
        let name = defaults.string(forKey: "FFAutoName")
        let create = defaults.bool(forKey: "FFAutoCreate")
        let join = defaults.string(forKey: "FFAutoJoin")
        let start = defaults.bool(forKey: "FFAutoStart")

        let ping = defaults.bool(forKey: "FFAutoPing")
        let crowdSharing = defaults.bool(forKey: "FFAutoCrowd")

        monitor.start()
        observeStreams()
        observeLifecycle()

        // The reporter first, in its own task, so no step can stall it.
        tasks.append(Task { [weak self] in
            await self?.tickLoop()
        })

        if ping {
            tasks.append(Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                while !Task.isCancelled {
                    guard let self else { return }
                    await self.pingEveryFriend()
                    try? await Task.sleep(for: .seconds(30))
                }
            })
        }

        tasks.append(Task { [weak self] in
            guard let self else { return }
            // Let the first replayed status arrive before comparing against it.
            try? await Task.sleep(for: .milliseconds(200))
            if leave {
                self.step("leave") {
                    self.finder.leaveGroup()
                    return "ok"
                }
            }
            if let name {
                self.step("name") {
                    guard self.status.displayName != name else { return "unchanged" }
                    self.finder.setDisplayName(name)
                    return "set"
                }
            }
            if crowdSharing {
                self.step("crowd") {
                    self.finder.setCrowdSharing(true)
                    return "on"
                }
            }
            if create { self.step("create") { self.createIfNeeded() } }
            if let join { self.step("join") { self.joinIfNeeded(join) } }
            if start { await self.startFinder() }
        })
    }

    /// Runs a synchronous step between a "begin" and an "end" line. `body` returns the result.
    private func step(_ name: String, _ body: () -> String) {
        Self.emit(["event": "step", "name": name, "phase": "begin"])
        let result = body()
        Self.emit(["event": "step", "name": name, "phase": "end", "result": result])
    }

    private func observeStreams() {
        let finder = self.finder
        tasks.append(Task { [weak self] in
            for await value in finder.status { self?.status = value }
        })
        tasks.append(Task { [weak self] in
            for await value in finder.diagnostics { self?.diagnostics = value }
        })
        tasks.append(Task { [weak self] in
            for await value in finder.friends { self?.friends = value }
        })
        tasks.append(Task { [weak self] in
            for await value in finder.me { self?.receive(me: value) }
        })
        tasks.append(Task { [weak self] in
            for await value in finder.crowd { self?.crowd = value }
        })
    }

    private func observeLifecycle() {
        let names: [Notification.Name] = [
            UIApplication.didBecomeActiveNotification,
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification,
            UIApplication.willEnterForegroundNotification,
        ]
        for name in names {
            tasks.append(Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(named: name) {
                    guard self != nil else { return }
                    Self.emit(["event": "lifecycle", "state": Self.appState()])
                }
            })
        }
        tasks.append(Task { [finder] in
            for await event in finder.events {
                switch event {
                case let .pingReceived(from, name, at):
                    Self.emit([
                        "event": "ping",
                        "from": from.description,
                        "hasName": !name.isEmpty,
                        "ageSeconds": Date().timeIntervalSince(at),
                    ])
                case let .announcementReceived(announcement):
                    // The kind only: announcement text is never logged.
                    Self.emit(["event": "announcement", "kind": Int(announcement.kind.rawValue)])
                case .seekReceived:
                    Self.emit(["event": "seekReceived"])
                case .seekSeen:
                    Self.emit(["event": "seekSeen"])
                }
            }
        })
    }

    /// Counts every value whose heading differs from the one before, including a heading that
    /// appears or goes away.
    private func receive(me value: SelfState) {
        if value.headingDegrees != me.headingDegrees {
            let now = Date()
            headingTimes.append(now)
            headingTimes.removeAll { now.timeIntervalSince($0) > 1 }
        }
        me = value
    }

    // MARK: - Actions

    /// Pings every friend known right now, one after the other.
    private func pingEveryFriend() async {
        for friend in friends {
            await finder.ping(friend.id)
            Self.emit(["event": "pingSent", "to": friend.id.description])
        }
    }

    private func createIfNeeded() -> String {
        guard finder.currentInvite() == nil else { return "alreadyInGroup" }
        let invite = finder.createGroup()
        // The invite text contains the group key. Printing it is acceptable ONLY because this
        // code exists in DEBUG builds and is meant for a throwaway test group.
        Self.emit(["event": "invite", "text": invite.qrPayload])
        return "created"
    }

    private func joinIfNeeded(_ text: String) -> String {
        do {
            let invite = try GroupInvite(qrPayload: text)
            if let current = finder.currentInvite(),
               Self.keyPart(current.qrPayload) == Self.keyPart(invite.qrPayload) {
                Self.emit(["event": "join", "ok": true, "alreadyMember": true])
                return "alreadyMember"
            }
            try finder.join(invite)
            Self.emit(["event": "join", "ok": true])
            return "ok"
        } catch {
            Self.emit(["event": "join", "ok": false, "error": "\(error)"])
            return "error:" + Self.caseName(error)
        }
    }

    /// The payload without the inviter name: "ffk1:" plus base64url of version and key
    /// (33 bytes, 44 characters). Same group key means same group.
    private static func keyPart(_ payload: String) -> String {
        String(payload.trimmingCharacters(in: .whitespacesAndNewlines).prefix(5 + 44))
    }

    private func startFinder() async {
        Self.emit(["event": "step", "name": "start", "phase": "begin"])
        // The watchdog runs on a global queue, so it fires even if the main thread is stuck.
        // It only reports; start() is not cancelled.
        let returned = Flag()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10) {
            if !returned.isSet {
                Self.emit(["event": "step", "name": "start", "phase": "timeout"])
            }
        }
        do {
            try await finder.start()
            returned.set()
            Self.emit(["event": "start", "ok": true])
            Self.emit(["event": "step", "name": "start", "phase": "end", "result": "ok"])
        } catch {
            returned.set()
            Self.emit(["event": "start", "ok": false, "error": "\(error)"])
            Self.emit([
                "event": "step", "name": "start", "phase": "end",
                "result": "error:" + Self.caseName(error),
            ])
        }
    }

    // MARK: - Tick

    private func tickLoop() async {
        Self.emit(["event": "lifecycle", "state": Self.appState()])
        while !Task.isCancelled {
            Self.emit(tickObject())
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private static func appState() -> String {
        switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "unknown"
        }
    }

    private func age(_ date: Date?, now: Date) -> Any {
        date.map { now.timeIntervalSince($0) } ?? NSNull()
    }

    private func tickObject() -> [String: Any] {
        let now = Date()
        headingTimes.removeAll { now.timeIntervalSince($0) > 1 }
        let s = status
        let d = diagnostics
        let myCoordinate = me.coordinate

        let links: [[String: Any]] = d.links.map { link in
            [
                "role": "\(link.role)",
                "rssi": link.rssi ?? NSNull(),
                "writeLimit": link.writeLimit ?? NSNull(),
                "hasSession": link.neighbourSession != nil,
            ]
        }
        let friendList: [[String: Any]] = friends.map { friend in
            var distance: Any = NSNull()
            if let mine = myCoordinate, let theirs = friend.coordinate {
                distance = Geo.distanceMeters(from: mine, to: theirs)
            }
            return [
                "id": friend.id.description,
                "hasName": !friend.name.isEmpty,
                "hasCoordinate": friend.coordinate != nil,
                "distanceMeters": distance,
                "fixAgeSeconds": age(friend.updatedAt, now: now),
                "source": "\(friend.source)",
                "paused": friend.isPaused,
                "battery": friend.battery.map { Int($0) } ?? NSNull(),
            ]
        }
        return [
            "event": "tick",
            "t": now.timeIntervalSince(launchedAt),
            "appState": Self.appState(),
            "mainLagMs": monitor.currentLagMs() ?? NSNull(),
            // Whole degrees, or null without a heading: no position can be worked out from it.
            "heading": me.headingDegrees.map { Int($0.rounded()) % 360 } ?? NSNull(),
            "headingUpdatesPerSecond": headingTimes.count,
            "status": [
                "isRunning": s.isRunning,
                "bluetooth": "\(s.bluetooth)",
                "location": "\(s.location)",
                "internetReachable": s.internetReachable,
                "nearbyLinkCount": s.nearbyLinkCount,
                "isSharing": s.isSharing,
                "inGroup": s.group != nil,
                "isCrowdSharing": s.isCrowdSharing,
                "nearbyPhoneCount": s.nearbyPhoneCount,
            ] as [String: Any],
            // Counts only: never a cell.
            "crowd": [
                "total": crowd.total,
                "cellCount": crowd.cells.count,
            ] as [String: Any],
            "diagnostics": [
                "framesSent": d.framesSent,
                "framesReceived": d.framesReceived,
                "framesRelayed": d.framesRelayed,
                "framesDropped": d.framesDropped,
                "lastBluetoothFrameAgeSeconds": age(d.lastBluetoothFrameAt, now: now),
                "lastInternetPacketAgeSeconds": age(d.lastInternetPacketAt, now: now),
            ] as [String: Any],
            "linkCount": d.links.count,
            "links": links,
            "friends": friendList,
        ]
    }
}

// MARK: - Support

/// A flag that is set once and read from any thread.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

/// The two sinks for the JSON lines: stdout and `Documents/ff-automation.jsonl`. Each has its own
/// serial queue, so a full stdout pipe never delays the file and the callers never wait for I/O.
private final class AutomationLog: @unchecked Sendable {
    static let shared = AutomationLog()

    private let stdoutQueue = DispatchQueue(label: "ff.automation.stdout", qos: .utility)
    private let fileQueue = DispatchQueue(label: "ff.automation.file", qos: .utility)
    private let startedAt = ProcessInfo.processInfo.systemUptime
    /// Only touched on `fileQueue`.
    private var handle: FileHandle?

    /// Creates (truncates) the log file. Synchronous, so the file exists when this returns.
    func open() {
        fileQueue.sync {
            guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            else { return }
            let path = documents.appendingPathComponent("ff-automation.jsonl").path
            // Readable and writable after the first unlock, so logging continues on a locked phone.
            let created = FileManager.default.createFile(
                atPath: path,
                contents: nil,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
            guard created, let handle = FileHandle(forWritingAtPath: path) else { return }
            _ = try? handle.seekToEnd()
            self.handle = handle
        }
    }

    /// Serializes on the calling thread, then hands the line to the sinks. With `syncFile` the call
    /// returns once the line is in the file (used for the very first line only).
    func write(_ object: [String: Any], syncFile: Bool = false) {
        var object = object
        if object["t"] == nil { object["t"] = ProcessInfo.processInfo.systemUptime - startedAt }
        guard JSONSerialization.isValidJSONObject(object),
              let json = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        else { return }
        let data = json + [0x0A]
        let line = String(decoding: json, as: UTF8.self)

        stdoutQueue.async {
            fputs(line + "\n", stdout)
            fflush(stdout)
        }
        let appendLine: @Sendable () -> Void = { [self] in
            guard let handle else { return }
            try? handle.write(contentsOf: data)
            try? handle.synchronize()
        }
        if syncFile { fileQueue.sync(execute: appendLine) } else { fileQueue.async(execute: appendLine) }
    }
}

/// Measures how long the main queue takes to run a no-op, from a timer that does not depend on the
/// main actor. If the main thread stays silent for 3 s it reports that itself, every 5 s.
private final class MainThreadMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ff.automation.monitor", qos: .utility)
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    /// Uptime (ns) when the unanswered probe was scheduled, if one is outstanding.
    private var pendingSince: UInt64?
    private var lastLagMs: Double?
    private var lastStallReport: UInt64?

    private static let stallAfterNs: UInt64 = 3_000_000_000
    private static let reportEveryNs: UInt64 = 5_000_000_000

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(500), repeating: .milliseconds(500), leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.fire() }
        self.timer = timer
        timer.resume()
    }

    /// Latest answered delay, or the age of the unanswered probe if the main queue is behind.
    func currentLagMs() -> Double? {
        lock.withLock {
            if let since = pendingSince { return Self.ms(DispatchTime.now().uptimeNanoseconds - since) }
            return lastLagMs
        }
    }

    private func fire() {
        let now = DispatchTime.now().uptimeNanoseconds
        let sendProbe: Bool = lock.withLock {
            if pendingSince == nil {
                pendingSince = now
                return true
            }
            return false
        }
        if sendProbe {
            DispatchQueue.main.async { [self] in
                let answered = DispatchTime.now().uptimeNanoseconds
                lock.withLock {
                    if let since = pendingSince { lastLagMs = Self.ms(answered - since) }
                    pendingSince = nil
                    lastStallReport = nil
                }
            }
            return
        }
        let report: Double? = lock.withLock {
            guard let since = pendingSince, now - since >= Self.stallAfterNs else { return nil }
            if let last = lastStallReport, now - last < Self.reportEveryNs { return nil }
            lastStallReport = now
            return Double(now - since) / 1_000_000_000
        }
        if let seconds = report {
            AutomationLog.shared.write(["event": "mainThreadStalled", "forSeconds": (seconds * 10).rounded() / 10])
        }
    }

    private static func ms(_ ns: UInt64) -> Double {
        (Double(ns) / 100_000).rounded() / 10
    }
}
#endif

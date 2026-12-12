#if DEBUG
import Foundation
import FriendFinderKit
import UIKit

/// DEBUG-only automation: drives the demo and reports its state as JSON lines on stdout, so a Mac
/// can use it over the cable without touching the phone. Arguments are read from the argument
/// domain of `UserDefaults.standard`, for example `-FFAutoName Test`. See `install(finder:)`.
///
/// Without any `-FF...` argument nothing is changed and nothing is printed.
/// Never prints a coordinate, a display name, a group key (except the throwaway invite, see below)
/// or packet bytes.
@MainActor
final class AutomationHooks {
    private let finder: any FriendFinder
    private let launchedAt = Date()
    private var tasks: [Task<Void, Never>] = []

    private var status = FriendFinderStatus()
    private var diagnostics = Diagnostics()
    private var friends: [FriendState] = []
    private var me = SelfState()

    private static var hooks: AutomationHooks?

    /// Call once, right after the finder exists. Keeps the hooks alive for the process lifetime.
    static func install(finder: any FriendFinder) {
        let defaults = UserDefaults.standard
        let keys = ["FFAutoName", "FFAutoCreate", "FFAutoJoin", "FFAutoLeave", "FFAutoStart", "FFLogToStdout"]
        guard keys.contains(where: { defaults.object(forKey: $0) != nil }) else { return }
        let hooks = AutomationHooks(finder: finder)
        Self.hooks = hooks
        hooks.run()
    }

    private init(finder: any FriendFinder) {
        self.finder = finder
    }

    // MARK: - Output

    /// Writes one JSON line and flushes, so the Mac sees it at once.
    private nonisolated static func emit(_ object: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8)
        else { return }
        fputs(line + "\n", stdout)
        fflush(stdout)
    }

    // MARK: - Run

    private func run() {
        let defaults = UserDefaults.standard
        let leave = defaults.bool(forKey: "FFAutoLeave")
        let name = defaults.string(forKey: "FFAutoName")
        let create = defaults.bool(forKey: "FFAutoCreate")
        let join = defaults.string(forKey: "FFAutoJoin")
        let start = defaults.bool(forKey: "FFAutoStart")
        let log = defaults.bool(forKey: "FFLogToStdout")

        observeStreams()
        if log { observeLifecycle() }

        tasks.append(Task { [weak self] in
            guard let self else { return }
            // Let the first replayed status arrive before comparing against it.
            try? await Task.sleep(for: .milliseconds(200))
            if leave { self.finder.leaveGroup() }
            if let name, self.status.displayName != name { self.finder.setDisplayName(name) }
            if create { self.createIfNeeded() }
            if let join { self.joinIfNeeded(join) }
            if start { await self.startFinder() }
            if log { await self.tickLoop() }
        })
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
            for await value in finder.me { self?.me = value }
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
                    guard let self else { return }
                    Self.emit(["event": "lifecycle", "state": self.appState()])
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
                }
            }
        })
    }

    // MARK: - Actions

    private func createIfNeeded() {
        guard finder.currentInvite() == nil else { return }
        let invite = finder.createGroup()
        // The invite text contains the group key. Printing it is acceptable ONLY because this
        // code exists in DEBUG builds and is meant for a throwaway test group.
        Self.emit(["event": "invite", "text": invite.qrPayload])
    }

    private func joinIfNeeded(_ text: String) {
        do {
            let invite = try GroupInvite(qrPayload: text)
            if let current = finder.currentInvite(),
               Self.keyPart(current.qrPayload) == Self.keyPart(invite.qrPayload) {
                Self.emit(["event": "join", "ok": true, "alreadyMember": true])
                return
            }
            try finder.join(invite)
            Self.emit(["event": "join", "ok": true])
        } catch {
            Self.emit(["event": "join", "ok": false, "error": "\(error)"])
        }
    }

    /// The payload without the inviter name: "ffk1:" plus base64url of version and key
    /// (33 bytes, 44 characters). Same group key means same group.
    private static func keyPart(_ payload: String) -> String {
        String(payload.trimmingCharacters(in: .whitespacesAndNewlines).prefix(5 + 44))
    }

    private func startFinder() async {
        do {
            try await finder.start()
            Self.emit(["event": "start", "ok": true])
        } catch {
            Self.emit(["event": "start", "ok": false, "error": "\(error)"])
        }
    }

    // MARK: - Tick

    private func tickLoop() async {
        Self.emit(["event": "lifecycle", "state": appState()])
        while !Task.isCancelled {
            Self.emit(tickObject())
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private func appState() -> String {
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
            "appState": appState(),
            "status": [
                "isRunning": s.isRunning,
                "bluetooth": "\(s.bluetooth)",
                "location": "\(s.location)",
                "internetReachable": s.internetReachable,
                "nearbyLinkCount": s.nearbyLinkCount,
                "isSharing": s.isSharing,
                "inGroup": s.group != nil,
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
#endif

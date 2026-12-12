#if DEBUG
import FriendFinderKit
import Foundation

/// DEBUG only: launch arguments for the meeting point screens, next to `DemoLaunch` (with
/// `-FFDemoData YES`).
///
/// - `-FFDemoMeeting YES`: Ana set a meeting point named "Terasa Verde" 140 m away, 3 minutes ago.
/// - `-FFDemoMeetingMine YES`: this phone's user set it, without a name.
/// - `-FFDemoMeetingSelect YES`: selects the point once it is there.
/// - `-FFDemoMeetingSheet YES`: opens the sheet that asks for the name.
/// - `-FFDemoPlacing <metres>`: enters placing mode with the pin that many metres north-east of me
///   (`0`: at me). With `-FFDemoPlacingName <text>` the name field is filled in,
///   `-FFDemoPlacingMove YES` keeps the map moving under the pin, `-FFDemoPlacingConfirm YES`
///   confirms once the map settled.
///
/// The seek banner has `-FFDemoSeek YES` (see `DemoFriendFinder+Features.swift`); the precise
/// view needs `-FFDemoCompass 0`, as the demo fakes the ranging by itself.
enum DemoFeatureLaunch {
    @MainActor
    static func prepare(_ model: AppModel, defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: "FFDemoData") else { return }
        preparePlacing(model, defaults: defaults)
        let point = defaults.bool(forKey: "FFDemoMeeting")
        let mine = defaults.bool(forKey: "FFDemoMeetingMine")
        let select = defaults.bool(forKey: "FFDemoMeetingSelect")
        let sheet = defaults.bool(forKey: "FFDemoMeetingSheet")
        guard point || mine || select || sheet else { return }
        Task { @MainActor [weak model] in
            for _ in 0..<50 {
                guard let model else { return }
                if let me = model.me.coordinate, model.status.group != nil, !model.friends.isEmpty {
                    let there = Coordinate(latitude: me.latitude + 0.00090, longitude: me.longitude + 0.00105)
                    if let demo = model.finder as? DemoFriendFinder, point || mine {
                        if mine {
                            await demo.setMeetingPoint(there, label: nil)
                        } else if let ana = model.friends.first(where: { $0.name == "Ana" })?.id {
                            demo.setDemoMeetingPoint(there, label: "Terasa Verde", by: ana, minutesAgo: 3)
                        }
                    }
                    if sheet { model.meetingDraft = MeetingDraft(coordinate: me) }
                    if select {
                        try? await Task.sleep(for: .seconds(1.5))
                        model.meeting.select()
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}

extension DemoFeatureLaunch {
    @MainActor
    static func preparePlacing(_ model: AppModel, defaults: UserDefaults) {
        guard defaults.object(forKey: "FFDemoPlacing") != nil else { return }
        let metres = defaults.double(forKey: "FFDemoPlacing")
        Task { @MainActor [weak model] in
            for _ in 0..<80 {
                guard let model else { return }
                if let me = model.me.coordinate, model.status.group != nil, !model.friends.isEmpty {
                    try? await Task.sleep(for: .seconds(2))
                    // About `metres` metres away on the diagonal.
                    let step = metres / 111_000 / 2.0.squareRoot()
                    let spot = Coordinate(latitude: me.latitude + step, longitude: me.longitude + step / cos(me.latitude * .pi / 180))
                    model.startPlacing(at: spot)
                    if let name = defaults.string(forKey: "FFDemoPlacingName") { model.meeting.placer.name = name }
                    if defaults.bool(forKey: "FFDemoPlacingMove") {
                        try? await Task.sleep(for: .seconds(2))
                        var north = 0.0
                        while model.meeting.placer.isPlacing {
                            north += 0.00002
                            model.meeting.placer.move(to: Coordinate(latitude: spot.latitude + north, longitude: spot.longitude))
                            try? await Task.sleep(for: .milliseconds(350))
                        }
                    } else if defaults.bool(forKey: "FFDemoPlacingConfirm") {
                        try? await Task.sleep(for: .seconds(3))
                        if let center = model.meeting.placer.center {
                            let label = MeetingLabel.normalized(model.meeting.placer.name)
                            model.meeting.placer.cancel()
                            model.meeting.setAndSelect(center, label: label)
                        }
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }
}

extension DemoFriendFinder {
    /// A meeting point that a friend set `minutesAgo` minutes ago.
    func setDemoMeetingPoint(_ coordinate: Coordinate, label: String?, by friend: FriendID, minutesAgo: Double) {
        let set = Date().addingTimeInterval(-minutesAgo * 60)
        let point = MeetingPoint(
            coordinate: coordinate, label: label, setBy: friend, isMine: false,
            setAt: set, expiresAt: set.addingTimeInterval(6 * 3600)
        )
        features.locked { $0.meetingPoint = point }
        features.publish()
    }
}
#endif

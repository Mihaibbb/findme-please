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
///
/// The seek banner has `-FFDemoSeek YES` (see `DemoFriendFinder+Features.swift`); the precise
/// view needs `-FFDemoCompass 0`, as the demo fakes the ranging by itself.
enum DemoFeatureLaunch {
    @MainActor
    static func prepare(_ model: AppModel, defaults: UserDefaults = .standard) {
        guard defaults.bool(forKey: "FFDemoData") else { return }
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

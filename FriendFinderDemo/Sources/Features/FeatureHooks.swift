import FriendFinderKit
import SwiftUI

extension View {
    /// The one hook of the meeting point, seeking and precision features on the main screen:
    /// the scene phase, the search trigger and, as they are added, the sheets.
    func featureHooks(_ model: AppModel) -> some View {
        modifier(FeatureHooks(model: model))
    }
}

/// What starts and stops the search: a friend selected for 2 s, with the switch on and the app
/// in front.
private struct SeekTrigger: Hashable {
    let friend: FriendID?
    let enabled: Bool
}

private struct FeatureHooks: ViewModifier {
    let model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    /// How long a friend must stay selected before they are told.
    private static let seekDelay: Duration = .seconds(2)

    private var seekTrigger: SeekTrigger {
        let friend = model.selectedFriend
        let inList = friend.map { id in model.friends.contains { $0.id == id } } ?? false
        return SeekTrigger(friend: inList ? friend : nil, enabled: model.seeks.announces && scenePhase == .active)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, initial: true) { _, phase in
                model.seeks.isAppActive = phase == .active
            }
            .task(id: seekTrigger) { await runSeek(seekTrigger) }
            .environment(\.meetingCenter, model.meeting)
    }

    /// Tells the friend after the delay and keeps the notice up until this task is cancelled by a
    /// change of selection, of the switch or of the scene phase.
    private func runSeek(_ trigger: SeekTrigger) async {
        guard trigger.enabled, let friend = trigger.friend else { return }
        do { try await Task.sleep(for: Self.seekDelay) } catch { return }
        await model.seeks.begin(friend)
        // Returns at once when cancelled: the sleep is only a way to wait for that.
        try? await Task.sleep(for: .seconds(1_000_000))
        await model.seeks.end()
    }
}

/// The group's meeting point, set from where I stand: a row of "Prieteni". Long-pressing the map
/// sets it somewhere else.
struct MeetingPointRow: View {
    let model: AppModel

    var body: some View {
        Button {
            if let mine = model.me.coordinate { model.meetingDraft = MeetingDraft(coordinate: mine) }
        } label: {
            Label(Strings.meetingMenuRow, systemImage: "flag")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .disabled(model.me.coordinate == nil)
    }
}

extension View {
    /// The sheet that asks for the meeting point's name. Attached above the tabs, so it opens from
    /// the map (long press) and from "Prieteni" alike.
    func meetingPointSheet(_ model: AppModel) -> some View {
        sheet(item: Binding(get: { model.meetingDraft }, set: { model.meetingDraft = $0 })) { draft in
            MeetingPointSheet(
                onSet: { label in
                    model.meeting.set(draft.coordinate, label: label)
                    model.meetingDraft = nil
                },
                onCancel: { model.meetingDraft = nil }
            )
        }
    }
}

extension AppModel {
    /// Connects the seek center to the rest of the app. Called once from `init`.
    func wireSeeks() {
        seeks.friendName = { [weak self] id in self?.friendName(id) }
        seeks.showFriend = { [weak self] id in
            guard let self else { return }
            path = []
            select(.friend(id))
            panelExpanded = false
        }
        seeks.notify = { [weak self] title, body, friend in
            self?.pings.deliver(title: title, body: body, friend: friend, extra: [SeekCenter.notificationKey: "1"])
        }
        pings.acknowledgeSeek = { [weak self] id in self?.seeks.acknowledge(id) }
    }

    /// Connects the meeting point center to the rest of the app. Called once from `init`.
    func wireMeeting() {
        meeting.friendName = { [weak self] id in self?.friendName(id) }
        meeting.clearOtherSelection = { [weak self] in self?.select(nil) }
        meeting.askLabel = { [weak self] coordinate in self?.meetingDraft = MeetingDraft(coordinate: coordinate) }
    }

    /// Opens the compass toward the meeting point.
    func openMeetingCompass() {
        guard status.group != nil, meeting.point != nil else { return }
        panelExpanded = false
        path = [.meetingPoint]
    }
}

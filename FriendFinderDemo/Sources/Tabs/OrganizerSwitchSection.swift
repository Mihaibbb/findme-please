import SwiftUI

/// The organizer switch of the Profil page, for showing the organizer features at a demo: a
/// toggle "Mod organizator", and, while it is on, the two things an organizer does.
///
/// - On: with organizer mode already unlocked (it is remembered between launches) nothing
///   happens but the switch. Otherwise the organizer code entry opens, once; a correct code
///   leaves the switch on. If the build carries a throwaway demo code (`FFDemoOrganizerCode`),
///   the switch unlocks with it and asks for nothing.
/// - Off: after a question, because the package forgets the code on this phone.
///
/// The section is there only when the build has an organizer key: without one the mode cannot
/// unlock. The code is never shown, kept or logged here.
struct OrganizerSwitchSection: View {
    @Bindable var model: AppModel
    @State private var confirmsOff = false
    @Environment(DropSyncCenter.self) private var dropCenter: DropSyncCenter?

    @State private var showsCrowdMap = false

    var body: some View {
        if model.status.announcementsAvailable {
            Section {
                Toggle(isOn: Binding(
                    get: { model.status.isOrganizer },
                    set: { on in
                        if on { model.turnOrganizerOn() } else { confirmsOff = true }
                    }
                )) {
                    Label(Strings.organizerSwitch, systemImage: "person.badge.key")
                }
                .frame(minHeight: 44)
                .sensoryFeedback(.impact(weight: .light), trigger: model.status.isOrganizer)
                .confirmationDialog(Strings.organizerOffTitle, isPresented: $confirmsOff, titleVisibility: .visible) {
                    Button(Strings.organizerOffConfirm, role: .destructive) { model.turnOrganizerOff() }
                    Button(Strings.cancel, role: .cancel) {}
                } message: {
                    Text(Strings.organizerOffMessage)
                }
                if model.status.isOrganizer {
                    Button { showsCrowdMap = true } label: {
                        Label(CrowdMapStrings.title, systemImage: "map.fill")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .crowdMapCover(isPresented: $showsCrowdMap, finder: model.finder)
                    #if DEBUG
                    .modifier(CrowdMapDebugOpen(shown: $showsCrowdMap))
                    #endif
                    Button { model.showsOrganizerComposer = true } label: {
                        Label(Strings.organizerSendAnnouncement, systemImage: "megaphone.fill")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    Button { model.showsOrganizer = true } label: {
                        Label(Strings.organizerPanel, systemImage: "chart.bar.xaxis")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    if let dropCenter, dropCenter.isAvailable {
                        Button { dropCenter.showsDJ = true } label: {
                            Label(DropStrings.menu, systemImage: "sparkles")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                    }
                }
            } header: {
                Text(Strings.organizerSection).ffLabel()
            } footer: {
                Text(model.status.isOrganizer ? Strings.organizerSwitchOnFooter : Strings.organizerSwitchOffFooter)
            }
            #if DEBUG
            .task {
                // DEBUG screenshots: `-FFDemoData YES -FFDemoOrganizer YES -FFOrgSection <name>` opens
                // the organizer's Regie on that section (see RegieHomeScreen).
                let defaults = UserDefaults.standard
                if defaults.bool(forKey: "FFDemoData"), defaults.string(forKey: "FFOrgSection") != nil {
                    try? await Task.sleep(for: .milliseconds(800))
                    model.showsOrganizer = true
                }
            }
            #endif
        }
    }
}

#Preview("Mod organizator, oprit") {
    Form { OrganizerSwitchSection(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true))) }
}

#Preview("Mod organizator, pornit") {
    Form {
        OrganizerSwitchSection(model: AppModel(finder: {
            let finder = DemoFriendFinder(name: "Mihai", inGroup: true)
            _ = finder.unlockOrganizer(code: DemoFriendFinder.organizerCode)
            return finder
        }()))
    }
}

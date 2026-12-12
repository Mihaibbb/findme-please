import FriendFinderKit
import SwiftUI

/// The code entry of organizer mode, or, when this build has no organizer key, why it cannot
/// open. The code is cleared from the field after every attempt and never shown again.
struct OrganizerUnlockScreen: View {
    let model: OrganizerModel

    @State private var code = ""
    @State private var isWrong = false
    @State private var isChecking = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "person.badge.key.fill")
                            .font(.largeTitle)
                            .foregroundStyle(BrandTheme.active.primary)
                            .accessibilityHidden(true)
                        Text(model.status.announcementsAvailable ? OrganizerStrings.unlockPurpose : OrganizerStrings.noKeyMessage)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 6)
                }
                if model.status.announcementsAvailable {
                    codeSection
                }
            }
            .navigationTitle(model.status.announcementsAvailable ? OrganizerStrings.title : OrganizerStrings.noKeyTitle)
            .toolbar { OrganizerCloseButton() }
        }
    }

    private var codeSection: some View {
        Section {
            // No password content type: AutoFill must not offer to keep the code anywhere.
            SecureField(OrganizerStrings.codePlaceholder, text: $code)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($fieldFocused)
                .onSubmit(attempt)
                .onChange(of: code) { _, newValue in
                    if !newValue.isEmpty { isWrong = false }
                }
            Button(action: attempt) {
                HStack {
                    Text(OrganizerStrings.unlock)
                    if isChecking {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(code.isEmpty || isChecking)
        } footer: {
            if isWrong {
                Label(OrganizerStrings.wrongCode, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
                    .font(.subheadline)
            }
        }
    }

    private func attempt() {
        guard !code.isEmpty, !isChecking else { return }
        let entered = code
        // Gone from the screen at once, whatever the answer.
        code = ""
        isChecking = true
        Task {
            let unlocked = await model.unlock(code: entered)
            isChecking = false
            isWrong = !unlocked
            if !unlocked {
                fieldFocused = true
                AccessibilityNotification.Announcement(OrganizerStrings.wrongCode).post()
            }
        }
    }
}

#Preview("Deblocare") {
    OrganizerPreviewHost(unlocked: false) { model in
        OrganizerUnlockScreen(model: model)
    }
}

#Preview("Fără cheie") {
    OrganizerPreviewHost(unlocked: false, preset: { $0.announcementsAvailable = false }) { model in
        OrganizerUnlockScreen(model: model)
    }
}

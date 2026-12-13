import SwiftUI

/// The app's one single-line text field: its own filled, rounded shape with a visible edge, a
/// leading symbol, a readable placeholder, a clear button when there is text and a ring in the
/// accent colour while it is being edited. 48 pt at least, 14 pt inside on the sides and 12 pt
/// above and below. The system's `.roundedBorder` style is borderless on a material and was lost
/// in the placing bar; every plain text field of the app uses this one so they look alike.
///
/// What the caller sets from outside still works because it travels in the environment:
/// `.submitLabel`, `.onSubmit`, `.textContentType`, `.textInputAutocapitalization`,
/// `.autocorrectionDisabled`. Focus is the exception: pass `focus` to follow or set it.
struct FFTextField: View {
    let placeholder: String
    @Binding var text: String
    var icon: String?
    var isSecure = false
    /// Follows and sets the focus when the caller needs it (to focus again after a wrong code).
    var focus: FocusState<Bool>.Binding?

    @FocusState private var ownFocus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isFocused: Bool { focus?.wrappedValue ?? ownFocus }

    var body: some View {
        HStack(spacing: 10) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isFocused ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            field
            if !text.isEmpty && !isSecure && isFocused {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.clearLabel)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
        .background(Color(.tertiarySystemFill), in: shape)
        .background(Color(.systemBackground).opacity(0.5), in: shape)
        .overlay {
            shape.strokeBorder(isFocused ? Color.accentColor : Color(.systemGray), lineWidth: isFocused ? 2 : 1.25)
        }
        .contentShape(shape)
        .onTapGesture { setFocus(true) }
        .animation(reduceMotion ? nil : Motion.state, value: isFocused)
        .animation(reduceMotion ? nil : Motion.pop, value: text.isEmpty)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    @ViewBuilder
    private var field: some View {
        let prompt = Text(placeholder).foregroundStyle(.secondary)
        if let focus {
            plain(prompt).focused(focus).onSubmit { focus.wrappedValue = false }
        } else {
            plain(prompt).focused($ownFocus).onSubmit { ownFocus = false }
        }
    }

    @ViewBuilder
    private func plain(_ prompt: Text) -> some View {
        if isSecure {
            SecureField(text: $text, prompt: prompt) { Text(placeholder) }
        } else {
            TextField(text: $text, prompt: prompt) { Text(placeholder) }
        }
    }

    private func setFocus(_ value: Bool) {
        if let focus { focus.wrappedValue = value } else { ownFocus = value }
    }

    static let clearLabel = "Șterge textul"
}

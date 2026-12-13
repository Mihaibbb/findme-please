import SwiftUI

/// The app's one single-line text field: its own filled, rounded shape with a visible edge, a
/// leading symbol, a readable placeholder, a clear button when there is text and a ring in the
/// theme highlight while it is being edited. 52 pt at least, 14 pt inside on the sides, 17 pt text.
/// In the dark scheme (Nibiru) it is #111111 with a #303030 hairline; in the light scheme the system fills. The system's `.roundedBorder` style is borderless on a material and was lost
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
    /// What VoiceOver says for the field when the placeholder is an example, not a name.
    var accessibilityName: String?
    /// Follows and sets the focus when the caller needs it (to focus again after a wrong code).
    var focus: FocusState<Bool>.Binding?

    @FocusState private var ownFocus: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var isFocused: Bool { focus?.wrappedValue ?? ownFocus }

    var body: some View {
        HStack(spacing: 10) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isFocused ? style.highlight : style.muted)
                    .accessibilityHidden(true)
            }
            field
                .accessibilityLabel(accessibilityName ?? placeholder)
            if !text.isEmpty && !isSecure {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(style.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.clearLabel)
                .transition(.opacity)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, text.isEmpty || isSecure ? 14 : 4)
        .padding(.vertical, 4)
        .frame(minHeight: 52)
        .background(style.fill, in: shape)
        .overlay {
            shape.strokeBorder(isFocused ? style.highlight : style.hairline, lineWidth: isFocused ? 2 : 1)
        }
        .contentShape(shape)
        .onTapGesture { setFocus(true) }
        .animation(reduceMotion ? nil : Motion.state, value: isFocused)
        .animation(reduceMotion ? nil : Motion.pop, value: text.isEmpty)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    /// The colours: the theme's own in the dark scheme (the black app), the system's in the light one.
    private struct Style {
        let dark: Bool
        var fill: Color { dark ? ShellPalette.cardLow : Color(.tertiarySystemFill) }
        var hairline: Color { dark ? ShellPalette.hairline : Color(.systemGray) }
        var highlight: Color { BrandTheme.active.accent }
        var muted: Color { dark ? ShellPalette.onHeroSecondary : Color.secondary }
    }
    private var style: Style { Style(dark: colorScheme == .dark) }

    @ViewBuilder
    private var field: some View {
        let prompt = Text(placeholder).foregroundStyle(style.muted)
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
                .font(.body)
        } else {
            TextField(text: $text, prompt: prompt) { Text(placeholder) }
                .font(.body)
        }
    }

    private func setFocus(_ value: Bool) {
        if let focus { focus.wrappedValue = value } else { ownFocus = value }
    }

    static let clearLabel = "Șterge textul"
}

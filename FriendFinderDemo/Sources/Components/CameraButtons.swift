import SwiftUI

/// The round and pill buttons above the panel: "Eu" and "Toți", and, on the map, the heading-up
/// toggle. They never wrap or shrink: from a larger text size on, the words give way to the icons
/// (VoiceOver still reads the labels), so a row of three always fits next to the crowd legend.
struct CameraButtons: View {
    let model: AppModel
    @Binding var headingUp: Bool
    let onMe: () -> Void
    let onAll: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    /// Heading-up at launch: always off, except for screenshots (DEBUG, `-FFDemoData YES -FFDemoHeadingUp YES`).
    static var initialHeadingUp: Bool {
        #if DEBUG
        let defaults = UserDefaults.standard
        return defaults.bool(forKey: "FFDemoData") && defaults.bool(forKey: "FFDemoHeadingUp")
        #else
        return false
        #endif
    }

    private var iconOnly: Bool { typeSize >= .xLarge }

    var body: some View {
        HStack(spacing: 8) {
            if model.mapView == .map {
                pill(Strings.centerMe, systemImage: "location.fill", label: Strings.centerMeLabel, action: onMe)
            }
            pill(Strings.fitAll, systemImage: "person.3.fill", label: Strings.fitAllLabel, action: onAll)
            if model.mapView == .map {
                HeadingUpButton(heading: model.heading, isOn: $headingUp)
            }
        }
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func pill(_ title: String, systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if iconOnly {
                    Image(systemName: systemImage)
                        .frame(width: 22, height: 22)
                } else {
                    Label(title, systemImage: systemImage).lineLimit(1)
                }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, iconOnly ? 10 : 14)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Switches the map between "north up" and "turns with the phone". Reads the heading itself, so a
/// turn redraws this button only. Off by default, and it turns itself off, and cannot be turned on,
/// while the phone has no heading.
struct HeadingUpButton: View {
    let heading: HeadingState
    @Binding var isOn: Bool

    var body: some View {
        let available = heading.degrees != nil
        Button { isOn.toggle() } label: {
            Image(systemName: "location.north.line.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .frame(width: 22, height: 22)
                .padding(10)
                .background {
                    if isOn { Circle().fill(Color.accentColor) } else { Circle().fill(.regularMaterial) }
                }
                .shadow(color: .black.opacity(0.18), radius: 4, y: 1)
                .opacity(available ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityLabel(Strings.headingUpLabel)
        .accessibilityValue(isOn ? Strings.headingUpOn : Strings.headingUpOff)
        .accessibilityHint(available ? Strings.headingUpHint : Strings.headingUpUnavailable)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .onChange(of: available, initial: true) { _, now in
            if !now { isOn = false }
        }
    }
}

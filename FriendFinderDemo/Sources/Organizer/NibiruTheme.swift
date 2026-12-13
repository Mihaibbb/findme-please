import SwiftUI

/// The look of the organizer's map, "Trafic" and "Raport sponsor": the NIBIRU look. A black
/// ground, white text, grey cards with hairlines, and one soft pink accent that carries black
/// text. Always dark: these pages do not follow the system scheme.
enum Nibiru {
    static let ground = Color.black
    /// Cards: #111 and the raised #1A1A1A (icon circles, unselected segments).
    static let card = Color(red: 17 / 255, green: 17 / 255, blue: 17 / 255)
    static let raised = Color(red: 26 / 255, green: 26 / 255, blue: 26 / 255)
    /// Hairlines: #303030.
    static let hairline = Color(red: 48 / 255, green: 48 / 255, blue: 48 / 255)
    /// The accent: #FFA0D1 as a fill (with black text on it), #FF93D9 for small text and thin lines.
    static let pink = Color(red: 1, green: 160 / 255, blue: 209 / 255)
    static let pinkLine = Color(red: 1, green: 147 / 255, blue: 217 / 255)
    static let secondary = Color.white.opacity(0.70)
    static let tertiary = Color.white.opacity(0.5)
    /// Greys for charts and bars.
    static let barTrack = Color.white.opacity(0.12)
    static let barGrey = Color.white.opacity(0.34)
    /// Status: grey and white, with the pink only for "full", always next to a word (no second accent).
    static let ok = Color.white.opacity(0.7)
    static let busy = Color.white
    static let full = Color(red: 1, green: 160 / 255, blue: 209 / 255)
}

// MARK: Cards and icons

extension View {
    /// A card on the black ground: #111, a hairline.
    func nibiruCard(padding: CGFloat = 14, fill: Color = Nibiru.card, stroke: Color = Nibiru.hairline) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(stroke, lineWidth: 1))
    }
}

/// A white symbol on a #1A1A1A circle.
struct NibiruIcon: View {
    let symbol: String
    var size: CGFloat = 36

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Nibiru.raised, in: Circle())
            .overlay(Circle().stroke(Nibiru.hairline, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

// MARK: Buttons

/// A round button: white symbol on #1A1A1A.
struct NibiruRoundButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(Nibiru.raised, in: Circle())
            .overlay(Circle().stroke(Nibiru.hairline, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The primary button: pink fill, black text.
struct NibiruPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.black)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(Nibiru.pink, in: Capsule())
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// An outlined button: white text on black, a white hairline. For an action that is not the one
/// pink button of the page (the share button: the page already has pink in its chart).
struct NibiruOutlineButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(minHeight: 48)
            .background(Color.black, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.85), lineWidth: 1.5))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// A quiet capsule button: white text on #1A1A1A with a hairline.
struct NibiruQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Nibiru.raised, in: Capsule())
            .overlay(Capsule().stroke(Nibiru.hairline, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == NibiruRoundButtonStyle {
    static var nibiruRound: NibiruRoundButtonStyle { NibiruRoundButtonStyle() }
}
extension ButtonStyle where Self == NibiruPrimaryButtonStyle {
    static var nibiruPrimary: NibiruPrimaryButtonStyle { NibiruPrimaryButtonStyle() }
}
extension ButtonStyle where Self == NibiruOutlineButtonStyle {
    static var nibiruOutline: NibiruOutlineButtonStyle { NibiruOutlineButtonStyle() }
}
extension ButtonStyle where Self == NibiruQuietButtonStyle {
    static var nibiruQuiet: NibiruQuietButtonStyle { NibiruQuietButtonStyle() }
}

// MARK: Segmented control

/// A segmented control in the NIBIRU look: the selected segment is pink with black text, the
/// others are #1A1A1A with white text. Plain buttons, so that it draws the same everywhere.
struct NibiruSegmented<Value: Hashable>: View {
    let items: [(value: Value, title: String)]
    @Binding var selection: Value
    var height: CGFloat = 36
    var fontSize: CGFloat = 13

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                let selected = item.value == selection
                Button { selection = item.value } label: {
                    Text(item.title)
                        .font(.system(size: fontSize, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(selected ? Color.black : .white)
                        .frame(maxWidth: .infinity, minHeight: height - 8)
                        .padding(.horizontal, 4)
                        .background(selected ? Nibiru.pink : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(minHeight: height)
        .background(Nibiru.raised, in: Capsule())
        .overlay(Capsule().stroke(Nibiru.hairline, lineWidth: 1))
    }
}

// MARK: Wrapping rows

/// Children in rows that wrap, left to right: a legend on a phone.
struct NibiruFlowLayout: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 10_000
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += rowHeight + lineSpacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + lineSpacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

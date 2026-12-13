import CoreText
import SwiftUI
import UIKit

// The one place where the app's type is decided. Three families, each with one job:
//
// - DISPLAY and NUMERIC: Montserrat Black. Titles, the big numbers (distance, counts), the wordmark.
// - HEADING: Montserrat ExtraBold. Smaller titles and button labels.
// - LABEL: the system monospaced face, small, uppercase, widely spaced. Meta text: freshness,
//   section headers, counters, tab labels.
// - Everything a person has to read quickly (sentences, explanations, names) stays in the system font.
//
// Montserrat is bundled (Sources/Fonts, licence in OFL.txt) and registered the first time a
// role is used, so no Info.plist entry is needed. If the registration ever failed the roles fall back
// to the system font at the same weight, never to a missing glyph.

enum FFTypography {
    static let blackName = "Montserrat-Black"
    static let extraBoldName = "Montserrat-ExtraBold"

    /// Registers the two font files from the bundle once and checks that they load by their
    /// PostScript names. Evaluated lazily, on first use.
    static let isAvailable: Bool = {
        for file in ["Montserrat-Black", "Montserrat-ExtraBold"] {
            if let url = Bundle.main.url(forResource: file, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        return UIFont(name: blackName, size: 12) != nil && UIFont(name: extraBoldName, size: 12) != nil
    }()

    /// Letter-spacing of each role, in em (a fraction of the font size).
    enum Tracking {
        static let small: CGFloat = -0.02
        static let medium: CGFloat = -0.03
        static let large: CGFloat = -0.045
        static let huge: CGFloat = -0.06
        /// The mono labels are spaced the other way.
        static let label: CGFloat = 0.1
    }

    /// Called once at launch: the navigation bar's titles and the tab bar's labels are drawn by
    /// UIKit and do not follow SwiftUI's fonts.
    @MainActor
    static func installAppearance() {
        let heading = uiFont(extraBoldName, size: 17, fallback: .heavy)
        let large = uiFont(blackName, size: 30, fallback: .black)
        let tab = UIFont.monospacedSystemFont(ofSize: 10, weight: .medium)
        UINavigationBar.appearance().titleTextAttributes = [.font: heading]
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: large]
        UITabBarItem.appearance().setTitleTextAttributes([.font: tab, .kern: 0.6], for: .normal)
        UITabBarItem.appearance().setTitleTextAttributes([.font: tab, .kern: 0.6], for: .selected)
    }

    private static func uiFont(_ name: String, size: CGFloat, fallback: UIFont.Weight) -> UIFont {
        if isAvailable, let font = UIFont(name: name, size: size) { return font }
        return UIFont.systemFont(ofSize: size, weight: fallback)
    }
}

// MARK: - Roles

enum FFFont {
    /// Montserrat Black: big titles.
    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        FFTypography.isAvailable
            ? .custom(FFTypography.blackName, size: size, relativeTo: style)
            : .system(size: size, weight: .black)
    }

    /// Montserrat ExtraBold: smaller titles and button labels.
    static func heading(_ size: CGFloat, relativeTo style: Font.TextStyle = .headline) -> Font {
        FFTypography.isAvailable
            ? .custom(FFTypography.extraBoldName, size: size, relativeTo: style)
            : .system(size: size, weight: .heavy)
    }

    /// Montserrat Black with tabular figures, so a changing number does not shake its neighbours.
    static func numeric(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
        display(size, relativeTo: style).monospacedDigit()
    }

    /// The system monospaced face, 11 pt (12 pt with `large`), scaling with Dynamic Type.
    static func label(large: Bool = false) -> Font {
        .system(large ? .caption : .caption2, design: .monospaced, weight: .medium)
    }
}

// MARK: - Modifiers

private struct DisplayStyle: ViewModifier {
    let font: Font
    let em: CGFloat
    let lineHeight: CGFloat
    let uppercase: Bool
    @ScaledMetric private var size: CGFloat

    init(font: Font, size: CGFloat, style: Font.TextStyle, em: CGFloat, lineHeight: CGFloat, uppercase: Bool) {
        self.font = font
        self.em = em
        self.lineHeight = lineHeight
        self.uppercase = uppercase
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    func body(content: Content) -> some View {
        content
            .font(font)
            // Montserrat's natural line is about 1.22 of its size: the spacing is what is taken off.
            .lineSpacing(-(1.22 - lineHeight) * size)
            .tracking(size * em)
            .textCase(uppercase ? .uppercase : nil)
    }
}

extension View {
    /// Montserrat Black, uppercase, tight: a title. The tracking follows the size, as on the
    /// reference site: -0.02 em for small, -0.03 for medium, -0.045 for large.
    func ffDisplay(_ size: CGFloat = 28, relativeTo style: Font.TextStyle = .title, uppercase: Bool = true) -> some View {
        let em = size >= 40 ? FFTypography.Tracking.large : (size >= 22 ? FFTypography.Tracking.medium : FFTypography.Tracking.small)
        return modifier(DisplayStyle(font: FFFont.display(size, relativeTo: style), size: size, style: style,
                                     em: em, lineHeight: 1.0, uppercase: uppercase))
    }

    /// Montserrat ExtraBold, uppercase: a smaller title, a button label.
    func ffHeading(_ size: CGFloat = 17, relativeTo style: Font.TextStyle = .headline, uppercase: Bool = true) -> some View {
        modifier(DisplayStyle(font: FFFont.heading(size, relativeTo: style), size: size, style: style,
                              em: FFTypography.Tracking.small, lineHeight: 1.05, uppercase: uppercase))
    }

    /// A big number: Montserrat Black with tabular figures, which rolls when it changes.
    func ffNumeric(_ size: CGFloat = 28, relativeTo style: Font.TextStyle = .title) -> some View {
        let em = size >= 40 ? FFTypography.Tracking.huge : (size >= 22 ? FFTypography.Tracking.large : FFTypography.Tracking.medium)
        return modifier(DisplayStyle(font: FFFont.numeric(size, relativeTo: style), size: size, style: style,
                                     em: em, lineHeight: 1.0, uppercase: false))
            .contentTransition(.numericText())
    }

    /// A meta label: system monospaced, small, uppercase, spaced 0.1 em.
    func ffLabel(large: Bool = false) -> some View {
        modifier(MonoLabelStyle(large: large))
    }
}

private struct MonoLabelStyle: ViewModifier {
    let large: Bool
    @ScaledMetric(relativeTo: .caption2) private var size: CGFloat = 11

    func body(content: Content) -> some View {
        content
            .font(FFFont.label(large: large))
            .monospacedDigit()
            .tracking(size * FFTypography.Tracking.label)
            .textCase(.uppercase)
    }
}

// MARK: - Section headers

extension Section where Parent == Text, Content: View, Footer == EmptyView {
    /// A section whose header is a mono label: small, uppercase, spaced. Used in place of
    /// `Section(_:content:)`, which would draw the title in the system font.
    init(label title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) {
            Text(title.uppercased())
                .font(FFFont.label())
                .tracking(1.1)
        }
    }
}

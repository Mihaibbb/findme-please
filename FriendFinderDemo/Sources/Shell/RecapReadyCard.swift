import SwiftUI

/// "Recap-ul tău e gata": the first thing on the shell's home screen. The festival's name, the
/// message, one line and the one pink button that opens the recap.
struct RecapReadyCard: View {
    let brand: FestivalBrand
    let onOpen: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ArcField(corner: .topTrailing, rings: 4, ring: 9, color: ShellPalette.hairline)
                .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 10) {
                Text(brand.festivalName.uppercased())
                    .font(FFFont.label())
                    .tracking(2)
                    .foregroundStyle(ShellPalette.onHeroSecondary)
                Text(ShellStrings.recapReadyTitle)
                    .font(FFFont.display(26))
                    .tracking(-0.8)
                    .foregroundStyle(ShellPalette.onHero)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ShellStrings.recapReadyText)
                    .font(.subheadline)
                    .foregroundStyle(ShellPalette.onHeroSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onOpen) {
                    Text(ShellStrings.recapReadyButton).frame(maxWidth: .infinity)
                }
                .buttonStyle(.ffProminent)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shellCard(radius: 22)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ShellStrings.recapReadyAccessibility(brand.festivalName))
    }
}

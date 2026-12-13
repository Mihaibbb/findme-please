import SwiftUI

/// One news item: a symbol where the photo goes (see `ShellSlot.news`), a title and a line or two.
struct ShellNewsRow: View {
    let item: ShellNewsItem
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: item.symbol)
                .font(.title3)
                .frame(width: 42, height: 42)
                .foregroundStyle(Color.white)
                .background(ShellPalette.cardLow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).ffHeading(15, relativeTo: .headline, uppercase: false).fixedSize(horizontal: false, vertical: true)
                if !compact {
                    Text(item.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(item.when).ffLabel().foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// "Știri": the festival's news, newest first.
struct ShellNewsScreen: View {
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(ShellMock.news) { item in
                    VStack(alignment: .leading, spacing: 0) {
                        ShellPhoto(slot: ShellSlot.news(item.id - 1), symbol: item.symbol)
                            .frame(height: 120)
                            .clipped()
                        ShellNewsRow(item: item)
                            .padding(.vertical, 6)
                    }
                    .background(ShellPalette.card)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(ShellPalette.hairline, lineWidth: 1) }
                }
            }
            .padding()
        }
        .background(ShellPalette.ground)
        .navigationTitle(ShellStrings.newsScreenTitle.uppercased())
        .navigationBarTitleDisplayMode(.inline)
    }
}

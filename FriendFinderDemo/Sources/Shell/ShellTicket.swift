import SwiftUI

/// "Bilet": the wristband pass. A QR code (a throwaway payload, see `ShellMock`), the name, the
/// ticket type and the days it is valid.
struct ShellTicketScreen: View {
    private let ticket = ShellMock.ticket

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    header
                    pass
                }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(ShellPalette.hairline, lineWidth: 1) }
                .padding()

                Label(ShellStrings.ticketHint, systemImage: "wifi.slash")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
            }
            .background(ShellPalette.ground)
            .navigationTitle(ShellStrings.ticketTitle.uppercased())
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            ShellPhoto(slot: ShellSlot.ticketHero, symbol: "ticket")
            LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                ShellLogo(height: 30)
                Text("\(ShellStrings.place) · \(ShellStrings.edition)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ShellPalette.onHeroSecondary)
            }
            .foregroundStyle(ShellPalette.onHero)
            .padding(18)
        }
        .frame(height: 140)
        .clipped()
    }

    private var pass: some View {
        VStack(spacing: 18) {
            QRCodeView(text: ticket.passPayload)
                .frame(width: 210, height: 210)
                .padding(.top, 20)
                .accessibilityLabel(ShellStrings.ticketCode)
            VStack(spacing: 2) {
                Text(ticket.holder).ffHeading(22, relativeTo: .title2, uppercase: false)
                Text("\(ticket.type) · \(ticket.zone)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach(ticket.days, id: \.self) { day in
                    Label(ShellStrings.ticketDay(day), systemImage: "checkmark.circle.fill")
                        .ffLabel()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(ShellPalette.positive.opacity(0.14), in: Capsule())
                        .foregroundStyle(ShellPalette.positive)
                }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ShellStrings.ticketWristband).ffLabel().foregroundStyle(.secondary)
                    Text(ticket.wristband).font(.callout.monospaced().weight(.semibold))
                }
                Spacer()
                Image(systemName: "wave.3.right").font(.title2).foregroundStyle(Color.white)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity)
        .background(ShellPalette.card)
    }
}

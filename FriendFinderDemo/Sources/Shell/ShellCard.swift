import SwiftUI

/// "Card": the cashless card with its balance and its transactions, all demo data. The top-up
/// button only changes the number on screen.
struct ShellCardScreen: View {
    @State private var balance = ShellMock.openingBalance
    @State private var transactions = ShellMock.transactions

    var body: some View {
        NavigationStack {
            List {
                Section {
                    card
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    Button(action: topUp) {
                        Label(ShellStrings.cardTopUp, systemImage: "plus.circle.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }
                Section(ShellStrings.cardTransactions) {
                    ForEach(transactions) { transaction in
                        row(transaction)
                    }
                }
                Section {
                    Text(ShellStrings.cardDemoNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(ShellStrings.cardTitle)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                ShellLogo(height: 24)
                Spacer()
                Image(systemName: "wave.3.right").font(.title3)
            }
            Spacer(minLength: 24)
            Text(ShellStrings.cardBalance)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ShellPalette.onHeroSecondary)
            Text(ShellStrings.lei(balance))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: balance))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(ShellMock.ticket.holder)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ShellPalette.onHeroSecondary)
                .padding(.top, 6)
        }
        .foregroundStyle(ShellPalette.onHero)
        .padding(20)
        .frame(maxWidth: .infinity, minHeight: 190, alignment: .leading)
        .background(ShellPalette.heroGradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(.white.opacity(0.06))
                .frame(width: 180, height: 180)
                .offset(x: 50, y: -60)
                .clipped()
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func row(_ transaction: ShellTransaction) -> some View {
        HStack(spacing: 12) {
            Image(systemName: Self.symbol(transaction.kind))
                .frame(width: 34, height: 34)
                .foregroundStyle(ShellPalette.accent)
                .background(ShellPalette.accent.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(transaction.place).font(.body.weight(.semibold))
                Text(transaction.when).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(ShellStrings.leiSigned(transaction.amount))
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(transaction.amount > 0 ? ShellPalette.positive : Color.primary)
        }
        .accessibilityElement(children: .combine)
    }

    private static func symbol(_ kind: ShellTransaction.Kind) -> String {
        switch kind {
        case .bar: "wineglass"
        case .food: "fork.knife"
        case .merch: "tshirt"
        case .topUp: "plus"
        }
    }

    private func topUp() {
        withAnimation(.smooth) {
            balance += 50
            transactions.insert(
                ShellTransaction(id: (transactions.map(\.id).max() ?? 0) + 1, kind: .topUp, place: "Încărcare în aplicație", when: "Acum", amount: 50),
                at: 0
            )
        }
    }
}

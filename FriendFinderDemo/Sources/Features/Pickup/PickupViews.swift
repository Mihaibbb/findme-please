import SwiftUI

/// The entry on a food place card or offer: a small "Comandă" button that opens the pickup sheet.
struct PickupEntry: View {
    let placeID: String
    var title = Strings.pickupOrderHere
    /// `.outlined`: beside the queue button, the same height, with a thin line and no fill.
    var style: Style = .glass
    enum Style { case glass, outlined }
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: {
            if style == .outlined {
                // Beside the queue button: text only, the same type, so both fit on one line.
                Text(title).font(FFFont.heading(15)).lineLimit(1).fixedSize()
            } else {
                Label(title, systemImage: "bag.fill")
                    .font(.subheadline.weight(.bold))
            }
        }
        .buttonStyle(style == .outlined ? .ffOutlined : .ffGlass)
        .controlSize(style == .outlined ? .large : .small)
        .sheet(isPresented: $isOpen) { PickupSheet(placeID: placeID) }
    }
}

/// The menu while there is no order, the pickup card once there is one.
struct PickupSheet: View {
    let placeID: String?
    @Environment(\.dismiss) private var dismiss
    @State private var counts: [String: Int] = [:]
    private let center = PickupCenter.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // A quiet control, top right.
                HStack {
                    Spacer()
                    Button(Strings.pickupClose) { dismiss() }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(ShellPalette.onHeroSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                }
                .padding(.bottom, -18)
                PickupHeader()
                if let order = center.order {
                    PickupCard(order: order, onShowWay: showWay, onNewOrder: center.clear)
                } else {
                    PickupMenuView(counts: $counts)
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if center.order == nil {
                PickupOrderBar(enabled: counts.values.reduce(0, +) > 0) { center.place(placeID: placeID) }
            }
        }
        .background(ShellPalette.ground)
        .environment(\.colorScheme, .dark)
        .presentationDetents([.large])
    }

    private func showWay() {
        guard let id = center.order?.placeID else { return }
        dismiss()
        center.showWay?(id)
    }
}

/// The stand's name, "Exemplu de partener" and the one DEMO label.
struct PickupHeader: View {
    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Strings.pickupStand)
                    .ffDisplay(30)
                    .foregroundStyle(ShellPalette.onHero)
                    .accessibilityAddTraits(.isHeader)
                Text(Strings.pickupPartner)
                    .font(.subheadline)
                    .foregroundStyle(ShellPalette.onHeroSecondary)
            }
            Spacer(minLength: 8)
            Text(Strings.pickupDemo)
                .ffLabel()
                .foregroundStyle(ShellPalette.onHeroSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay { Capsule().strokeBorder(ShellPalette.hairline, lineWidth: 1) }
        }
    }
}

/// The demo menu: a stepper per item and the one primary button.
/// The order button, pinned to the bottom of the sheet above the safe area.
struct PickupOrderBar: View {
    let enabled: Bool
    let onOrder: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button(action: onOrder) {
                Text(Strings.pickupOrderButton).frame(maxWidth: .infinity)
            }
            .buttonStyle(.ffProminent)
            .controlSize(.large)
            .disabled(!enabled)
            if !enabled {
                Text(Strings.pickupItemsEmpty)
                    .font(.footnote)
                    .foregroundStyle(ShellPalette.onHeroSecondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(ShellPalette.ground)
    }
}

struct PickupMenuView: View {
    @Binding var counts: [String: Int]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(Strings.pickupMenuTitle)
                .ffLabel()
                .foregroundStyle(ShellPalette.onHeroSecondary)
            VStack(spacing: 0) {
                ForEach(Array(PickupMenu.items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().overlay(ShellPalette.hairline) }
                    PickupItemRow(item: item, count: binding(item))
                }
            }
            .padding(.horizontal, 14)
            .shellCard(radius: 16)
            Text(Strings.pickupDemoNote)
                .font(.footnote)
                .foregroundStyle(ShellPalette.onHeroSecondary)
        }
    }

    private func binding(_ item: PickupItem) -> Binding<Int> {
        Binding(get: { counts[item.id, default: 0] }, set: { counts[item.id] = $0 })
    }
}

private struct PickupItemRow: View {
    let item: PickupItem
    @Binding var count: Int

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.symbol)
                .font(.title3)
                .foregroundStyle(ShellPalette.onHero)
                .frame(width: 32)
                .accessibilityHidden(true)
            Text(item.name)
                .font(.headline)
                .foregroundStyle(ShellPalette.onHero)
            Spacer(minLength: 8)
            Stepper(value: $count, in: 0...9) {
                Text("\(count)")
                    .font(FFFont.numeric(20))
                    .foregroundStyle(count > 0 ? ShellPalette.onHero : ShellPalette.onHeroSecondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .fixedSize()
            .accessibilityLabel(Strings.pickupStepper(item.name))
        }
        .padding(.vertical, 10)
    }
}

/// The order in progress or ready: big code, QR, progress and the three steps.
struct PickupCard: View {
    let order: PickupOrder
    let onShowWay: () -> Void
    let onNewOrder: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
            PickupCardBody(order: order, now: timeline.date, onShowWay: onShowWay, onNewOrder: onNewOrder)
        }
    }
}

struct PickupCardBody: View {
    let order: PickupOrder
    let now: Date
    let onShowWay: () -> Void
    let onNewOrder: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var phase: PickupPhase { order.phase(at: now) }
    private var isReady: Bool { phase == .ready }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 14) {
                Text(Strings.pickupCodeTitle)
                    .ffLabel()
                    .foregroundStyle(ShellPalette.onHeroSecondary)
                let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    Text(order.code)
                        .font(FFFont.display(60))
                        .tracking(4)
                        .foregroundStyle(ShellPalette.onHero)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        .accessibilityLabel(order.code.map(String.init).joined(separator: " "))
                    if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    QRCodeView(text: order.code)
                        .frame(width: 96, height: 96)
                        .accessibilityLabel(Strings.pickupQRLabel)
                }
                Text(Strings.pickupShowCode)
                    .font(.footnote)
                    .foregroundStyle(ShellPalette.onHeroSecondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shellCard(radius: 16)

            statusBlock
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .shellCard(radius: 16)

            if isReady, order.placeID != nil {
                Button(action: onShowWay) {
                    Label(Strings.pickupShowWay, systemImage: "location.north.line.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.ffGlass)
                .controlSize(.large)
            }
            if isReady {
                Button(Strings.pickupNewOrder, action: onNewOrder)
                    .buttonStyle(.ffGlass)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var statusBlock: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isReady {
                // The one accent of the card.
                Text(Strings.pickupReadyNow)
                    .font(FFFont.heading(18))
                    .foregroundStyle(ShellPalette.onAccent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(ShellPalette.accentFill, in: Capsule())
            } else {
                Text(Strings.pickupReadyIn(minutes: order.minutesLeft(at: now)))
                    .font(FFFont.heading(18))
                    .foregroundStyle(ShellPalette.onHero)
            }
            ProgressView(value: order.progress(at: now))
                .progressViewStyle(PickupBarStyle())
            VStack(alignment: .leading, spacing: 10) {
                step(.received, Strings.pickupStepReceived)
                step(.preparing, Strings.pickupStepPreparing)
                step(.ready, Strings.pickupStepReady)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func step(_ step: PickupPhase, _ title: String) -> some View {
        let done = phase.rawValue >= step.rawValue
        return HStack(spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? ShellPalette.onHero : ShellPalette.hairline)
            Text(title)
                .font(.subheadline.weight(phase == step ? .bold : .regular))
                .foregroundStyle(done ? ShellPalette.onHero : ShellPalette.onHeroSecondary)
        }
    }
}

/// A thin white bar on a #303030 track.
private struct PickupBarStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        let fraction = configuration.fractionCompleted ?? 0
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(ShellPalette.hairline)
                Capsule().fill(ShellPalette.onHero).frame(width: proxy.size.width * fraction)
            }
        }
        .frame(height: 8)
    }
}

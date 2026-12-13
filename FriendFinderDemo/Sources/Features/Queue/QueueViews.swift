import FriendFinderKit
import SwiftUI

/// The queue line of a place card: the wait and the join button, or, while a ticket is active, the
/// ticket (this place) or a small pill (another place). Nothing for places without a queue.
struct QueueRow: View {
    let place: Place
    /// The place whose pickup menu the "Comandă" button opens, next to the join button.
    var orderPlaceID: String?
    let onShowRoute: () -> Void
    private let center = QueueCenter.shared

    var body: some View {
        // A place without a queue still shows the pill, so the position is visible on every card.
        if QueueModel.hasQueue(place.category) {
            content
                .environment(\.colorScheme, .dark)
        } else if let ticket = center.ticket {
            pill(ticket).environment(\.colorScheme, .dark)
        }
    }

    private func pill(_ ticket: QueueTicket) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            QueuePill(text: QueueStrings.pillElsewhere(name: ticket.placeName, position: ticket.position(at: timeline.date)))
        }
    }

    @ViewBuilder private var content: some View {
        if let ticket = center.ticket {
            if ticket.placeID == place.id {
                QueueTicketCard(ticket: ticket, onShowRoute: onShowRoute, onLeave: center.leave)
            } else {
                pill(ticket)
            }
        } else {
            QueueWaitLine(place: place, orderPlaceID: orderPlaceID) { center.join(place) }
        }
    }
}

struct QueueWaitLine: View {
    let place: Place
    var orderPlaceID: String?
    let onJoin: () -> Void

    var body: some View {
        let position = QueueModel.startPosition(place)
        let minutes = QueueModel.minutes(position: position, category: place.category)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(QueueStrings.wait(minutes: minutes))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 8)
                DemoTag()
            }
            // The bar is full at 20 minutes.
            QueueBar(value: min(1, Double(minutes) / 20), tint: .white.opacity(0.6))
            HStack(spacing: 8) {
                Button(action: onJoin) {
                    Text(QueueStrings.join).font(FFFont.heading(15)).frame(maxWidth: .infinity).lineLimit(1).minimumScaleFactor(0.8)
                }
                .buttonStyle(.ffProminent)
                .controlSize(.large)
                if let orderPlaceID {
                    PickupEntry(placeID: orderPlaceID, style: .outlined)
                }
            }
        }
        .padding(14)
        .shellCard(radius: 16, fill: ShellPalette.cardLow)
        .accessibilityElement(children: .contain)
    }
}

struct QueueTicketCard: View {
    let ticket: QueueTicket
    let onShowRoute: () -> Void
    let onLeave: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
            let position = ticket.position(at: timeline.date)
            let minutes = ticket.minutes(at: timeline.date)
            let turn = position <= 1
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(ticket.placeName)
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 8)
                    DemoTag()
                }
                if turn {
                    Text(QueueStrings.yourTurn)
                        .font(FFFont.display(30)).foregroundStyle(.white)
                    QueueBar(value: 1, tint: .white)
                    Button(action: onShowRoute) {
                        Text(QueueStrings.showRoute).font(FFFont.heading(15)).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ffProminent)
                    .controlSize(.large)
                } else {
                    Text(QueueStrings.position(position))
                        .font(FFFont.display(30)).foregroundStyle(.white).monospacedDigit()
                    Text(QueueStrings.approx(minutes: minutes))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    QueueBar(value: ticket.progress(at: timeline.date), tint: .white)
                    Text(QueueStrings.leaveHint)
                        .font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(action: onLeave) {
                    Text(QueueStrings.leave).frame(maxWidth: .infinity).lineLimit(1)
                }
                .buttonStyle(.ffOutlined)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shellCard(radius: 16, fill: ShellPalette.cardLow)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(QueueStrings.ticketLabel(name: ticket.placeName, position: position, minutes: minutes))
        }
    }
}

/// The compact line that stays visible while a ticket is active.
struct QueuePill: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "figure.stand.line.dotted.figure.stand")
            .font(.footnote.weight(.bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .shellCard(radius: 14, fill: ShellPalette.cardLow)
    }
}

struct QueueBar: View {
    let value: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(ShellPalette.hairline)
                Capsule().fill(tint).frame(width: max(6, proxy.size.width * value))
            }
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// The one "DEMO" label of a queue card: nothing here is connected to a real stand.
private struct DemoTag: View {
    var body: some View {
        Text(QueueStrings.demo)
            .font(FFFont.label())
            .tracking(1)
            .foregroundStyle(ShellPalette.onHeroSecondary)
    }
}

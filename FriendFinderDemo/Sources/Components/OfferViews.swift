import FriendFinderKit
import SwiftUI

/// Ticks at every whole second, so that a countdown reaches 0:00 at the very second its offer
/// ends (offers end on whole seconds: the signed time is whole seconds and so are the minutes).
struct WholeSecondSchedule: TimelineSchedule {
    struct Entries: Sequence, IteratorProtocol {
        var cursor: Date
        var isFirst = true

        mutating func next() -> Date? {
            if isFirst {
                isFirst = false
                return cursor
            }
            cursor = Date(timeIntervalSinceReferenceDate: cursor.timeIntervalSinceReferenceDate.rounded(.down) + 1)
            return cursor
        }
    }

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(cursor: startDate)
    }
}

/// The offers valid now, as the first section of the announcements list. Nothing is drawn while
/// there is none; an offer leaves the moment it expires (`OfferCenter.validOffers`).
struct OffersSection: View {
    let model: AppModel

    var body: some View {
        let center = model.offers
        Section {
            ForEach(center.validOffers) { offer in
                OfferCard(
                    offer: offer,
                    placeName: center.placeName(of: offer),
                    fit: center.groupFit(of: offer),
                    canShowOnMap: center.place(of: offer) != nil,
                    foodPlaceID: center.place(of: offer).flatMap { $0.category == .restaurant ? $0.id : nil },
                    onOpen: {
                        guard let place = center.place(of: offer) else { return }
                        center.noteOpened(offer)
                        model.select(.place(place.id))
                    },
                    onShown: { center.noteShown(offer) }
                )
                // The card draws its own #1A1A1A surface: the row is only a frame for it.
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
        } header: {
            Text(Strings.offersSection)
        } footer: {
            Text(Strings.offersFooter)
        }
    }
}

/// One offer: the place, the text, who it is for, and the time left, on a #1A1A1A card with a
/// hairline: white text, the place and the hint in muted white, and at most one pink element (the
/// group line when the group fits). A card whose place is on the map is a button that shows it there.
struct OfferCard: View {
    let offer: Offer
    let placeName: String?
    let fit: Offer.GroupFit
    let canShowOnMap: Bool
    /// The place's id when the offer is at a food stand: adds the pickup button.
    var foodPlaceID: String?
    let onOpen: () -> Void
    let onShown: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if canShowOnMap {
                    Button(action: onOpen) { content }
                        .buttonStyle(.plain)
                        .accessibilityHint(Strings.offerShowOnMapHint)
                } else {
                    content
                }
            }
            if let foodPlaceID { PickupEntry(placeID: foodPlaceID, title: Strings.pickupOrderAndPickUp) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .shellCard(radius: 16)
        .environment(\.colorScheme, .dark)
        .onAppear(perform: onShown)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let placeName {
                Label {
                    Text(placeName)
                        .font(.subheadline.weight(.bold))
                } icon: {
                    Image(systemName: "tag.fill")
                }
                .foregroundStyle(ShellPalette.onHeroSecondary)
            }
            Text(offer.text)
                .font(.headline)
                .foregroundStyle(ShellPalette.onHero)
                .fixedSize(horizontal: false, vertical: true)
            groupLine
            TimelineView(WholeSecondSchedule()) { timeline in
                Text(Strings.offerCountdown(offer.remaining(at: timeline.date)))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(ShellPalette.onHero)
            }
            if canShowOnMap {
                Label(Strings.offerShowOnMap, systemImage: "map")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ShellPalette.onHeroSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
    }

    @ViewBuilder private var groupLine: some View {
        switch fit {
        case .anyone:
            EmptyView()
        case let .fits(minimum):
            // The one pink element of the card: pink text on #111111 with a hairline.
            Label(Strings.offerGroupFits(minimum), systemImage: "person.3.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ShellPalette.accent)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .shellCard(radius: 14, fill: ShellPalette.cardLow)
        case let .needsMore(missing):
            // Muted white on the same chip: nothing pink while the group is too small.
            Label(Strings.offerGroupNeedsMore(missing), systemImage: "person.badge.plus")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ShellPalette.onHeroSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .shellCard(radius: 14, fill: ShellPalette.cardLow)
        }
    }

    /// One sentence for VoiceOver; whole minutes, so it is not read again every second.
    private var spokenLabel: String {
        var parts: [String] = []
        if let placeName { parts.append(placeName) }
        parts.append(offer.text)
        switch fit {
        case .anyone: break
        case let .fits(minimum): parts.append(Strings.offerGroupFits(minimum))
        case let .needsMore(missing): parts.append(Strings.offerGroupNeedsMore(missing))
        }
        parts.append(Strings.offerCountdownSpoken(offer.remaining(at: Date())))
        return parts.joined(separator: ". ")
    }
}

#Preview("Oferte") {
    let now = Date()
    List {
        Section(Strings.offersSection) {
            OfferCard(
                offer: Offer(
                    id: 1, place: .venue(id: "a000000000000002"), text: "2 la 1 la toate berile, cât ține numărătoarea.",
                    minutes: 15, groupMinimum: nil, issuedAt: now, expiresAt: now.addingTimeInterval(14 * 60 + 32)
                ),
                placeName: "Bar Universitate", fit: .anyone, canShowOnMap: true, onOpen: {}, onShown: {}
            )
            OfferCard(
                offer: Offer(
                    id: 2, place: .label("Standul de la intrare"), text: "4 beri pentru grupul tău, a patra e gratis.",
                    minutes: 30, groupMinimum: 4, issuedAt: now, expiresAt: now.addingTimeInterval(29 * 60)
                ),
                placeName: "Standul de la intrare", fit: .fits(minimum: 4), canShowOnMap: false, onOpen: {}, onShown: {}
            )
            OfferCard(
                offer: Offer(
                    id: 3, place: .unspecified, text: "6 shot-uri pentru grupuri mari, al șaselea e gratis.",
                    minutes: 60, groupMinimum: 6, issuedAt: now, expiresAt: now.addingTimeInterval(59 * 60)
                ),
                placeName: nil, fit: .needsMore(2), canShowOnMap: false, onOpen: {}, onShown: {}
            )
        }
    }
}

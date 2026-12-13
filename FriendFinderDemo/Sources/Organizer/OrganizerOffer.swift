import FriendFinderKit
import SwiftUI

// The organizer's offer template (docs/DECISIONS.md 112 and 113, docs/WIRE_FORMAT.md section 20).
// An offer is an ordinary signed announcement of kind information whose text starts with the
// machine line of `Offer`, so it goes out through the same `sendAnnouncement` as every other.
// What this adds is the form, and the cap of four offers an hour from this phone.

/// What the organizer fills in for an offer. The machine line and the whole announcement text
/// are written by the package's `Offer`, never by hand.
struct OfferDraft: Equatable {
    enum PlaceChoice: Equatable, Hashable {
        /// The text says where, or it does not matter.
        case none
        /// A place of the venue, by `Place.id`.
        case venue(String)
        /// Words the organizer types.
        case custom
    }

    /// The validities the form offers, in minutes.
    static let minutesChoices = [15, 30, 60]
    static let defaultGroupMinimum = 4

    var placeChoice: PlaceChoice = .none
    var customPlace = ""
    var text = ""
    var minutes = 15
    var isGroup = false
    var groupMinimum = OfferDraft.defaultGroupMinimum

    /// The line the phones will read, or `nil` when the place the organizer typed breaks the grammar.
    var line: Offer.Line? {
        let place: Offer.Place
        switch placeChoice {
        case .none: place = .unspecified
        case let .venue(id): place = .venue(id: id)
        case .custom: place = .label(customPlace.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let line = Offer.Line(place: place, minutes: minutes, groupMinimum: isGroup ? groupMinimum : nil)
        return Offer.machineLine(line) == nil ? nil : line
    }

    /// The whole announcement text, or `nil` when there is nothing to send yet: no text, or a
    /// place the grammar refuses.
    var announcementText: String? {
        line.flatMap { Offer.announcementText($0, humanText: text) }
    }

    /// The text the byte budget is counted on. For a place the grammar refuses it counts the
    /// place as typed, cut to the limit, so the counter does not jump while the organizer types.
    var budgetText: String {
        let place: Offer.Place
        switch placeChoice {
        case .none: place = .unspecified
        case let .venue(id): place = .venue(id: id)
        case .custom: place = .label(String(repeating: "a", count: min(max(customPlace.utf8.count, 1), Offer.maximumLabelBytes)))
        }
        let line = Offer.Line(place: place, minutes: minutes, groupMinimum: isGroup ? groupMinimum : nil)
        return (Offer.machineLine(line) ?? "") + "\n" + text
    }

    /// Bytes left in the typed place name; negative when it is too long.
    var customPlaceBytesLeft: Int {
        Offer.maximumLabelBytes - customPlace.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count
    }

    /// The typed place breaks the grammar (too long, or a `;`).
    var customPlaceIsInvalid: Bool {
        placeChoice == .custom && !customPlace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && line == nil
    }
}

enum OrganizerOffer {
    /// At most this many offers leave one organizer phone in an hour.
    static let sendsPerHour = 4
    static let sendTimesKey = "ff.organizerOfferSends"

    /// The send times kept on this phone, the ones still inside the hour.
    static func storedSendTimes(in defaults: UserDefaults, now: Date = Date()) -> [Date] {
        let times = (defaults.array(forKey: sendTimesKey) as? [Double] ?? []).map(Date.init(timeIntervalSince1970:))
        return times.filter { now.timeIntervalSince($0) < 3600 }
    }
}

extension OrganizerModel {
    private var offerCap: HourlyCap {
        _ = offerClock // read, so a view that asks follows the clock
        return HourlyCap(limit: OrganizerOffer.sendsPerHour, times: offerSendTimes)
    }

    /// How many more offers this phone may send in the hour that is running.
    var offerSendsLeft: Int { offerCap.remaining(at: Date()) }

    /// When the next offer may go, once the cap is reached.
    var offerNextSend: Date { offerCap.nextAvailable(after: Date()) }

    /// Counts a sent offer against the cap and keeps it across launches.
    func recordOfferSent(now: Date = Date()) {
        var cap = offerCap
        cap.use(at: now)
        offerSendTimes = cap.times
        defaults.set(cap.times.map(\.timeIntervalSince1970), forKey: OrganizerOffer.sendTimesKey)
    }

    /// The cap lets one more go: make the views read it again.
    func touchOfferClock() { offerClock = Date() }

    /// The announcement's validity: the offer's own, or the draft's.
    var draftMinutes: Int { offerDraft?.minutes ?? draftValidity.minutes }

    /// The announcement's kind: information for an offer.
    var sendKind: AnnouncementKind { offerDraft == nil ? draftKind : .information }

    func openOffer() {
        if offerDraft == nil { offerDraft = OfferDraft() }
        sendResult = nil
    }

    /// "Ofertă sponsor": the offer form with the example of a partner's advert for the people who
    /// pass its stand: the place "Food court" (the venue's own place when the venue file lists
    /// one with that name, so the nearness rule and the notification apply; else the words),
    /// 15 minutes, the text with the partner convention. The organizer can change all of it.
    func openSponsorOffer() {
        var draft = OfferDraft()
        if let place = places.places.first(where: { $0.name.caseInsensitiveCompare(OrganizerOfferStrings.sponsorPlace) == .orderedSame }) {
            draft.placeChoice = .venue(place.id)
        } else {
            draft.placeChoice = .custom
            draft.customPlace = OrganizerOfferStrings.sponsorPlace
        }
        draft.text = OfferText.partnerPrefix + OrganizerOfferStrings.sponsorExampleText
        draft.minutes = 15
        offerDraft = draft
        sendResult = nil
    }

    func leaveOffer() {
        offerDraft = nil
        sendResult = nil
    }
}

/// The offer form, in place of the composer's text and kind pickers while the offer template is open.
struct OrganizerOfferSection: View {
    @Bindable var model: OrganizerModel
    @FocusState private var focused: Field?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum Field { case place, text }

    private var draft: Binding<OfferDraft> {
        Binding(get: { model.offerDraft ?? OfferDraft() }, set: { model.offerDraft = $0 })
    }

    private var venuePlaces: [Place] {
        model.places.places.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Section {
            Picker(OrganizerOfferStrings.placeLabel, selection: draft.placeChoice) {
                Text(OrganizerOfferStrings.placeNone).tag(OfferDraft.PlaceChoice.none)
                ForEach(venuePlaces) { place in
                    Text(place.name).tag(OfferDraft.PlaceChoice.venue(place.id))
                }
                Text(OrganizerOfferStrings.placeCustom).tag(OfferDraft.PlaceChoice.custom)
            }
            .pickerStyle(.menu)
            if draft.wrappedValue.placeChoice == .custom { customPlaceField }
            textField
            VStack(alignment: .leading, spacing: 8) {
                Text(OrganizerOfferStrings.validityLabel)
                // Segments cannot grow with very large text; a menu can.
                if dynamicTypeSize.isAccessibilitySize {
                    validityPicker.pickerStyle(.menu)
                } else {
                    validityPills
                }
            }
            Toggle(OrganizerOfferStrings.groupToggle, isOn: draft.isGroup)
                .accessibilityHint(OrganizerOfferStrings.groupToggleHint)
            if draft.wrappedValue.isGroup {
                Stepper(
                    OrganizerOfferStrings.groupMinimum(draft.wrappedValue.groupMinimum),
                    value: draft.groupMinimum, in: Offer.groupMinimumRange
                )
            }
            if draft.wrappedValue.text.hasPrefix(OfferText.partnerPrefix) {
                Label(OrganizerOfferStrings.sponsorNote, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            capNote
            Button(OrganizerOfferStrings.leaveOffer, role: .destructive) { model.leaveOffer() }
                .buttonStyle(.borderless)
                .accessibilityHint(OrganizerOfferStrings.leaveOfferHint)
        } header: {
            Text(OrganizerOfferStrings.section)
        } footer: {
            Text(OrganizerOfferStrings.footer)
        }
        .onChange(of: model.offerDraft?.text) { _, newValue in
            if let newValue, !newValue.isEmpty, model.sendResult != nil { model.sendResult = nil }
        }
        // When the cap is reached, wake at the moment it lets one more go.
        .task(id: model.offerSendTimes) {
            guard model.offerSendsLeft == 0 else { return }
            try? await Task.sleep(for: .seconds(max(0, model.offerNextSend.timeIntervalSinceNow) + 0.5))
            guard !Task.isCancelled else { return }
            model.touchOfferClock()
        }
    }

    private var customPlaceField: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(OrganizerOfferStrings.placeCustomPlaceholder, text: draft.customPlace)
                .focused($focused, equals: .place)
                .accessibilityLabel(OrganizerOfferStrings.placeCustomLabel)
            Text(OrganizerOfferStrings.placeCustomRemaining(draft.wrappedValue.customPlaceBytesLeft))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(draft.wrappedValue.customPlaceIsInvalid ? Color.red : Color.secondary)
            Text(OrganizerOfferStrings.placeCustomNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var textField: some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextField(OrganizerOfferStrings.textPlaceholder, text: draft.text, axis: .vertical)
                .lineLimit(1...8)
                .focused($focused, equals: .text)
                .accessibilityLabel(OrganizerOfferStrings.textLabel)
                .accessibilityHint(OrganizerStrings.remaining(model.draftRemaining))
            Text(OrganizerStrings.remaining(model.draftRemaining))
                .font(.footnote.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .foregroundStyle(model.draftRemaining < 0 ? Color.red : (model.draftRemaining < 30 ? Color.orange : Color.secondary))
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    /// Duration as pills: the chosen one is filled with the theme accent and carries black text.
    private var validityPills: some View {
        HStack(spacing: 8) {
            ForEach(OfferDraft.minutesChoices, id: \.self) { minutes in
                let chosen = draft.wrappedValue.minutes == minutes
                Button { draft.wrappedValue.minutes = minutes } label: {
                    Text(OrganizerStrings.validity(minutes: minutes))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(chosen ? Color.black : Color.white)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(chosen ? ShellPalette.accentFill : Color.white.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(OrganizerStrings.validityAccessibility(minutes: minutes))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }

    private var validityPicker: some View {
        Picker(OrganizerOfferStrings.validityLabel, selection: draft.minutes) {
            ForEach(OfferDraft.minutesChoices, id: \.self) { minutes in
                Text(OrganizerStrings.validity(minutes: minutes))
                    .accessibilityLabel(OrganizerStrings.validityAccessibility(minutes: minutes))
                    .tag(minutes)
            }
        }
        .labelsHidden()
    }

    /// How many offers are left this hour, or when the next one may go.
    @ViewBuilder private var capNote: some View {
        let left = model.offerSendsLeft
        if left == 0 {
            Label(OrganizerOfferStrings.capReached(next: model.offerNextSend), systemImage: "clock.badge.exclamationmark")
                .font(.footnote)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Label(OrganizerOfferStrings.capLeft(left), systemImage: "number.circle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// How the offer will look on a phone, drawn with the card the phones use.
struct OrganizerOfferPreview: View {
    let draft: OfferDraft
    let places: [Place]

    var body: some View {
        let now = Date()
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let placeName: String? = switch draft.placeChoice {
        case .none: nil
        case let .venue(id): places.first { $0.id == id }?.name
        case .custom:
            draft.customPlace.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil : draft.customPlace.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        VStack(alignment: .leading, spacing: 8) {
            OfferCard(
                offer: Offer(
                    id: 0, place: draft.line?.place ?? .unspecified,
                    text: text.isEmpty ? OrganizerStrings.previewEmptyText : text,
                    minutes: draft.minutes, groupMinimum: draft.isGroup ? draft.groupMinimum : nil,
                    issuedAt: now, expiresAt: now.addingTimeInterval(TimeInterval(draft.minutes) * 60)
                ),
                placeName: placeName,
                fit: draft.isGroup ? .fits(minimum: draft.groupMinimum) : .anyone,
                canShowOnMap: false, onOpen: {}, onShown: {}
            )
            Text(OrganizerOfferStrings.previewNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 16)
        }
    }
}

#Preview("Ofertă") {
    OrganizerPreviewHost { model in
        OrganizerAnnouncementsScreen(model: model)
            .onAppear {
                model.offerDraft = OfferDraft(text: "2 la 1 la bere, cât ține numărătoarea.", isGroup: true)
            }
    }
}

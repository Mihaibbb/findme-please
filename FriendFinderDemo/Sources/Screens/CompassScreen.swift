import FriendFinderKit
import SwiftUI

struct CompassScreen: View {
    let model: AppModel
    let friendID: FriendID
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var distanceSize = 48.0
    /// What the last evaluation of the close-by rule said; feeds its hysteresis.
    @State private var wasClose = false

    var body: some View {
        // Read here, in the screen's own body, so a new position redraws the screen directly. The
        // heading is read only by `DirectionDial`, which redraws alone on every heading value.
        let friend = model.friends.first { $0.id == friendID }
        let me = model.me
        ScrollView {
            VStack(spacing: 24) {
                if let friend {
                    content(for: friend, me: me)
                } else {
                    goneContent
                }
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
        // The last row can be scrolled up out from under the floating tab bar.
        .contentMargins(.bottom, 84, for: .scrollContent)
        .connectionBanner(model)
        .navigationTitle(model.friendName(friendID) ?? Strings.unnamedFriend)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.setCompassFriend(friendID) }
        .onDisappear { model.setCompassFriend(nil) }
    }

    /// The GPS reading with the ultra-wideband one on top, when ranging toward this friend runs.
    private func withPrecision(_ reading: FriendCompassReading, _ range: PreciseRange?) -> FriendCompassReading {
        var reading = reading
        reading.precise = range
        return reading
    }

    /// Ultra-wideband alone, for when there is no GPS position to draw the usual compass from
    /// (indoors, mostly): the arrow when the phone gives a direction, the distance always.
    @ViewBuilder
    private func preciseOnly(_ range: PreciseRange, name: String) -> some View {
        if let relative = range.relativeDirectionDegrees {
            CompassArrow(bearing: relative, heading: 0, showsRose: false)
                .frame(width: 240, height: 240)
                .accessibilityElement()
                .accessibilityLabel(Strings.arrowLabel(target: name))
                .accessibilityValue(Strings.direction(relativeAngle: relative))
        }
        distanceText(Strings.preciseDistance(meters: range.distanceMeters))
        nextToLine(range, name: name)
    }

    /// "Ești lângă Ana": the two phones are within half a metre of each other.
    @ViewBuilder
    private func nextToLine(_ range: PreciseRange, name: String) -> some View {
        if range.distanceMeters < Self.nextToMeters {
            Text(Strings.precisionNextTo(name: name))
                .font(.title2.weight(.semibold))
                .foregroundStyle(.tint)
        }
    }

    private static let nextToMeters = 0.5

    /// One quiet line about ultra-wideband ranging: searching, measuring, or why it cannot.
    @ViewBuilder
    private func precisionNote(_ precision: PrecisionState) -> some View {
        if precision.friend == friendID,
           let text = Strings.precisionNote(precision.availability, reading: precision.reading) {
            Text(text).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    /// Ultra-wideband is measuring the distance to this friend right now.
    private var isRangingPrecisely: Bool {
        guard let precise = model.mapPrecise, precise.friend == friendID else { return false }
        return Date().timeIntervalSince(precise.at) <= 5
    }

    private var goneContent: some View {
        VStack(spacing: 20) {
            Text(Strings.compassNoNewsYet(name: model.friendName(friendID)))
                .font(.title3)
                .multilineTextAlignment(.center)
            Button(Strings.compassBack) { dismiss() }
                .buttonStyle(.ffProminent)
                .controlSize(.large)
        }
        .padding(.top, 40)
    }

    @ViewBuilder
    private func content(for friend: FriendState, me: SelfState) -> some View {
        let name = friend.name.isEmpty ? Strings.unknownFriend : friend.name
        if friend.isPaused {
            // A paused friend sends no position; whatever we still hold would be stale.
            pausedContent(name: name)
                .onAppear { wasClose = false }
            pingButton(for: friend)
        } else if let target = friend.coordinate, let mine = me.coordinate {
            // Redrawn when the freshness changes (at 60 s and 600 s), not every second.
            FreshnessTimeline(updatedAt: friend.updatedAt) { now in
                let reading = FriendCompassReading.make(
                    friend: friend, target: target, me: me, mine: mine, wasClose: wasClose, now: now
                )
                VStack(spacing: 24) {
                    // Read in its own view, so every ultra-wideband measurement redraws it.
                    PrecisionReader(model: model, friendID: friendID) { precision, range in
                        direction(withPrecision(reading, range), name: name)
                        precisionNote(precision)
                    }
                    pingButton(for: friend)
                    details(for: friend)
                }
                .onChange(of: reading.isClose, initial: true) { _, isNowClose in wasClose = isNowClose }
            }
        } else {
            // No GPS position on one side: ultra-wideband can still lead the way when it runs.
            PrecisionReader(model: model, friendID: friendID) { precision, range in
                if let range {
                    preciseOnly(range, name: name)
                } else if let proximity = friend.proximity, proximity.band < .near {
                    bandRing(proximity, name: name, opacity: 1)
                }
                precisionNote(precision)
            }
            VStack(spacing: 16) {
                ProgressView()
                Text(friend.coordinate == nil ? Strings.compassNoFriendPosition : Strings.compassNoMyPosition)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 40)
            .accessibilityElement(children: .combine)
            // Without a position the close-by memory means nothing; start afresh when it returns.
            .onAppear { wasClose = false }
            pingButton(for: friend)
            details(for: friend)
        }
    }

    /// The precise reading when there is one, the proximity display under the GPS limit, the
    /// arrow otherwise.
    @ViewBuilder
    private func direction(_ reading: FriendCompassReading, name: String) -> some View {
        let opacity = Self.opacity(for: reading.freshness)
        if let precise = reading.precise {
            // Ultra-wideband ranging (decision 46); the model starts and stops it by itself.
            if let relative = precise.relativeDirectionDegrees {
                // A reading relative to the phone: the rose would claim a north that is not there.
                CompassArrow(bearing: relative, heading: 0, showsRose: false)
                    .frame(width: 240, height: 240)
                    .accessibilityElement()
                    .accessibilityLabel(Strings.arrowLabel(target: name))
                    .accessibilityValue(Strings.direction(relativeAngle: relative))
                distanceText(Strings.preciseDistance(meters: precise.distanceMeters))
                nextToLine(precise, name: name)
            } else if !reading.isClose {
                // Precise distance, no precise direction: the GPS arrow still says which way.
                DirectionDial(heading: model.heading, bearing: reading.bearing, targetName: name, opacity: opacity)
                distanceText(Strings.preciseDistance(meters: precise.distanceMeters))
                nextToLine(precise, name: name)
            } else {
                // Too close for a GPS arrow and no precise direction yet: the ring, with the
                // precise distance, and how to get the direction.
                ProximityView(
                    title: precise.distanceMeters < Self.nextToMeters
                        ? Strings.precisionNextTo(name: name) : Strings.closeByTitle(name: name),
                    distanceLine: Strings.preciseDistance(meters: precise.distanceMeters),
                    explanation: Strings.precisionHint,
                    nearness: min(1, precise.distanceMeters / max(1, reading.closeLimit)),
                    opacity: opacity
                )
            }
        } else if let proximity = reading.proximity, proximity.band < .near {
            // No ultra-wideband, but the Bluetooth signal says the friend is within a few metres:
            // the ring uses the band's estimate, which beats a GPS distance with a wide margin.
            bandRing(proximity, name: name, opacity: opacity)
        } else if reading.isClose {
            ProximityView(
                title: Strings.closeByTitle(name: name),
                distanceLine: Strings.closeByDistance(meters: CloseBy.roundedMeters(reading.distance), margin: reading.margin),
                explanation: Strings.closeByExplanation,
                nearness: reading.distance / reading.closeLimit,
                opacity: opacity
            )
        } else {
            DirectionDial(heading: model.heading, bearing: reading.bearing, targetName: name, opacity: opacity)
            distanceText(Strings.distance(meters: reading.distance))
        }
    }

    /// The ring for a friend the Bluetooth signal puts within a few metres; it says how near, not which way.
    private func bandRing(_ proximity: FriendProximity, name: String, opacity: Double) -> some View {
        ProximityView(
            title: proximity.band == .touching ? Strings.precisionNextTo(name: name) : Strings.closeByTitle(name: name),
            distanceLine: Strings.proximityWords(proximity.band),
            explanation: Strings.proximityExplanation,
            nearness: min(1, proximity.estimatedMeters / ProximityBand.close.rangeMeters.upperBound),
            opacity: opacity
        )
    }

    private func distanceText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: distanceSize, weight: .bold, design: .rounded))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    private func pausedContent(name: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "pause.circle")
                .font(.system(size: 72))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(Strings.compassPaused(name: name))
                .font(.title3)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 40)
        .accessibilityElement(children: .combine)
    }

    /// The ping center drops the cooldown when it ends, which redraws this; no clock needed.
    private func pingButton(for friend: FriendState) -> some View {
        PingButton(
            friendName: friend.name.isEmpty ? nil : friend.name,
            myName: model.status.displayName,
            isSent: model.pings.isCoolingDown(friend.id, at: Date()),
            showsExplanation: !model.pings.hasSentPing
        ) {
            model.pings.send(to: friend.id)
        }
    }

    /// A stale position is shown dimmed, so the arrow does not claim more than it knows.
    private static func opacity(for freshness: Freshness?) -> Double {
        switch freshness {
        case .live: 1
        case .recent: 0.65
        case .old: 0.3
        case nil: 0.3
        }
    }

    /// Freshness, age, source and accuracy: the only part of the screen with a clock, once a second.
    private func details(for friend: FriendState) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let now = timeline.date
            VStack(alignment: .leading, spacing: 8) {
                if let freshness = friend.freshness(at: now) {
                    row(Strings.freshnessLabel, Strings.freshnessValue(freshness))
                }
                if let updatedAt = friend.updatedAt {
                    row(Strings.ageLabel, Strings.age(seconds: now.timeIntervalSince(updatedAt)))
                }
                row(Strings.sourceLabel, isRangingPrecisely ? Strings.sourcePrecise : Strings.source(friend.source))
                if !isRangingPrecisely, let proximity = friend.proximity {
                    row(Strings.distanceLabel, "\(Strings.proximityWords(proximity.band)) (\(Strings.sourceProximity))")
                }
                if let accuracy = friend.accuracyMeters {
                    row(Strings.accuracyLabel, Strings.accuracy(accuracy))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The compass toward one of the organizer's places: a fixed point, so no freshness and no ping,
/// but how crowded it is now. Same rules as the friend compass: the arrow follows the phone, a
/// missing heading is said in words, and under the GPS limit the distance replaces the arrow.
struct PlaceCompassScreen: View {
    let model: AppModel
    let placeID: String
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var distanceSize = 48.0
    @State private var wasClose = false

    var body: some View {
        let spot = PlaceSpot.make(model.venue, me: model.me).first { $0.id == placeID }
        let myAccuracy = model.me.accuracyMeters
        ScrollView {
            VStack(spacing: 24) {
                if let spot {
                    content(spot, myAccuracy: myAccuracy)
                } else {
                    VStack(spacing: 20) {
                        Text(Strings.placeGone)
                            .font(.title3)
                            .multilineTextAlignment(.center)
                        Button(Strings.compassBack) { dismiss() }
                            .buttonStyle(.ffProminent)
                            .controlSize(.large)
                    }
                    .padding(.top, 40)
                }
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
        // The last row can be scrolled up out from under the floating tab bar.
        .contentMargins(.bottom, 84, for: .scrollContent)
        .connectionBanner(model)
        .navigationTitle(spot?.place.name ?? Strings.placesTitle)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(_ spot: PlaceSpot, myAccuracy: Double?) -> some View {
        HStack(spacing: 10) {
            PlaceSymbol(spot: spot, size: 32)
            Text("\(Strings.placeCategory(spot.place.category)) · \(Strings.crowdLevel(spot.place.level))")
                .font(.headline)
        }
        .accessibilityElement(children: .combine)
        if let distance = spot.distance, let bearing = spot.bearing {
            let isClose = spot.isClose(myAccuracy: myAccuracy, wasClose: wasClose)
            Group {
                if spot.isHere {
                    ProximityView(
                        title: Strings.closeByInsidePlaceTitle(name: spot.place.name),
                        distanceLine: Strings.placeHere,
                        explanation: nil,
                        nearness: 0
                    )
                } else if isClose {
                    ProximityView(
                        title: Strings.closeByTitle(name: spot.place.name),
                        distanceLine: Strings.closeByDistance(
                            meters: CloseBy.roundedMeters(distance),
                            margin: CloseBy.margin(myAccuracy: myAccuracy, friendAccuracy: nil)
                        ),
                        explanation: Strings.closeByPlaceExplanation,
                        nearness: distance / (CloseBy.threshold(myAccuracy: myAccuracy, friendAccuracy: nil) * CloseBy.exitFactor)
                    )
                } else {
                    DirectionDial(heading: model.heading, bearing: bearing, targetName: spot.place.name)
                    Text(Strings.distance(meters: distance))
                        .font(.system(size: distanceSize, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
            .onChange(of: isClose, initial: true) { _, now in wasClose = now }
        } else {
            Text(Strings.placeNoMyPosition)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.top, 40)
        }
    }
}

#Preview {
    NavigationStack {
        CompassScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)), friendID: FriendID(rawValue: 0xA1))
    }
}

private struct PlaceCompassPreview: View {
    @State private var model = AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, scene: .downtown))

    var body: some View {
        NavigationStack {
            PlaceCompassScreen(model: model, placeID: "a000000000000001")
        }
    }
}

#Preview("Busolă spre un loc") {
    PlaceCompassPreview()
}

#Preview("Fără busolă") {
    NavigationStack {
        CompassScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true, hasHeading: false)), friendID: FriendID(rawValue: 0xA1))
    }
}

#Preview("Poziție veche") {
    NavigationStack {
        CompassScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)), friendID: FriendID(rawValue: 0xB2))
    }
}

#Preview("Prietenul e aproape") {
    NavigationStack {
        CompassScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)), friendID: FriendID(rawValue: 0xD4))
    }
}

#Preview("Prietenul a pus pauză") {
    NavigationStack {
        CompassScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)), friendID: FriendID(rawValue: 0xE5))
    }
}

#Preview("Prietenul a plecat") {
    NavigationStack {
        CompassScreen(model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true)), friendID: FriendID(rawValue: 0xEE))
    }
}

#Preview("Bluetooth oprit") {
    NavigationStack {
        CompassScreen(
            model: AppModel(finder: DemoFriendFinder(name: "Mihai", inGroup: true) { $0.bluetooth = .poweredOff }),
            friendID: FriendID(rawValue: 0xA1)
        )
    }
}

/// Reads the ultra-wideband state in its own body, so each measurement redraws only this part,
/// and looks again twice a second, so a measurement that stopped coming is dropped on time and
/// the screen falls back to GPS instead of showing an old number.
private struct PrecisionReader<Content: View>: View {
    let model: AppModel
    let friendID: FriendID
    @ViewBuilder let content: (PrecisionState, PreciseRange?) -> Content

    var body: some View {
        let precision = model.precision
        let sample = model.preciseSample
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let fresh = sample.flatMap { $0.friend == friendID && context.date.timeIntervalSince($0.at) <= 2 ? $0.range : nil }
            VStack(spacing: 24) { content(precision, fresh) }
                .preciseHaptics(distance: fresh?.distanceMeters)
        }
    }
}

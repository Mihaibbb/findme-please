import FriendFinderKit
import MapKit
import SwiftUI

enum MeetingStyle {
    static let color = Color.green
}

/// The flag on the map and the radar: a round badge on a short stem, the stem's foot on the
/// point, with the name above when there is one. The view's own size is the badge and the stem,
/// so a layout that places its bottom edge places the point.
struct MeetingFlag: View {
    let label: String?
    let isSelected: Bool

    static let size = CGSize(width: 40, height: 52)

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(MeetingStyle.color)
                Circle().strokeBorder(.white, lineWidth: 3)
                Image(systemName: "flag.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 38, height: 38)
            .scaleEffect(isSelected ? 1.15 : 1)
            Capsule()
                .fill(MeetingStyle.color)
                .frame(width: 4, height: 14)
        }
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
        .frame(width: Self.size.width, height: Self.size.height)
        .overlay(alignment: .top) {
            if let label {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(MeetingStyle.color, lineWidth: 1.5) }
                    .fixedSize()
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .offset(y: -26)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.2), value: isSelected)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Strings.meetingFlagLabel(name: label))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The point on the map, between the crowd layer and the friends, with a line from me to it while
/// it is selected.
struct MeetingPointMapContent: MapContent {
    let point: MeetingPoint?
    let isSelected: Bool
    let me: Coordinate?
    let onTap: () -> Void

    var body: some MapContent {
        if let point {
            if isSelected, let me {
                MapPolyline(coordinates: [Self.location(me), Self.location(point.coordinate)])
                    .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                MapPolyline(coordinates: [Self.location(me), Self.location(point.coordinate)])
                    .stroke(MeetingStyle.color, style: StrokeStyle(lineWidth: 4, lineCap: .butt, dash: [10, 7]))
            }
            Annotation(point.label ?? Strings.meetingTitle, coordinate: Self.location(point.coordinate), anchor: .bottom) {
                Button(action: onTap) {
                    MeetingFlag(label: point.label, isSelected: isSelected)
                }
                .buttonStyle(.plain)
            }
            .annotationTitles(.hidden)
        }
    }

    private static func location(_ coordinate: Coordinate) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

/// The point on the radar: placed by distance and bearing like a friend; beyond the outer ring it
/// sits on the ring, paler.
struct MeetingPointRadarLayer: View {
    let me: Coordinate
    let scale: Double
    let radius: CGFloat
    let origin: CGPoint
    @Environment(\.meetingCenter) private var meeting

    var body: some View {
        if let meeting, let point = meeting.point {
            let polar = RadarGeometry.polar(from: me, to: point.coordinate)
            let spot = RadarGeometry.point(
                distance: polar.distance, bearing: polar.bearing, scale: scale, radius: radius, center: origin
            )
            Button { meeting.select() } label: {
                MeetingFlag(label: point.label, isSelected: meeting.isSelected)
            }
            .buttonStyle(.plain)
            .opacity(spot.isBeyond ? 0.6 : 1)
            .position(x: spot.point.x, y: spot.point.y - MeetingFlag.size.height / 2)
        }
    }
}

// MARK: Long press

extension View {
    /// A long press on the map asks for a meeting point at the pressed place.
    func meetingPointLongPress(proxy: MapProxy) -> some View {
        modifier(MeetingLongPress(proxy: proxy))
    }
}

private struct MeetingLongPress: ViewModifier {
    let proxy: MapProxy
    @Environment(\.meetingCenter) private var meeting

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            LongPressGesture(minimumDuration: 0.6)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                .onEnded { value in
                    guard case let .second(true, drag?) = value,
                          let location = proxy.convert(drag.location, from: .local) else { return }
                    meeting?.askLabel(Coordinate(latitude: location.latitude, longitude: location.longitude))
                }
        )
    }
}

// MARK: Panel row

/// The first row of the people list: "Punct de întâlnire · 140 m · pus de Ana · acum 3 min".
struct MeetingPointPanelRow: View {
    let model: AppModel

    var body: some View {
        if let point = model.meeting.point {
            Button {
                model.meeting.select()
                model.panelExpanded = false
            } label: {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    HStack(spacing: 12) {
                        MeetingBadge(size: 44)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(point.label.map { "\(Strings.meetingTitle) · \($0)" } ?? Strings.meetingTitle)
                                .font(.headline)
                                .lineLimit(2)
                            Text(MeetingText.detail(point, me: model.me.coordinate, setBy: model.meeting.setByText(point), now: timeline.date))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }
}

struct MeetingBadge: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle().fill(MeetingStyle.color)
            Circle().strokeBorder(.white, lineWidth: size * 0.08)
            Image(systemName: "flag.fill")
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

enum MeetingText {
    /// Distance from me, in metres, or `nil` without my position.
    static func distance(_ point: MeetingPoint, me: Coordinate?) -> Double? {
        me.map { Geo.distanceMeters(from: $0, to: point.coordinate) }
    }

    /// "140 m · pus de Ana · acum 3 min".
    static func detail(_ point: MeetingPoint, me: Coordinate?, setBy: String, now: Date) -> String {
        var parts: [String] = []
        if let meters = distance(point, me: me) { parts.append(Strings.distance(meters: meters)) }
        parts.append(setBy)
        parts.append(Strings.age(seconds: now.timeIntervalSince(point.setAt)))
        return parts.joined(separator: " · ")
    }
}

// MARK: Card

/// The meeting point's card, in the place of the panel: name, who set it, how far, a small arrow,
/// the compass and the way to delete it.
struct MeetingPointCardSlot: View {
    let model: AppModel

    var body: some View {
        if let point = model.meeting.point {
            MeetingPointCard(
                model: model, point: point,
                onOpenCompass: { model.openMeetingCompass() },
                onClose: { model.meeting.deselect() }
            )
            .id(point.id)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

private struct MeetingPointCard: View {
    let model: AppModel
    let point: MeetingPoint
    let onOpenCompass: () -> Void
    let onClose: () -> Void

    @State private var confirmsDelete = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var compact: Bool { typeSize.isAccessibilitySize }
    private var me: Coordinate? { model.me.coordinate }
    private var distance: Double? { MeetingText.distance(point, me: me) }
    private var isClose: Bool {
        guard let distance else { return false }
        return distance < CloseBy.threshold(myAccuracy: model.me.accuracyMeters, friendAccuracy: nil)
    }
    private var title: String { point.label ?? Strings.meetingTitle }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            HStack(alignment: .top, spacing: 12) {
                MeetingBadge(size: compact ? 32 : 40)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(compact ? .headline : .title3.bold())
                        .lineLimit(compact ? 1 : 2)
                        .accessibilityAddTraits(.isHeader)
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        let age = Strings.age(seconds: timeline.date.timeIntervalSince(point.setAt))
                        VStack(alignment: .leading, spacing: 3) {
                            if let distance {
                                Text(Strings.distance(meters: distance)).font(.headline)
                            }
                            Text("\(model.meeting.setByText(point)) · \(age)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !compact, me != nil, !isClose { NoHeadingNote(heading: model.heading) }
                    if me == nil {
                        Text(Strings.meetingNoMyPosition)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                pointer
                closeButton
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { compassButton; deleteButton }
                VStack(spacing: 10) { compassButton; deleteButton }
            }
        }
        .padding(compact ? 12 : 16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
        .confirmationDialog(Strings.meetingDeleteTitle, isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button(Strings.meetingDelete, role: .destructive) { model.meeting.clear() }
            Button(Strings.cancel, role: .cancel) {}
        } message: {
            Text(Strings.meetingDeleteMessage)
        }
    }

    /// The small arrow, or the words for being close, as on the friend and place cards.
    @ViewBuilder
    private var pointer: some View {
        if let me, let distance {
            if isClose {
                let text = CloseBy.distanceText(meters: distance)
                VStack(spacing: 2) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(compact ? .title3 : .title2)
                        .foregroundStyle(.tint)
                    if !compact {
                        Text(text).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .frame(width: compact ? 44 : 84)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text)
            } else {
                SmallDirectionArrow(
                    heading: model.heading, bearing: Geo.bearingDegrees(from: me, to: point.coordinate),
                    targetName: title, compact: compact, showsWords: !compact
                )
            }
        }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark.circle.fill")
                .font(.title2)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44, alignment: .topTrailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Strings.cardClose)
    }

    private var compassButton: some View {
        Button(action: onOpenCompass) {
            Label(Strings.openCompass, systemImage: "location.north.line.fill")
                .lineLimit(1)
                .fixedSize()
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(compact ? .regular : .large)
    }

    private var deleteButton: some View {
        Button(role: .destructive) { confirmsDelete = true } label: {
            Label(Strings.meetingDelete, systemImage: "trash")
                .lineLimit(1)
                .fixedSize()
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(compact ? .regular : .large)
    }
}

// MARK: Sheet

/// The small sheet that asks for the name and puts the point.
struct MeetingPointSheet: View {
    let onSet: (String?) -> Void
    let onCancel: () -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    private var used: Int { text.utf8.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(Strings.meetingSheetTitle, systemImage: "flag.fill")
                    .font(.title3.bold())
                    .foregroundStyle(MeetingStyle.color)
                Spacer()
                Button(Strings.cancel, action: onCancel)
            }
            VStack(alignment: .leading, spacing: 6) {
                TextField(Strings.meetingNamePlaceholder, text: $text)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit { onSet(MeetingLabel.normalized(text)) }
                    .onChange(of: text) { _, new in
                        let clamped = MeetingLabel.clamped(new)
                        if clamped != new { text = clamped }
                    }
                HStack {
                    Text(Strings.meetingBytesHint)
                    Spacer()
                    Text(Strings.meetingBytes(used: used, limit: MeetingLabel.maxBytes))
                        .monospacedDigit()
                        .foregroundStyle(used >= MeetingLabel.maxBytes ? Color.orange : .secondary)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Button { onSet(MeetingLabel.normalized(text)) } label: {
                Text(Strings.meetingSet).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding()
        .presentationDetents([.height(250), .large])
        .presentationDragIndicator(.visible)
        .onAppear { focused = true }
    }
}

// MARK: Compass

/// The compass toward the meeting point: a fixed spot, so the rules of the place compass: the
/// arrow follows the phone, and under the GPS limit the distance replaces it.
struct MeetingPointCompassScreen: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var distanceSize = 48.0
    @State private var wasClose = false

    var body: some View {
        let point = model.meeting.point
        ScrollView {
            VStack(spacing: 24) {
                if let point {
                    content(point)
                } else {
                    VStack(spacing: 20) {
                        Text(Strings.meetingGone)
                            .font(.title3)
                            .multilineTextAlignment(.center)
                        Button(Strings.compassBack) { dismiss() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    }
                    .padding(.top, 40)
                }
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
        .connectionBanner(model)
        .navigationTitle(point?.label ?? Strings.meetingTitle)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(_ point: MeetingPoint) -> some View {
        Text(model.meeting.setByText(point))
            .font(.headline)
        if let mine = model.me.coordinate {
            let distance = Geo.distanceMeters(from: mine, to: point.coordinate)
            let bearing = Geo.bearingDegrees(from: mine, to: point.coordinate)
            let limit = CloseBy.threshold(myAccuracy: model.me.accuracyMeters, friendAccuracy: nil)
            let isClose = distance < (wasClose ? limit * CloseBy.exitFactor : limit)
            Group {
                if isClose {
                    ProximityView(
                        title: Strings.meetingNear,
                        distanceLine: Strings.closeByDistance(
                            meters: CloseBy.roundedMeters(distance),
                            margin: CloseBy.margin(myAccuracy: model.me.accuracyMeters, friendAccuracy: nil)
                        ),
                        explanation: Strings.closeByPlaceExplanation,
                        nearness: distance / (limit * CloseBy.exitFactor)
                    )
                } else {
                    DirectionDial(heading: model.heading, bearing: bearing, targetName: point.label ?? Strings.meetingTitle)
                    Text(Strings.distance(meters: distance))
                        .font(.system(size: distanceSize, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                }
            }
            .onChange(of: isClose, initial: true) { _, now in wasClose = now }
        } else {
            Text(Strings.meetingNoMyPosition)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.top, 40)
        }
    }
}

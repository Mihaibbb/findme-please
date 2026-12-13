import Charts
import FriendFinderKit
import SwiftUI

/// The organizer's live map: a full-screen page of organizer mode. Two layers on a dark canvas
/// drawn with SwiftUI Canvas (not MapKit): "Aglomerație", the crowd as dots drawn from counts
/// per 50 m cell through a simulated evening, and "Rețea", a simulation of a search that
/// travels from phone to phone without signal.
///
/// PRIVACY: every dot is DRAWN from a count. It is not a person and not a position; cells under
/// the reporting threshold (10) show nothing ("sub 10"). The organizer sees numbers, not persons
/// (decision 42). With the demo finder everything here is generated and works offline.
struct CrowdMapScreen: View {
    @State private var model: CrowdMapModel
    @State private var organizer: OrganizerModel
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var gestureZoom: CGFloat = 1
    @State private var gesturePan: CGSize = .zero
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let isDemo: Bool

    /// `model` lets a caller hand in a prepared map state (the offline renders do).
    @MainActor
    init(finder: any FriendFinder, model: CrowdMapModel? = nil) {
        _model = State(initialValue: model ?? CrowdMapModel())
        _organizer = State(initialValue: OrganizerModel(finder: finder))
        isDemo = finder is DemoFriendFinder
    }

    var body: some View {
        // A stable container: the clock and the streams started below must survive a page change.
        ZStack {
            switch model.section {
            case .map:
                mapPage
            case .traffic:
                TrafficScreen(model: model) { dismiss() }
            case .sponsor:
                SponsorReportScreen(model: model) { dismiss() }
            }
        }
        .task {
            organizer.start()
            #if DEBUG
            CrowdMapDebug.apply(to: model)
            #endif
            if !isDemo { await organizer.refreshStats() }
        }
        .onDisappear { model.stop(); organizer.stop() }
        .onChange(of: model.venue) { _, _ in recenter() }
    }

    /// The map itself: the first of the three pages ("Hartă", "Trafic", "Raport sponsor").
    private var mapPage: some View {
        VStack(spacing: 0) {
            topBar
            if model.layer == .crowd { statsHeader }
            noteLine
            mapArea
            mapCaption
            Group {
                if model.layer == .crowd { crowdPanel } else { meshPanel }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .background(Nibiru.ground.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    // MARK: Top

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold))
                }
                .buttonStyle(.nibiruRound)
                .accessibilityLabel(CrowdMapStrings.close)
                Text(CrowdMapStrings.title)
                    .font(.system(size: 21, weight: .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityAddTraits(.isHeader)
                SimulationChip()
                Spacer(minLength: 0)
                if zoom > 1.02 || pan != .zero {
                    Button { recenter() } label: {
                        Image(systemName: "scope").font(.system(size: 15, weight: .bold))
                    }
                    .buttonStyle(.nibiruRound)
                    .accessibilityLabel(CrowdMapStrings.recenter)
                    .transition(.opacity)
                } else if model.haloAvailable {
                    NibiruVenueMenu(model: model)
                }
            }
            OrganizerSectionPicker(selection: $model.section)
            NibiruSegmented(
                items: [(CrowdLayer.crowd, CrowdMapStrings.layerCrowd), (CrowdLayer.mesh, CrowdMapStrings.layerMesh)],
                selection: $model.layer)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: zoom > 1.02)
    }

    // MARK: Header numbers

    private var statsHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            stat(CrowdMapStrings.nowInside, value: CrowdMapFormat.number(model.totalNow), sub: nil)
            stat(CrowdMapStrings.dayPeak, value: CrowdMapFormat.number(model.dayPeak), sub: nil)
            stat(CrowdMapStrings.busiest,
                 value: model.busiest.map { CrowdMapFormat.number($0.count) } ?? "–",
                 sub: model.busiest?.name ?? CrowdMapStrings.nothingYet)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
    }

    private func stat(_ label: String, value: String, sub: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(Nibiru.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: 26, weight: .heavy))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: value)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(sub ?? " ")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Nibiru.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var noteLine: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(model.layer == .crowd ? CrowdMapStrings.privacyLine : CrowdMapStrings.meshNote)
            if !isDemo, let stats = organizer.stats {
                Text(CrowdMapStrings.serverLive(stats.activeTokens))
            }
        }
        .font(.system(size: 12, weight: .regular))
        .foregroundStyle(Nibiru.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    // MARK: Map

    private var mapArea: some View {
        GeometryReader { proxy in
            let base = CrowdViewport(size: proxy.size, bounds: model.layout.bounds, zoom: zoom, pan: pan)
            ZStack {
                ZStack {
                    let mode: CrowdLayerMode = model.layer == .crowd ? .crowd : .mesh
                    CrowdBackdropLayer(layout: model.layout, viewport: base).equatable()
                    CrowdDustLayer(
                        field: model.field, mode: mode, minute: model.minute,
                        mesh: model.mesh, meshRevision: model.meshRevision,
                        searchStarted: model.reveal >= 0, viewport: base
                    ).equatable()
                    if mode == .mesh {
                        CrowdWaveLayer(mesh: model.mesh, meshRevision: model.meshRevision, reveal: model.reveal, viewport: base).equatable()
                    }
                    CrowdLabelsLayer(
                        field: model.field, mode: mode, minute: model.minute, zoneCounts: model.zoneCounts,
                        selectedZone: model.selectedZone, viewport: base
                    ).equatable()
                    if mode == .mesh {
                        CrowdSearchLayer(
                            mesh: model.mesh, reveal: model.reveal, you: model.settings.you, friend: model.settings.friend,
                            rangeMetres: model.settings.rangeMetres, viewport: base
                        ).equatable()
                    }
                }
                // While a finger moves the map, the finished picture is only moved and scaled.
                .scaleEffect(gestureZoom)
                .offset(gesturePan)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Nibiru.hairline, lineWidth: 1))
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { tap in handleTap(tap.location, in: base) }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { gestureZoom = clampedGestureZoom($0.magnification) }
                    .onEnded { value in
                        let z = clampedGestureZoom(value.magnification)
                        pan = CGSize(width: pan.width * z, height: pan.height * z)
                        zoom *= z
                        gestureZoom = 1
                        clampPan(proxy.size)
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { gesturePan = $0.translation }
                    .onEnded { value in
                        pan = CGSize(width: pan.width + value.translation.width, height: pan.height + value.translation.height)
                        gesturePan = .zero
                        clampPan(proxy.size)
                    }
            )
            .overlay(alignment: .top) {
                if model.layer == .crowd, let index = model.selectedZone {
                    CrowdZoneCard(model: model, zone: index) { model.selectedZone = nil }
                        .padding(8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: model.selectedZone)
        }
        .padding(.horizontal, 10)
    }

    /// Under the map, not on it: where the layout comes from (12 pt, 80 % white).
    private var mapCaption: some View {
        Text(model.layout.isDemoLayout ? CrowdMapStrings.layoutNote : CrowdMapStrings.haloNote)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.8))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 6)
    }

    private func clampedGestureZoom(_ magnification: CGFloat) -> CGFloat {
        min(max(zoom * magnification, 1), 6) / zoom
    }

    private func clampPan(_ size: CGSize) {
        let limitX = size.width * zoom * 0.5, limitY = size.height * zoom * 0.5
        pan = CGSize(width: min(max(pan.width, -limitX), limitX), height: min(max(pan.height, -limitY), limitY))
        if zoom <= 1.001 { pan = .zero }
    }

    private func recenter() {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) {
            zoom = 1
            pan = .zero
        }
    }

    private func handleTap(_ location: CGPoint, in viewport: CrowdViewport) {
        let world = viewport.world(location)
        switch model.layer {
        case .crowd:
            model.selectedZone = model.field.zone(at: world)
        case .mesh:
            model.place(world)
        }
    }

    // MARK: Crowd panel

    private var crowdPanel: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button { model.togglePlaying() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.nibiruRound)
                .accessibilityLabel(model.isPlaying ? CrowdMapStrings.pause : CrowdMapStrings.play)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(CrowdMapStrings.simulatedClock) \(CrowdClock.text(minute: model.minute))")
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Slider(value: Binding(get: { Double(model.minute) }, set: { model.stopPlaying(); model.minute = Int($0) }),
                           in: 0...Double(CrowdField.minuteCount - 1))
                        .tint(.white)
                        .accessibilityLabel(CrowdMapStrings.simulatedClock)
                }
            }
            if model.venue == .nibiru {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("\(CrowdMapStrings.peakEstimate) · \(CrowdMapStrings.estimate)")
                        Spacer()
                        Text(CrowdMapFormat.number(model.nibiruPeak))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .font(.system(size: 12, weight: .medium))
                    Slider(value: Binding(get: { Double(model.nibiruPeak) }, set: { model.nibiruPeak = Int(($0 / 5000).rounded()) * 5000 }),
                           in: Double(CrowdLayout.nibiru.peakRange.lowerBound)...Double(CrowdLayout.nibiru.peakRange.upperBound),
                           onEditingChanged: { editing in if !editing { model.commitPeak() } })
                        .tint(.white)
                    Text(CrowdMapStrings.peakSource)
                        .font(.system(size: 11))
                        .foregroundStyle(Nibiru.tertiary)
                }
            } else {
                Text(CrowdMapStrings.capacityNote)
                    .font(.system(size: 11))
                    .foregroundStyle(Nibiru.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            heatLegend
        }
    }

    private var heatLegend: some View {
        HStack(spacing: 4) {
            Text(CrowdMapStrings.fewer)
            ForEach(CrowdPalette.heat.indices, id: \.self) { i in
                Circle().fill(CrowdPalette.heat[i]).frame(width: 8, height: 8)
            }
            Text(CrowdMapStrings.more)
            Spacer(minLength: 6)
            Text(CrowdMapStrings.dotValue(model.field.dotValue))
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(0.78))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: Mesh panel

    private var meshPanel: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(CrowdMapStrings.move)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Nibiru.secondary)
                placingPill(CrowdMapStrings.legendYou, color: CrowdPalette.you, selected: model.placing == .you) { model.placing = .you }
                placingPill("Prieten", color: CrowdPalette.friend, selected: model.placing == .friend) { model.placing = .friend }
                Spacer(minLength: 0)
                Button { model.startSearch(animated: !reduceMotion) } label: {
                    Text(model.isSearching ? CrowdMapStrings.searching : CrowdMapStrings.search)
                }
                .buttonStyle(.nibiruPrimary)
                .disabled(model.mesh == nil || model.isSearching)
                .opacity(model.mesh == nil ? 0.5 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(CrowdMapStrings.tapHint)
                .font(.system(size: 12))
                .foregroundStyle(Nibiru.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
            slider(CrowdMapStrings.adoption, valueText: "\(Int(model.settings.adoption * 100)) %",
                   value: Binding(get: { model.settings.adoption * 100 }, set: { model.settings.adoption = (($0 / 5).rounded() * 5) / 100 }),
                   range: 5...60)
            slider(CrowdMapStrings.range, valueText: "\(Int(model.settings.rangeMetres)) m",
                   value: Binding(get: { model.settings.rangeMetres }, set: { model.settings.rangeMetres = ($0 / 5).rounded() * 5 }),
                   range: 10...50)
            Text(model.resultLine ?? CrowdMapStrings.idle(CrowdMapMesh.originTTL))
                .font(.system(size: 13.5, weight: model.resultLine == nil ? .regular : .semibold))
                .foregroundStyle(resultColor)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: model.resultLine)
            meshLegend
        }
    }

    private var resultColor: Color {
        guard let mesh = model.mesh, model.searchDone else { return Nibiru.secondary }
        return mesh.delivered ? .white : Nibiru.busy
    }

    private func placingPill(_ title: String, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(Nibiru.raised, in: Capsule())
            .overlay(Capsule().stroke(selected ? Nibiru.pinkLine : Nibiru.hairline, lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func slider(_ title: String, valueText: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 118, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Slider(value: value, in: range, onEditingChanged: { editing in if !editing { model.settingsChanged() } })
                .tint(.white)
            Text(valueText)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
                .contentTransition(.numericText())
        }
        .frame(minHeight: 30)
    }

    /// The legend of the colours, wrapping on a phone, then the simulated time.
    private var meshLegend: some View {
        let items: [(Color, String)] = [
            (CrowdPalette.you, CrowdMapStrings.legendYou), (CrowdPalette.friend, CrowdMapStrings.legendFriend),
            (CrowdPalette.phone, CrowdMapStrings.legendPhone), (CrowdPalette.received, CrowdMapStrings.legendReceived),
            (CrowdPalette.saw, CrowdMapStrings.legendSaw), (CrowdPalette.signal, CrowdMapStrings.legendSignal),
        ]
        return NibiruFlowLayout(spacing: 12, lineSpacing: 4) {
            ForEach(items.indices, id: \.self) { i in legendItem(items[i]) }
            Text("\(CrowdMapStrings.simulatedClock) \(CrowdClock.text(minute: model.minute))")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func legendItem(_ item: (Color, String)) -> some View {
        HStack(spacing: 5) {
            Circle().fill(item.0).frame(width: 9, height: 9)
            Text(item.1)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
        }
    }
}

// MARK: Zone card

/// A small card for one tapped zone: people now, the last hour as a sparkline, the mean stay.
struct CrowdZoneCard: View {
    let model: CrowdMapModel
    let zone: Int
    let close: () -> Void

    var body: some View {
        let info = model.layout.zones[zone]
        let now = model.zoneCounts[zone]
        let series = model.field.zoneSeries(zone, endingAt: model.minute)
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(info.name)
                    .font(.system(size: 17, weight: .heavy))
                Text(CrowdMapStrings.zoneNow.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Nibiru.secondary)
                if now > 0 {
                    Text(CrowdMapFormat.number(now))
                        .font(.system(size: 26, weight: .heavy))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                } else {
                    Text(CrowdMapStrings.zoneBelow)
                        .font(.system(size: 12))
                        .foregroundStyle(Nibiru.secondary)
                }
                Text("\(CrowdMapStrings.zoneDwell): \(CrowdMapStrings.zoneDwellValue(info.dwellMinutes))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Nibiru.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(CrowdMapStrings.zoneTrend.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Nibiru.secondary)
                Chart(series, id: \.minute) { point in
                    AreaMark(x: .value("min", point.minute), y: .value("oameni", point.count))
                        .foregroundStyle(LinearGradient(colors: [Color.white.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("min", point.minute), y: .value("oameni", point.count))
                        .foregroundStyle(Color.white)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: 0...(Double(series.map(\.count).max() ?? 1) * 1.15 + 1))
                .frame(height: 64)
            }
            .frame(maxWidth: .infinity)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(CrowdMapStrings.zoneClose)
            .offset(x: 8, y: -8)
        }
        .padding(.leading, 14)
        .padding(.vertical, 10)
        .padding(.trailing, 4)
        .background(Nibiru.card.opacity(0.96), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Nibiru.hairline, lineWidth: 1))
        .foregroundStyle(.white)
    }
}

// MARK: Entry points

/// The row or card that opens the map.
extension View {
    /// Presents the live map full screen. In DEBUG, `-FFDemoOrgMap crowd|mesh` opens it at launch.
    func crowdMapCover(isPresented: Binding<Bool>, finder: any FriendFinder) -> some View {
        fullScreenCover(isPresented: isPresented) { CrowdMapScreen(finder: finder) }
    }
}

/// The first thing in the organizer panel: a card that opens the live map.
struct CrowdMapEntryCard: View {
    let finder: any FriendFinder
    @State private var shown = false

    var body: some View {
        Button { shown = true } label: {
            HStack(spacing: 12) {
                NibiruIcon(symbol: "map.fill", size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(CrowdMapStrings.entryTitle).font(.headline)
                    Text(CrowdMapStrings.entrySubtitle).font(.footnote).opacity(0.8)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).opacity(0.6)
            }
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Nibiru.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Nibiru.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .crowdMapCover(isPresented: $shown, finder: finder)
    }
}

// MARK: Shared pieces

/// "SIMULARE" next to the title: the map is a generated crowd, not a measurement.
struct SimulationChip: View {
    var body: some View {
        Text(CrowdMapStrings.simulated.uppercased())
            .font(.system(size: 12, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(.white.opacity(0.8))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Nibiru.raised, in: Capsule())
            .overlay(Capsule().stroke(Nibiru.hairline, lineWidth: 1))
            .accessibilityLabel(CrowdMapStrings.simulatedAccessibility)
    }
}

/// The venue as a small menu: "HALO · simulare" or "Nibiru · Costinești (simulare)".
struct NibiruVenueMenu: View {
    @Bindable var model: CrowdMapModel

    var body: some View {
        Menu {
            Picker(TrafficStrings.venueMenu, selection: $model.venue) {
                Text(CrowdMapStrings.venueHalo).tag(CrowdVenue.halo)
                Text(CrowdMapStrings.venueNibiru).tag(CrowdVenue.nibiru)
            }
        } label: {
            HStack(spacing: 6) {
                Text(model.venue == .halo ? "HALO" : "Nibiru")
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Nibiru.raised, in: Capsule())
            .overlay(Capsule().stroke(Nibiru.hairline, lineWidth: 1))
        }
        .accessibilityLabel("\(TrafficStrings.venueMenu): \(model.venue == .halo ? CrowdMapStrings.venueHalo : CrowdMapStrings.venueNibiru)")
    }
}

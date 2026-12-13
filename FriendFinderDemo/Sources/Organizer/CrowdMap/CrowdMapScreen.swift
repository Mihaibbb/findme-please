import Charts
import FriendFinderKit
import SwiftUI

/// The organizer's live map: a full-screen page of organizer mode. Two layers on a dark canvas
/// drawn with SwiftUI Canvas (not MapKit): "Aglomerație", the crowd as dots drawn from counts
/// per 50 m cell through a simulated evening, and "Rețea", a simulation of a search that
/// travels from phone to phone without signal.
///
/// PRIVACY: every dot is DRAWN from a count. It is not a person and not a position; cells under
/// the reporting threshold show nothing ("sub prag"). The organizer sees numbers, not persons
/// (decision 42). With the demo finder everything here is generated and works offline.
struct CrowdMapScreen: View {
    @State private var model = CrowdMapModel()
    @State private var organizer: OrganizerModel
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var gestureZoom: CGFloat = 1
    @State private var gesturePan: CGSize = .zero
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let isDemo: Bool

    init(finder: any FriendFinder) {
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
            Group {
                if model.layer == .crowd { crowdPanel } else { meshPanel }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .background(CrowdPalette.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    // MARK: Top

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .bold))
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.10), in: Circle())
                }
                .accessibilityLabel(CrowdMapStrings.close)
                VStack(alignment: .leading, spacing: 0) {
                    Text(CrowdMapStrings.title)
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                    Text(CrowdMapStrings.simulated.uppercased())
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .tracking(1.2)
                        .foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                if zoom > 1.02 || pan != .zero {
                    Button { recenter() } label: {
                        Label(CrowdMapStrings.recenter, systemImage: "scope")
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 44)
                            .background(.white.opacity(0.10), in: Capsule())
                    }
                    .transition(.opacity)
                }
            }
            OrganizerSectionPicker(selection: $model.section)
            HStack(spacing: 8) {
                if model.haloAvailable {
                    pill(CrowdMapStrings.venueHalo, selected: model.venue == .halo) { model.venue = .halo }
                    pill(CrowdMapStrings.venueNibiru, selected: model.venue == .nibiru, grow: 1.6) { model.venue = .nibiru }
                }
            }
            HStack(spacing: 8) {
                pill(CrowdMapStrings.layerCrowd, selected: model.layer == .crowd) { model.layer = .crowd }
                pill(CrowdMapStrings.layerMesh, selected: model.layer == .mesh) { model.layer = .mesh }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 6)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: zoom > 1.02)
    }

    private func pill(_ title: String, selected: Bool, grow: CGFloat = 1, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(selected ? Color.black : .white)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(selected ? Color.white : Color.white.opacity(0.10), in: Capsule())
        }
        .layoutPriority(Double(grow))
        .frame(maxWidth: .infinity)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: 26, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: value)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(sub ?? " ")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.7))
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
        .font(.system(size: 11.5, weight: .regular, design: .rounded))
        .foregroundStyle(.white.opacity(0.55))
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
                    CrowdBackdropLayer(layout: model.layout, viewport: base).equatable()
                    CrowdDotsLayer(
                        field: model.field, mode: model.layer == .crowd ? .crowd : .mesh, minute: model.minute,
                        hotspots: model.layer == .crowd ? model.hotspots : [], mesh: model.mesh,
                        meshRevision: model.meshRevision, reveal: model.reveal, viewport: base
                    ).equatable()
                    CrowdOverlayLayer(
                        field: model.field, mode: model.layer == .crowd ? .crowd : .mesh, minute: model.minute,
                        hotspots: model.layer == .crowd ? model.hotspots : [],
                        zoneCounts: model.zoneCounts, selectedZone: model.selectedZone, mesh: model.mesh,
                        reveal: model.reveal, you: model.settings.you, friend: model.settings.friend,
                        rangeMetres: model.settings.rangeMetres, viewport: base
                    ).equatable()
                }
                // While a finger moves the map, the finished picture is only moved and scaled.
                .scaleEffect(gestureZoom)
                .offset(gesturePan)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.10), lineWidth: 1))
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
            .overlay(alignment: .bottomLeading) { mapCaption }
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

    private var mapCaption: some View {
        VStack(alignment: .leading, spacing: 1) {
            if model.layout.isDemoLayout {
                Text(CrowdMapStrings.layoutNote)
            } else {
                Text(CrowdMapStrings.haloNote)
            }
        }
        .font(.system(size: 10.5, weight: .medium, design: .rounded))
        .foregroundStyle(.white.opacity(0.65))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .allowsHitTesting(false)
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
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.12), in: Circle())
                        .contentTransition(.symbolEffect(.replace))
                }
                .accessibilityLabel(model.isPlaying ? CrowdMapStrings.pause : CrowdMapStrings.play)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(CrowdMapStrings.simulatedClock) \(CrowdClock.text(minute: model.minute))")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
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
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    Slider(value: Binding(get: { Double(model.nibiruPeak) }, set: { model.nibiruPeak = Int(($0 / 5000).rounded()) * 5000 }),
                           in: Double(CrowdLayout.nibiru.peakRange.lowerBound)...Double(CrowdLayout.nibiru.peakRange.upperBound),
                           onEditingChanged: { editing in if !editing { model.commitPeak() } })
                        .tint(CrowdPalette.heat[2])
                    Text(CrowdMapStrings.peakSource)
                        .font(.system(size: 10.5, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5))
                }
            } else {
                Text(CrowdMapStrings.capacityNote)
                    .font(.system(size: 10.5, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            heatLegend
        }
    }

    private var heatLegend: some View {
        HStack(spacing: 6) {
            Text(CrowdMapStrings.fewer)
            ForEach(CrowdPalette.heat.indices, id: \.self) { i in
                Circle().fill(CrowdPalette.heat[i]).frame(width: 10, height: 10)
            }
            Text(CrowdMapStrings.more)
            Spacer()
            Text(CrowdMapStrings.dotValue(model.field.dotValue))
        }
        .font(.system(size: 11.5, weight: .medium, design: .rounded))
        .foregroundStyle(.white.opacity(0.75))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    // MARK: Mesh panel

    private var meshPanel: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(CrowdMapStrings.move)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                placingPill(CrowdMapStrings.legendYou, color: CrowdPalette.you, selected: model.placing == .you) { model.placing = .you }
                placingPill("Prieten", color: CrowdPalette.friend, selected: model.placing == .friend) { model.placing = .friend }
                Text(CrowdMapStrings.tapHint)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Button { model.startSearch() } label: {
                    Text(model.isSearching ? CrowdMapStrings.searching : CrowdMapStrings.search)
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .background(Color.white, in: Capsule())
                }
                .disabled(model.mesh == nil || model.isSearching)
                .opacity(model.mesh == nil ? 0.5 : 1)
            }
            slider(CrowdMapStrings.adoption, valueText: "\(Int(model.settings.adoption * 100)) %",
                   value: Binding(get: { model.settings.adoption * 100 }, set: { model.settings.adoption = (($0 / 5).rounded() * 5) / 100 }),
                   range: 5...60)
            slider(CrowdMapStrings.range, valueText: "\(Int(model.settings.rangeMetres)) m",
                   value: Binding(get: { model.settings.rangeMetres }, set: { model.settings.rangeMetres = ($0 / 5).rounded() * 5 }),
                   range: 10...50)
            Text(model.resultLine ?? CrowdMapStrings.idle(CrowdMapMesh.originTTL))
                .font(.system(size: 13.5, weight: model.resultLine == nil ? .regular : .semibold, design: .rounded))
                .foregroundStyle(resultColor)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: model.resultLine)
            meshLegend
        }
    }

    private var resultColor: Color {
        guard let mesh = model.mesh, model.searchDone else { return .white.opacity(0.7) }
        return mesh.delivered ? .white : Color(red: 1, green: 0.62, blue: 0.5)
    }

    private func placingPill(_ title: String, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(title).font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(selected ? Color.white.opacity(0.22) : Color.white.opacity(0.07), in: Capsule())
            .overlay(Capsule().stroke(selected ? Color.white.opacity(0.7) : .clear, lineWidth: 1))
        }
        .foregroundStyle(.white)
    }

    private func slider(_ title: String, valueText: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium, design: .rounded))
                .frame(width: 118, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Slider(value: value, in: range, onEditingChanged: { editing in if !editing { model.settingsChanged() } })
                .tint(.white)
            Text(valueText)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .frame(width: 48, alignment: .trailing)
                .contentTransition(.numericText())
        }
        .frame(minHeight: 30)
    }

    private var meshLegend: some View {
        let items: [(Color, String)] = [
            (CrowdPalette.you, CrowdMapStrings.legendYou), (CrowdPalette.friend, CrowdMapStrings.legendFriend),
            (CrowdPalette.phone, CrowdMapStrings.legendPhone), (CrowdPalette.received, CrowdMapStrings.legendReceived),
            (CrowdPalette.saw, CrowdMapStrings.legendSaw), (CrowdPalette.signal, CrowdMapStrings.legendSignal),
        ]
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { i in legendItem(items[i]) }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                ForEach(3..<6, id: \.self) { i in legendItem(items[i]) }
                Spacer(minLength: 0)
            }
            Text("\(CrowdMapStrings.simulatedClock) \(CrowdClock.text(minute: model.minute)) · \(Int(model.settings.rangeMetres)) m · \(CrowdMapStrings.hopNote)")
                .font(.system(size: 10.5, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func legendItem(_ item: (Color, String)) -> some View {
        HStack(spacing: 4) {
            Circle().fill(item.0).frame(width: 9, height: 9)
            Text(item.1)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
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
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                Text(CrowdMapStrings.zoneNow.uppercased())
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                if now > 0 {
                    Text(CrowdMapFormat.number(now))
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                } else {
                    Text(CrowdMapStrings.zoneBelow)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.white.opacity(0.7))
                }
                Text("\(CrowdMapStrings.zoneDwell): \(CrowdMapStrings.zoneDwellValue(info.dwellMinutes))")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(CrowdMapStrings.zoneTrend.uppercased())
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
                Chart(series, id: \.minute) { point in
                    AreaMark(x: .value("min", point.minute), y: .value("oameni", point.count))
                        .foregroundStyle(LinearGradient(colors: [CrowdPalette.heat[1].opacity(0.45), .clear], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("min", point.minute), y: .value("oameni", point.count))
                        .foregroundStyle(CrowdPalette.heat[1])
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
        .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.16), lineWidth: 1))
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
                Image(systemName: "map.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
            .background(CrowdPalette.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .crowdMapCover(isPresented: $shown, finder: finder)
    }
}

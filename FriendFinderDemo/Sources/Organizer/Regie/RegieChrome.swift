import SwiftUI

// The frame of the Regie on the phone: the header with the day, the bar of sections and the
// playback bar of LIVE.

// MARK: - Header

struct RegieHeader: View {
    @ObservedObject var store: RegieStore
    let section: RegiePhoneSection
    let close: () -> Void

    private var showsNumbers: Bool { [.live, .places, .groups, .campaigns].contains(section) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(BrandTheme.active.name).ffDisplay(30).foregroundStyle(.white)
                    Text(RegieStrings.screenTitle + " · " + AnalyticsStrings.moduleLine.replacingOccurrences(of: "Nibiru", with: FestivalBrand.active.displayName))
                        .ffLabel().foregroundStyle(ShellPalette.onHeroSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button(OrganizerStrings.close, action: close)
                    .font(FFFont.heading(14, relativeTo: .body))
                    .foregroundStyle(.white)
                    .frame(minWidth: 44, minHeight: 44)
            }
            if showsNumbers {
                HStack(spacing: 12) {
                    RegieDemoChip()
                    Spacer(minLength: 0)
                }
                if let dataset = store.dataset, dataset.days.count > 1 {
                    RegieDayPicker(store: store, dataset: dataset)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }
}

/// The day: one pill per day, equal widths; the chosen one is white with black type.
struct RegieDayPicker: View {
    @ObservedObject var store: RegieStore
    let dataset: AnalyticsDataset

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(dataset.days.enumerated()), id: \.element.id) { index, day in
                let isSelected = index == store.dayIndex
                Button { store.dayIndex = index } label: {
                    Text(day.label)
                        .font(FFFont.heading(14, relativeTo: .subheadline))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(isSelected ? Color.black : Color.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Capsule().fill(isSelected ? Color.white : ShellPalette.cardLow))
                        .overlay(Capsule().strokeBorder(ShellPalette.hairline, lineWidth: isSelected ? 0 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .accessibilityLabel(RegieStrings.dayPicker)
    }
}

// MARK: - Section bar

/// Mono uppercase labels that scroll sideways; the chosen one is the accent, with a line under it.
struct RegieSectionBar: View {
    @Binding var section: RegiePhoneSection

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                RegieSectionBarRow(section: $section)
                    .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(section, anchor: .center) }
            .mask(HStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 28)
            })
            .onChange(of: section) { _, new in withAnimation { proxy.scrollTo(new, anchor: .center) } }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(ShellPalette.hairline).frame(height: 1) }
        .accessibilityLabel(RegieStrings.sections)
    }
}

/// The labels of the bar in one row (the scroll view around it only moves them sideways).
struct RegieSectionBarRow: View {
    @Binding var section: RegiePhoneSection

    var body: some View {
        HStack(spacing: 4) {
            ForEach(RegiePhoneSection.allCases) { item in
                let isSelected = item == section
                Button { section = item } label: {
                    Text(RegieStrings.title(of: item))
                        .ffLabel(large: true)
                        .fontWeight(isSelected ? .bold : .medium)
                        .foregroundStyle(isSelected ? ShellPalette.accent : ShellPalette.onHeroSecondary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .overlay(alignment: .bottom) {
                            Capsule().fill(isSelected ? ShellPalette.accent : Color.clear).frame(height: 2).padding(.horizontal, 12)
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .id(item)
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
    }
}

// MARK: - Playback

/// Play or pause, the simulated hour, x1 x2 x5 and the slider over the day, pinned above the
/// bottom edge on LIVE.
struct RegiePlaybackBar: View {
    @ObservedObject var store: RegieStore

    var body: some View {
        if let day = store.day {
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    Button { store.togglePlaying() } label: {
                        Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(ShellPalette.onAccent)
                            .frame(width: 52, height: 52)
                            .background(Circle().fill(ShellPalette.accentFill))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.isPlaying ? AnalyticsStrings.pause : AnalyticsStrings.play)
                    Text(Format.clock(Int(store.minute)))
                        .ffNumeric(26, relativeTo: .title2)
                        .foregroundStyle(.white)
                        .accessibilityLabel(AnalyticsStrings.simulatedClock)
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        ForEach(RegieStore.speeds, id: \.self) { speed in
                            let isSelected = store.speed == speed
                            Button { store.speed = speed } label: {
                                Text("x\(Int(speed / 6))")
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(isSelected ? ShellPalette.accent : ShellPalette.onHeroSecondary)
                                    .frame(minWidth: 44, minHeight: 44)
                                    .background(Capsule().fill(isSelected ? ShellPalette.card : Color.clear))
                                    .overlay(Capsule().strokeBorder(isSelected ? ShellPalette.accent : Color.clear, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(AnalyticsStrings.speedLabel) x\(Int(speed / 6))")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }
                HStack(spacing: 10) {
                    Text(Format.clock(day.openMinute)).font(.footnote.monospacedDigit()).foregroundStyle(ShellPalette.onHeroSecondary)
                    Slider(value: Binding(get: { store.minute }, set: { store.seek(to: $0) }), in: day.minuteRange, step: 1)
                        .tint(ShellPalette.accent)
                        .frame(minHeight: 44)
                        .accessibilityLabel(AnalyticsStrings.timeline)
                    Text(Format.clock(day.closeMinute)).font(.footnote.monospacedDigit()).foregroundStyle(ShellPalette.onHeroSecondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(ShellPalette.ground)
            .overlay(alignment: .top) { Rectangle().fill(ShellPalette.hairline).frame(height: 1) }
        }
    }
}

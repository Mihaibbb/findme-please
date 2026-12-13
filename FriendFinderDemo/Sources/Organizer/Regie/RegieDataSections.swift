import Charts
import SwiftUI

// LOCURI, GRUPURI, CAMPANII: the phone ports of the desktop pages (PlacesView, GroupsView,
// CampaignsView). The same numbers from the same copies, the same words from `AnalyticsStrings`,
// the same order of blocks, in one column.

// MARK: - Locuri

struct RegiePlacesSection: View {
    @ObservedObject var store: RegieStore
    let dataset: AnalyticsDataset
    let day: DayData
    let openPlacesEditor: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            RegieCard {
                RegieCardTitle(title: AnalyticsStrings.placesTitle)
                VStack(spacing: 8) {
                    ForEach(Array(dataset.places.enumerated()), id: \.element.id) { index, place in
                        placeRow(index: index, place: place)
                    }
                }
                Text(AnalyticsStrings.visitsNote).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
            }
            peakHours
            flows
            RegieSecondaryButton(title: RegieStrings.editPlaces, systemImage: "mappin.and.ellipse", action: openPlacesEditor)
        }
    }

    private func placeRow(index: Int, place: VenuePlace) -> some View {
        let stats = day.stats(for: place.id)
        let visits = stats?.visits ?? 0
        let isSelected = place.id == store.selectedPlaceID
        let peak = day.peakHour(placeIndex: index)
        return Button {
            store.selectedPlaceID = place.id
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: regiePlaceSymbol(place.kind))
                        .frame(width: 24)
                        .foregroundStyle(isSelected ? Color.white : ShellPalette.onHeroSecondary)
                        .accessibilityHidden(true)
                    Text(place.name).font(.body.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 0)
                }
                HStack(alignment: .top, spacing: 8) {
                    cell(AnalyticsStrings.visitsColumn, Privacy.text(visits))
                    cell(AnalyticsStrings.dwellColumn,
                         Privacy.isShown(visits) ? AnalyticsStrings.minutes(Format.decimal(stats?.dwellMeanMinutes ?? 0)) : Privacy.belowText)
                    cell(AnalyticsStrings.peakColumn, peak.map(Format.hour) ?? Privacy.belowText)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 44)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isSelected ? ShellPalette.card : ShellPalette.ground))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? ShellPalette.accent : ShellPalette.hairline, lineWidth: isSelected ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func cell(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).ffLabel().foregroundStyle(ShellPalette.onHeroSecondary).lineLimit(1).minimumScaleFactor(0.7)
            Text(value).font(.body.weight(.bold).monospacedDigit()).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var peakHours: some View {
        let index = dataset.placeIndex(store.selectedPlaceID) ?? 0
        let hours = day.hourlyOccupancy(placeIndex: index)
        let peak = day.peakHour(placeIndex: index)
        return RegieCard {
            RegieCardTitle(title: AnalyticsStrings.peakHoursFor(dataset.places[index].name), subtitle: AnalyticsStrings.meanPeople)
            Chart(hours) { point in
                if Privacy.isShown(point.mean) {
                    RectangleMark(xStart: .value("De la", Double(point.hour) - 0.35), xEnd: .value("Până la", Double(point.hour) + 0.35),
                                  yStart: .value("Zero", 0), yEnd: .value("Persoane", Double(point.mean)))
                        .foregroundStyle(point.hour == peak ? ShellPalette.accent : RegieSeries.dim)
                        .cornerRadius(4)
                        .annotation(position: .top, spacing: 3) {
                            if point.hour == peak {
                                Text(Format.number(point.mean)).font(.footnote.weight(.bold).monospacedDigit())
                                    .foregroundStyle(ShellPalette.accent)
                            }
                        }
                }
            }
            .chartXScale(domain: Double(hours.first?.hour ?? 0) - 0.6...Double(hours.last?.hour ?? 1) + 0.6)
            .chartYScale(domain: 0...(Double(hours.map(\.mean).max() ?? 1) * 1.25 + 1))
            .chartXAxis {
                AxisMarks(values: Array(stride(from: Double((hours.first?.hour ?? 0) + 1), through: Double(hours.last?.hour ?? 0), by: 3))) { value in
                    AxisValueLabel {
                        if let hour = value.as(Double.self) { Text(Format.hour(Int(hour))).foregroundStyle(ShellPalette.onHeroSecondary) }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.08))
                    AxisValueLabel {
                        if let n = value.as(Int.self) { Text(Format.number(n)).foregroundStyle(ShellPalette.onHeroSecondary) }
                    }
                }
            }
            .frame(height: 180)
            Text(AnalyticsStrings.hoursHidden).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
        }
    }

    private var flows: some View {
        let flows = day.shownFlows(limit: 8)
        let top = Double(flows.first?.count ?? 1)
        return RegieCard {
            RegieCardTitle(title: AnalyticsStrings.flowsTitle, subtitle: AnalyticsStrings.flowsHint)
            VStack(spacing: 14) {
                ForEach(flows) { flow in
                    let involved = flow.from == store.selectedPlaceID || flow.to == store.selectedPlaceID
                    RegieBarRow(label: "\(dataset.place(flow.from)?.name ?? flow.from) → \(dataset.place(flow.to)?.name ?? flow.to)",
                                value: Format.number(flow.count),
                                fraction: Double(flow.count) / top,
                                color: involved ? RegieSeries.light : RegieSeries.dim.opacity(0.6))
                }
            }
        }
    }
}

// MARK: - Grupuri

struct RegieGroupsSection: View {
    let dataset: AnalyticsDataset
    let day: DayData

    var body: some View {
        let share = day.attendance == 0 ? 0 : Double(day.withFriendsPersons) / Double(day.attendance)
        VStack(spacing: 16) {
            RegieCard {
                RegieStat(label: AnalyticsStrings.personsCame, value: Privacy.text(day.attendance), numberSize: 44)
            }
            HStack(alignment: .top, spacing: 16) {
                RegieCard { RegieStat(label: AnalyticsStrings.groupsCount, value: Privacy.text(day.groupCount), numberSize: 30) }
                RegieCard {
                    RegieStat(label: AnalyticsStrings.averageSize, value: Format.decimal(day.averageGroupSize), numberSize: 30)
                }
            }
            RegieCard {
                RegieCardTitle(title: "\(AnalyticsStrings.alone) și \(AnalyticsStrings.withFriends.lowercased())")
                Chart {
                    SectorMark(angle: .value("Persoane", Double(day.alonePersons) + 0.0001), innerRadius: .ratio(0.64), angularInset: 3)
                        .cornerRadius(6)
                        .foregroundStyle(RegieSeries.dim)
                    SectorMark(angle: .value("Persoane", Double(day.withFriendsPersons) + 0.0001), innerRadius: .ratio(0.64), angularInset: 3)
                        .cornerRadius(6)
                        .foregroundStyle(RegieSeries.light)
                }
                .chartLegend(.hidden)
                .chartBackground { _ in
                    VStack(spacing: 2) {
                        Text(Format.percent(share)).ffNumeric(36).foregroundStyle(.white)
                        Text(AnalyticsStrings.withFriends.lowercased()).font(.subheadline).foregroundStyle(ShellPalette.onHeroSecondary)
                    }
                }
                .frame(height: 220)
                legendRow(color: RegieSeries.light, label: AnalyticsStrings.withFriends, persons: day.withFriendsPersons)
                legendRow(color: RegieSeries.dim, label: AnalyticsStrings.alone, persons: day.alonePersons)
            }
            RegieCard {
                RegieCardTitle(title: AnalyticsStrings.groupsBySize, subtitle: AnalyticsStrings.groupsBySizeHint)
                Chart(day.groups) { band in
                    BarMark(x: .value("Mărime", band.label), y: .value("Persoane", Double(band.persons)))
                        .foregroundStyle(band.persons == day.groups.map(\.persons).max() ? ShellPalette.accent : RegieSeries.dim)
                        .cornerRadius(6)
                        .annotation(position: .top, spacing: 4) {
                            VStack(spacing: 0) {
                                Text(Privacy.text(band.persons)).font(.footnote.weight(.bold).monospacedDigit())
                                Text(Format.percent(Double(band.persons) / Double(max(day.attendance, 1))))
                                    .font(.caption2.monospacedDigit()).foregroundStyle(ShellPalette.onHeroSecondary)
                            }
                            .fixedSize()
                        }
                }
                .chartYScale(domain: 0...(Double(day.groups.map(\.persons).max() ?? 1) * 1.35))
                .chartXAxis {
                    AxisMarks { _ in AxisValueLabel().font(.subheadline.weight(.semibold)).foregroundStyle(Color.white) }
                }
                .chartYAxis(.hidden)
                .frame(height: 210)
                if dataset.days.count > 1 {
                    Text(AnalyticsStrings.uniqueAcrossDays(Privacy.text(dataset.festival.uniqueAttendance), dataset.days.count))
                        .font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                }
            }
        }
    }

    private func legendRow(color: Color, label: String, persons: Int) -> some View {
        HStack(spacing: 10) {
            Circle().fill(color).frame(width: 12, height: 12).accessibilityHidden(true)
            Text(label).font(.body.weight(.semibold))
            Spacer()
            Text(Privacy.text(persons)).font(.body.weight(.bold).monospacedDigit())
            Text("· " + Format.percent(Double(persons) / Double(max(day.attendance, 1))))
                .font(.body.monospacedDigit()).foregroundStyle(ShellPalette.onHeroSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Campanii

struct RegieCampaignsSection: View {
    @ObservedObject var store: RegieStore
    let openComposer: () -> Void

    var body: some View {
        let entries = store.campaignEntries()
        let selected = entries.first { $0.id == store.selectedCampaignID } ?? entries.first
        VStack(spacing: 16) {
            RegiePrimaryButton(title: AnalyticsStrings.sendCampaign, systemImage: "paperplane.fill", action: openComposer)
            if let selected {
                list(entries, selectedID: selected.id)
                funnelCards(selected)
                funnelBars(selected.counts)
                rates(entries, selectedID: selected.id)
            } else {
                RegieCard { Text(AnalyticsStrings.noCampaigns).foregroundStyle(ShellPalette.onHeroSecondary) }
            }
        }
    }

    private func list(_ entries: [RegieCampaignEntry], selectedID: String) -> some View {
        RegieCard {
            RegieCardTitle(title: AnalyticsStrings.historyTitle)
            VStack(spacing: 8) {
                ForEach(entries) { entry in
                    let isSelected = entry.id == selectedID
                    let counts = entry.counts
                    Button {
                        store.selectedCampaignID = entry.id
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.title).font(.body.weight(.semibold)).foregroundStyle(.white)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(entry.clock).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                            HStack(spacing: 6) {
                                Text(Privacy.text(counts.delivered)).font(.body.weight(.bold).monospacedDigit())
                                Text(AnalyticsStrings.delivered.lowercased()).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                                Spacer(minLength: 4)
                                Text(Format.percent(counts.delivered == 0 ? 0 : Double(counts.conversions) / Double(counts.delivered)))
                                    .font(.body.weight(.bold).monospacedDigit())
                                Text(AnalyticsStrings.conversions.lowercased()).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                            }
                            .foregroundStyle(.white)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(isSelected ? ShellPalette.card : ShellPalette.ground))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(isSelected ? ShellPalette.accent : ShellPalette.hairline, lineWidth: isSelected ? 1.5 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private func funnelCards(_ entry: RegieCampaignEntry) -> some View {
        let c = entry.counts
        func rate(_ part: Int) -> Double { c.delivered == 0 ? 0 : Double(part) / Double(c.delivered) }
        return RegieCard {
            Text(entry.title).ffHeading(18, uppercase: false).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Text(entry.text).font(.subheadline).foregroundStyle(ShellPalette.onHeroSecondary)
                .fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                tile(AnalyticsStrings.delivered, c.delivered, caption: nil)
                tile(AnalyticsStrings.shown, c.shown, caption: AnalyticsStrings.rateOfDelivered(Format.percent(rate(c.shown))))
                tile(AnalyticsStrings.opened, c.opened, caption: AnalyticsStrings.rateOfDelivered(Format.percent(rate(c.opened))))
                tile(AnalyticsStrings.conversions, c.conversions, caption: AnalyticsStrings.rateOfDelivered(Format.percent(rate(c.conversions))))
            }
        }
    }

    private func tile(_ label: String, _ value: Int, caption: String?) -> some View {
        RegieStat(label: label, value: Privacy.text(value), caption: caption, numberSize: 28)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ShellPalette.card))
    }

    private func funnelBars(_ c: CampaignCounts) -> some View {
        let top = Double(max(c.delivered, 1))
        return RegieCard {
            RegieCardTitle(title: AnalyticsStrings.funnelTitle)
            VStack(spacing: 14) {
                RegieBarRow(label: AnalyticsStrings.delivered, value: Privacy.text(c.delivered), fraction: Double(c.delivered) / top, color: RegieSeries.light)
                RegieBarRow(label: AnalyticsStrings.shown, value: Privacy.text(c.shown), fraction: Double(c.shown) / top, color: RegieSeries.mid)
                RegieBarRow(label: AnalyticsStrings.opened, value: Privacy.text(c.opened), fraction: Double(c.opened) / top, color: RegieSeries.dim)
                RegieBarRow(label: AnalyticsStrings.conversions, value: Privacy.text(c.conversions), fraction: Double(c.conversions) / top, color: ShellPalette.accent)
            }
        }
    }

    /// The desktop draws the rates as grouped columns and their names collide at five campaigns.
    /// Here every campaign is a block with its name on its own line and three horizontal bars.
    private func rates(_ entries: [RegieCampaignEntry], selectedID: String) -> some View {
        RegieCard {
            RegieCardTitle(title: RegieStrings.rateBarsTitle, subtitle: AnalyticsStrings.ofDelivered)
            VStack(alignment: .leading, spacing: 18) {
                ForEach(entries.reversed()) { entry in
                    let c = entry.counts
                    let d = Double(max(c.delivered, 1))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(entry.title).font(.subheadline.weight(.bold))
                            .foregroundStyle(entry.id == selectedID ? Color.white : ShellPalette.onHeroSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        rateLine(AnalyticsStrings.rateShown, Double(c.shown) / d, RegieSeries.light)
                        rateLine(AnalyticsStrings.rateOpened, Double(c.opened) / d, RegieSeries.dim)
                        rateLine(AnalyticsStrings.rateConversion, Double(c.conversions) / d, entry.id == selectedID ? ShellPalette.accent : RegieSeries.mid)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func rateLine(_ label: String, _ rate: Double, _ color: Color) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
                .frame(width: 92, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
            RegieBar(fraction: rate, color: color, height: 8)
            Text(Format.percent(rate)).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
                .frame(width: 44, alignment: .trailing)
        }
    }
}

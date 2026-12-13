import FriendFinderKit
import SwiftUI

/// How the "Locuri" list is sorted.
enum PlaceOrder: Hashable {
    /// Nearest first; places with no known distance last.
    case nearest
    /// Least crowded first, ties by distance.
    case freest
}

/// The list's category filter and sort, kept for the session (the panel is rebuilt whenever a card
/// replaces it, so the choice cannot live in the panel itself). Not stored on disk.
@MainActor @Observable
final class PlaceListOptions {
    static let shared = PlaceListOptions()

    /// `nil` shows every category.
    var category: PlaceCategory?
    var order: PlaceOrder = .nearest

    /// The categories that exist in `spots`, in the order of `PlaceCategory.allCases`.
    static func categories(in spots: [PlaceSpot]) -> [PlaceCategory] {
        let present = Set(spots.map(\.place.category))
        return PlaceCategory.allCases.filter(present.contains)
    }

    /// `spots` filtered and sorted. A category that no longer exists in the data shows everything,
    /// instead of an empty list the person cannot explain.
    static func apply(_ spots: [PlaceSpot], category: PlaceCategory?, order: PlaceOrder) -> [PlaceSpot] {
        var result = spots
        if let category, spots.contains(where: { $0.place.category == category }) {
            result = spots.filter { $0.place.category == category }
        }
        // `sorted` is not stable, so every comparison falls back to the place id.
        return result.sorted { a, b in
            switch order {
            case .nearest:
                if let da = a.distance, let db = b.distance, da != db { return da < db }
                if (a.distance == nil) != (b.distance == nil) { return a.distance != nil }
            case .freest:
                if a.place.level != b.place.level { return a.place.level < b.place.level }
                if let da = a.distance, let db = b.distance, da != db { return da < db }
                if (a.distance == nil) != (b.distance == nil) { return a.distance != nil }
            }
            return a.id < b.id
        }
    }
}

/// The chips and the sort switch above the place list. The chips appear only when the data has at
/// least two categories.
struct PlaceFilterBar: View {
    let spots: [PlaceSpot]
    @Bindable var options: PlaceListOptions

    private var categories: [PlaceCategory] { PlaceListOptions.categories(in: spots) }
    private var selected: PlaceCategory? {
        options.category.flatMap { categories.contains($0) ? $0 : nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(Strings.placeSortLabel, selection: $options.order) {
                Text(Strings.placeSortNearest).tag(PlaceOrder.nearest)
                Text(Strings.placeSortFreest).tag(PlaceOrder.freest)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel(Strings.placeSortLabel)
            if categories.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip(Strings.placeFilterAll, symbol: nil, isOn: selected == nil, count: spots.count) {
                            options.category = nil
                        }
                        ForEach(categories, id: \.self) { category in
                            chip(
                                Strings.placeCategory(category), symbol: PlaceSpot.symbol(category),
                                isOn: selected == category,
                                count: spots.filter { $0.place.category == category }.count
                            ) { options.category = category }
                        }
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Strings.placeFilterLabel)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func chip(_ title: String, symbol: String?, isOn: Bool, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title).lineLimit(1).fixedSize()
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(isOn ? BrandTheme.active.onPrimary : Color.primary)
            .background(isOn ? BrandTheme.active.primary : Color.secondary.opacity(0.15), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Strings.placeFilterChipLabel(title, count: count))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

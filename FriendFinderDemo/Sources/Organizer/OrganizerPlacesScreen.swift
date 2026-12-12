import FriendFinderKit
import SwiftUI

/// The organizer's places with how crowded each is; add, edit and delete them.
struct OrganizerPlacesScreen: View {
    @Bindable var model: OrganizerModel

    @State private var pendingDelete: Place?
    @State private var deleteError: String?

    var body: some View {
        NavigationStack {
            List {
                if !model.status.venueAvailable {
                    OrganizerNote(text: OrganizerStrings.noServer, systemImage: "server.rack", tint: .orange)
                } else {
                    if let deleteError {
                        OrganizerNote(text: deleteError, systemImage: "wifi.exclamationmark", tint: .orange)
                    }
                    placesSection
                }
            }
            .navigationTitle(OrganizerStrings.placesTitle)
            .toolbar {
                OrganizerCloseButton()
                if model.status.venueAvailable {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            model.placeEditor = .new
                        } label: {
                            Label(OrganizerStrings.addPlace, systemImage: "plus")
                        }
                    }
                }
            }
            .sheet(item: $model.placeEditor) { request in
                OrganizerPlaceEditor(model: model, request: request)
            }
            .confirmationDialog(
                OrganizerStrings.deleteConfirmTitle(pendingDelete?.name ?? ""),
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { place in
                Button(OrganizerStrings.deletePlace, role: .destructive) { delete(place) }
                Button(OrganizerStrings.cancel, role: .cancel) {}
            } message: { _ in
                Text(OrganizerStrings.deleteConfirmMessage)
            }
        }
    }

    @ViewBuilder
    private var placesSection: some View {
        Section {
            if model.places.places.isEmpty {
                OrganizerNote(text: model.places.updatedAt == nil ? OrganizerStrings.placesLoading : OrganizerStrings.placesEmpty)
            }
            ForEach(model.places.places) { place in
                Button {
                    model.placeEditor = .edit(place)
                } label: {
                    OrganizerPlaceRow(place: place)
                }
                .tint(.primary)
                .swipeActions {
                    Button(OrganizerStrings.delete, role: .destructive) { pendingDelete = place }
                }
                .accessibilityAction(named: OrganizerStrings.deletePlace) { pendingDelete = place }
            }
            Button {
                model.placeEditor = .new
            } label: {
                Label(OrganizerStrings.addPlace, systemImage: "plus.circle.fill")
            }
        } footer: {
            Text(OrganizerStrings.placesFooter)
        }
    }

    private func delete(_ place: Place) {
        deleteError = nil
        Task {
            do {
                try await model.deletePlace(id: place.id)
            } catch {
                deleteError = (error as? VenueError) == .notOrganizer
                    ? OrganizerStrings.notOrganizerAnymore
                    : OrganizerStrings.deleteUnavailable
            }
        }
    }
}

/// A place: icon, name, and its level with the count below.
private struct OrganizerPlaceRow: View {
    let place: Place

    var body: some View {
        IconRowLayout {
            PlaceCategoryIcon(category: place.category)
        } content: {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(place.name)
                        .font(.body.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    CrowdLevelLine(level: place.level, count: place.count)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(place.name)
        .accessibilityValue("\(OrganizerStrings.category(place.category)), \(OrganizerStrings.levelAndCount(place.level, count: place.count))")
        .accessibilityHint(OrganizerStrings.editPlace)
    }
}

#Preview("Locuri") {
    OrganizerPreviewHost { model in
        OrganizerPlacesScreen(model: model)
    }
}

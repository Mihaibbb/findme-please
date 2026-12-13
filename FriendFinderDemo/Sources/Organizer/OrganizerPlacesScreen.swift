import FriendFinderKit
import SwiftUI

/// The organizer's places with how crowded each is; add, edit and delete them. Those changes
/// need the server: while it cannot be reached they are turned off, with the reason, and the
/// last list received stays on screen.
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
                    if !model.canEditPlaces {
                        offlineNote
                    } else if let deleteError {
                        OrganizerNote(text: deleteError, systemImage: "wifi.exclamationmark", tint: .orange)
                    }
                    placesSection
                }
            }
            .refreshable { await model.retryServer() }
            .navigationTitle(OrganizerStrings.placesTitle.uppercased())
            .toolbar {
                OrganizerCloseButton()
                if model.status.venueAvailable {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            model.placeEditor = .new
                        } label: {
                            Label(OrganizerStrings.addPlace, systemImage: "plus")
                        }
                        .disabled(!model.canEditPlaces)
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

    /// Why editing is off, and a way to ask the server again from this tab: only the dashboard
    /// used to, so a tab left read-only by one failed call could not recover.
    private var offlineNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            OrganizerNote(
                text: model.status.internetReachable ? OrganizerStrings.placesServerDown : OrganizerStrings.placesOffline,
                systemImage: model.status.internetReachable ? "wifi.exclamationmark" : "wifi.slash",
                tint: .orange
            )
            Button(OrganizerStrings.tryAgain) {
                Task { await model.retryServer() }
            }
            .buttonStyle(.ffGlass)
            .disabled(model.isLoadingStats)
        }
    }

    @ViewBuilder
    private var placesSection: some View {
        Section {
            if model.places.places.isEmpty {
                OrganizerNote(text: model.places.updatedAt == nil ? OrganizerStrings.placesLoading : OrganizerStrings.placesEmpty)
            }
            ForEach(model.places.places) { place in
                if model.canEditPlaces {
                    Button {
                        model.placeEditor = .edit(place)
                    } label: {
                        OrganizerPlaceRow(place: place, editable: true)
                    }
                    .tint(.primary)
                    .swipeActions {
                        Button(OrganizerStrings.delete, role: .destructive) { pendingDelete = place }
                    }
                    .accessibilityAction(named: OrganizerStrings.deletePlace) { pendingDelete = place }
                } else {
                    // Read only: still readable, without a chevron that promises an editor.
                    OrganizerPlaceRow(place: place, editable: false)
                }
            }
            Button {
                model.placeEditor = .new
            } label: {
                Label(OrganizerStrings.addPlace, systemImage: "plus.circle.fill")
            }
            .disabled(!model.canEditPlaces)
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
    let editable: Bool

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
                if editable {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(place.name)
        .accessibilityValue("\(OrganizerStrings.category(place.category)), \(OrganizerStrings.levelAndCount(place.level, count: place.count))")
        .accessibilityHint(editable ? OrganizerStrings.editPlace : "")
    }
}

#Preview("Locuri") {
    OrganizerPreviewHost(preset: { $0.internetReachable = true }) { model in
        OrganizerPlacesScreen(model: model)
    }
}

#Preview("Locuri, fără internet") {
    OrganizerPreviewHost { model in
        OrganizerPlacesScreen(model: model)
    }
}

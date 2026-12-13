import FriendFinderKit
import MapKit
import SwiftUI

/// Creates or edits a place: name, category, radius and a position chosen by moving a small
/// map under a centre cross.
///
/// Privacy: the map only draws. No search, geocoding, directions or MapKit location dot; my
/// position, when known, comes from the package.
struct OrganizerPlaceEditor: View {
    let model: OrganizerModel
    let request: PlaceEditorRequest

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var category: PlaceCategory
    @State private var radius: Double
    /// The map's centre, which is where the place goes.
    @State private var centre: Coordinate?
    @State private var camera: MapCameraPosition
    /// Whether the organizer placed the cross: always for an existing place; for a new one,
    /// only after moving the map or choosing "Pune locul unde sunt eu". Where the map happens
    /// to open is not a choice.
    @State private var positionChosen: Bool
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var confirmsDelete = false

    /// How much map the editor shows, as a multiple of the place's diameter, at least this wide.
    private static let minimumMapMeters = 300.0

    init(model: OrganizerModel, request: PlaceEditorRequest) {
        self.model = model
        self.request = request
        let place: Place? = if case let .edit(place) = request { place } else { nil }
        let radius = Double(place?.radiusMeters ?? 30)
        _name = State(initialValue: place?.name ?? "")
        _category = State(initialValue: place?.category ?? .restaurant)
        _radius = State(initialValue: radius)
        let start = place?.coordinate ?? model.myPosition ?? Self.centroid(of: model.places.places)
        _centre = State(initialValue: start)
        _camera = State(initialValue: start.map { Self.camera(around: $0, radius: radius) } ?? .automatic)
        _positionChosen = State(initialValue: place != nil)
    }

    private var editedPlace: Place? {
        if case let .edit(place) = request { place } else { nil }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(label: OrganizerStrings.placeName) {
                    FFTextField(placeholder: OrganizerStrings.placeNamePlaceholder, text: $name, icon: "mappin.circle.fill")
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.done)
                        .accessibilityLabel(OrganizerStrings.placeName)
                    Picker(OrganizerStrings.placeCategory, selection: $category) {
                        ForEach(PlaceCategory.allCases, id: \.self) { category in
                            Label(OrganizerStrings.category(category), systemImage: category.symbolName)
                                .tag(category)
                        }
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(OrganizerStrings.placeRadius(Int(radius)))
                        Slider(value: $radius, in: Self.radiusBounds, step: 5) {
                            Text(OrganizerStrings.placeRadiusLabel)
                        } minimumValueLabel: {
                            Text(OrganizerStrings.meters(PlaceDraft.radiusRange.lowerBound)).font(.caption)
                        } maximumValueLabel: {
                            Text(OrganizerStrings.meters(PlaceDraft.radiusRange.upperBound)).font(.caption)
                        }
                        .accessibilityValue(OrganizerStrings.meters(Int(radius)))
                    }
                }
                positionSection
                if !model.canEditPlaces {
                    Section {
                        OrganizerNote(text: OrganizerStrings.placesOffline, systemImage: "wifi.slash", tint: .orange)
                    }
                }
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.red)
                    }
                }
                if editedPlace != nil {
                    Section {
                        Button(OrganizerStrings.deletePlace, role: .destructive) { confirmsDelete = true }
                            .disabled(isSaving || !model.canEditPlaces)
                    }
                }
            }
            .navigationTitle(editedPlace == nil ? OrganizerStrings.addPlace : OrganizerStrings.editPlace)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(OrganizerStrings.cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button(OrganizerStrings.save, action: save)
                            .disabled(!model.canEditPlaces)
                    }
                }
            }
            .interactiveDismissDisabled(isSaving)
            .confirmationDialog(
                OrganizerStrings.deleteConfirmTitle(editedPlace?.name ?? ""),
                isPresented: $confirmsDelete,
                titleVisibility: .visible
            ) {
                Button(OrganizerStrings.deletePlace, role: .destructive, action: delete)
                Button(OrganizerStrings.cancel, role: .cancel) {}
            } message: {
                Text(OrganizerStrings.deleteConfirmMessage)
            }
        }
    }

    private static var radiusBounds: ClosedRange<Double> {
        Double(PlaceDraft.radiusRange.lowerBound)...Double(PlaceDraft.radiusRange.upperBound)
    }

    // MARK: Position

    private var positionSection: some View {
        Section {
            Text(positionHint)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            map
                .frame(height: 280)
                .listRowInsets(EdgeInsets())
            if let mine = model.myPosition {
                Button {
                    camera = Self.camera(around: mine, radius: radius)
                    positionChosen = true
                } label: {
                    Label(OrganizerStrings.useMyPosition, systemImage: "location")
                }
            }
        } header: {
            Text(OrganizerStrings.placePosition)
        }
    }

    private var map: some View {
        Map(position: $camera, interactionModes: [.pan, .zoom]) {
            ForEach(model.places.places.filter { $0.id != editedPlace?.id }) { place in
                MapCircle(center: Self.location(place.coordinate), radius: Double(place.radiusMeters))
                    .foregroundStyle(.gray.opacity(0.15))
                    .stroke(.gray.opacity(0.6), lineWidth: 1)
                Marker(place.name, systemImage: place.category.symbolName, coordinate: Self.location(place.coordinate))
                    .tint(.gray)
            }
            if let mine = model.myPosition {
                Annotation(OrganizerStrings.me, coordinate: Self.location(mine), anchor: .center) {
                    Circle()
                        .fill(BrandTheme.active.me)
                        .frame(width: 14, height: 14)
                        .overlay { Circle().stroke(.white, lineWidth: 3) }
                        .shadow(radius: 1)
                }
                .annotationTitles(.hidden)
            }
            if let centre {
                MapCircle(center: Self.location(centre), radius: radius)
                    .foregroundStyle(Color.primary.opacity(0.12))
                    .stroke(BrandTheme.active.primary, lineWidth: 2)
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapScaleView() }
        .onMapCameraChange(frequency: .continuous) { context in
            centre = Coordinate(latitude: context.region.center.latitude, longitude: context.region.center.longitude)
            // Only a pan or zoom by the organizer counts as choosing, not where the map opened.
            if camera.positionedByUser { positionChosen = true }
        }
        .onChange(of: camera) { _, position in
            if position.positionedByUser { positionChosen = true }
        }
        .overlay {
            Image(systemName: "plus")
                .font(.title.weight(.semibold))
                .foregroundStyle(Color.white)
                .shadow(color: .black, radius: 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityLabel(OrganizerStrings.placeMapLabel)
    }

    private var positionHint: String {
        if positionChosen { return OrganizerStrings.placePositionHint }
        // Neither my position nor any place was known: the map shows MapKit's default region.
        if model.myPosition == nil, model.places.places.isEmpty, editedPlace == nil {
            return OrganizerStrings.placePositionUnknown
        }
        return OrganizerStrings.placePositionHint
    }

    // MARK: Actions

    private func save() {
        errorMessage = nil
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = OrganizerStrings.nameMissing
            return
        }
        guard trimmed.count <= PlaceDraft.nameLengthRange.upperBound,
              trimmed.utf16.count <= PlaceDraft.nameLengthRange.upperBound else {
            errorMessage = OrganizerStrings.nameTooLong
            return
        }
        guard positionChosen, centre != nil else {
            errorMessage = OrganizerStrings.placePositionMissing
            return
        }
        guard let centre,
              let draft = try? PlaceDraft(name: trimmed, category: category, coordinate: centre, radiusMeters: Int(radius)).validated() else {
            errorMessage = OrganizerStrings.placeInvalid
            return
        }
        isSaving = true
        Task {
            do {
                try await model.savePlace(draft, id: editedPlace?.id)
                isSaving = false
                dismiss()
            } catch {
                isSaving = false
                errorMessage = Self.message(for: error, unavailable: OrganizerStrings.placeUnavailable)
            }
        }
    }

    private func delete() {
        guard let place = editedPlace else { return }
        errorMessage = nil
        isSaving = true
        Task {
            do {
                try await model.deletePlace(id: place.id)
                isSaving = false
                dismiss()
            } catch {
                isSaving = false
                errorMessage = Self.message(for: error, unavailable: OrganizerStrings.deleteUnavailable)
            }
        }
    }

    private static func message(for error: Error, unavailable: String) -> String {
        switch error as? VenueError {
        case .notOrganizer: OrganizerStrings.notOrganizerAnymore
        case .invalidPlace: OrganizerStrings.placeInvalid
        case .unavailable, nil: unavailable
        }
    }

    // MARK: Geometry

    private static func location(_ coordinate: Coordinate) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    private static func camera(around coordinate: Coordinate, radius: Double) -> MapCameraPosition {
        let meters = max(minimumMapMeters, radius * 2 * 3)
        return .region(MKCoordinateRegion(center: location(coordinate), latitudinalMeters: meters, longitudinalMeters: meters))
    }

    /// The middle of the existing places, to open the map over the venue; `nil` without places.
    private static func centroid(of places: [Place]) -> Coordinate? {
        guard !places.isEmpty else { return nil }
        let count = Double(places.count)
        return Coordinate(
            latitude: places.map(\.coordinate.latitude).reduce(0, +) / count,
            longitude: places.map(\.coordinate.longitude).reduce(0, +) / count
        )
    }
}

#Preview("Loc nou") {
    OrganizerPreviewHost(preset: { $0.internetReachable = true }) { model in
        OrganizerPlaceEditor(model: model, request: .new)
    }
}

#Preview("Loc nou, fără internet") {
    OrganizerPreviewHost { model in
        OrganizerPlaceEditor(model: model, request: .new)
    }
}

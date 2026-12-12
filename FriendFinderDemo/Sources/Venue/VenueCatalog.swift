import FriendFinderKit
import Foundation
import MapKit
import os
import SwiftUI

/// Every venue file in the app, read and checked once.
///
/// A file that cannot be read or fails the checks is skipped with a log line that names the file
/// and the problem, never a coordinate; the app carries on without that venue.
enum VenueCatalog {
    private static let log = Logger(subsystem: "app.findme.FriendFinderDemo", category: "venue")

    /// The venues, in file-name order.
    static let plans: [VenuePlan] = load(urls: bundledURLs())

    /// Decodes and checks one file's bytes; `nil` (and a log line) when it is not a usable venue.
    static func decode(_ data: Data, fileName: String) -> VenuePlan? {
        let plan: VenuePlan
        do {
            plan = try JSONDecoder().decode(VenuePlan.self, from: data)
        } catch {
            log.error("Venue file \(fileName, privacy: .public) cannot be read: \(String(describing: type(of: error)), privacy: .public)")
            return nil
        }
        if let problem = plan.problem() {
            log.error("Venue file \(fileName, privacy: .public) is not usable: \(problem, privacy: .public)")
            return nil
        }
        return plan
    }

    /// Reads every file; a second venue with an id already seen is dropped.
    static func load(urls: [URL]) -> [VenuePlan] {
        var seen = Set<String>()
        var result: [VenuePlan] = []
        for url in urls {
            guard let data = try? Data(contentsOf: url) else {
                log.error("Venue file \(url.lastPathComponent, privacy: .public) cannot be opened")
                continue
            }
            guard let plan = decode(data, fileName: url.lastPathComponent) else { continue }
            guard seen.insert(plan.id).inserted else {
                log.error("Venue file \(url.lastPathComponent, privacy: .public) repeats the id of another venue")
                continue
            }
            result.append(plan)
        }
        return result
    }

    /// The `.json` files in the app. The app has no other JSON resource, so nothing else is read;
    /// the asset catalog is compiled into one file and is not among them.
    private static func bundledURLs() -> [URL] {
        let bundle = Bundle.main
        let urls = (bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            + (bundle.urls(forResourcesWithExtension: "json", subdirectory: "Resources") ?? [])
            + (bundle.urls(forResourcesWithExtension: "json", subdirectory: "Venue/Resources") ?? [])
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The venue the camera, the 3D view and the helper line talk about: the one whose centre is
    /// nearest to `coordinate`, or the first when there is no position.
    static func focus(near coordinate: Coordinate?) -> VenuePlan? {
        guard let coordinate else { return plans.first }
        return plans.min { $0.distanceToCenter(from: coordinate) < $1.distanceToCenter(from: coordinate) }
    }

    /// The map's first view when there is no position and no friend: the venue instead of the world.
    static var initialPosition: MapCameraPosition {
        guard let plan = plans.first else { return .automatic }
        let (east, north) = VenueGeometry.extent(of: plan.outlineCoordinates)
        let side = max(east, north, 60) * 2.4
        return .region(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: plan.center.latitude, longitude: plan.center.longitude),
            latitudinalMeters: side, longitudinalMeters: side
        ))
    }
}

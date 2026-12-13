#if DEBUG
import Foundation

/// DEBUG launch arguments of the 3D venue screen, for screenshots and for measuring on a phone.
/// None of them exists in a release build.
///
/// - `-FFSceneStats YES`: SceneKit's statistics overlay (frames per second, draw calls, triangles).
/// - `-FFDemoVenueAngle east|north|top|close|west` (with `-FFDemoData YES -FFDemoVenueView 3d`): starts the
///   camera at another angle and skips the intro move. Without it the camera starts south-west.
/// - `-FFDemoVenueNudge YES`: two seconds in, in the middle of the intro, behaves as if a finger touched
///   and turned the view a hair: the camera must stay where the intro had got to, not jump.
enum VenueSceneDebug {
    static var nudges: Bool { UserDefaults.standard.bool(forKey: "FFDemoVenueNudge") }

    static var showsStatistics: Bool { UserDefaults.standard.bool(forKey: "FFSceneStats") }

    /// The camera the launch asks for, or `nil` for the normal start.
    static func orbit() -> (yaw: Float, elevation: Float, zoom: Float)? {
        guard let name = UserDefaults.standard.string(forKey: "FFDemoVenueAngle") else { return nil }
        switch name {
        case "east": return (1.9, 0.5, 1)
        case "north": return (3.5, 0.42, 1)
        case "top": return (-0.5, 1.25, 1)
        case "close": return (-0.35, 0.36, 0.5)
        case "west": return (-1.45, 0.38, 0.6)
        default: return nil
        }
    }
}
#endif

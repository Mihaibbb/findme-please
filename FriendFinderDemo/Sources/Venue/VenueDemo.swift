import Foundation

/// DEBUG launch arguments of the venue feature, kept here so the app's own launch list stays as it is.
///
/// - `-FFDemoScene venue` (with `-FFDemoData YES`): the demo puts me on the forecourt of the first
///   venue, friends in each hall, in the car park and 200 m away. Without it the demo stays in the
///   downtown scene, as before.
/// - `-FFDemoVenueView 3d|camera|flat|close` (with `-FFDemoData YES`): opens the 3D screen, flies the
///   tilted camera, or looks straight down from 600 m or 260 m. Unrelated to `-FFDemoNoVenue`, which
///   means "no backend".
enum VenueDemo {
    /// The scene the demo finder starts in: `scene`, unless the launch asks for the venue scene
    /// on top of the downtown one. Always `scene` in a release build.
    static func resolved(_ scene: DemoFriendFinder.Scene) -> DemoFriendFinder.Scene {
        #if DEBUG
        if scene == .downtown, UserDefaults.standard.string(forKey: "FFDemoScene") == "venue" { return .venue }
        #endif
        return scene
    }
}

import MapKit
import SwiftUI

var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAIL:", what) } else { print("ok:", what) } }

let c = CLLocationCoordinate2D(latitude: 44.4685, longitude: 26.1385)
let flat = MapCamera(centerCoordinate: c, distance: 640, heading: 0, pitch: 0)
let up = MapFlight.toggledTilt(of: flat)
check(up.distance == flat.distance, "3D keeps the distance")
check(up.centerCoordinate.latitude == c.latitude && up.centerCoordinate.longitude == c.longitude, "3D keeps the centre")
check(up.heading == 0 && up.pitch == MapFlight.tiltPitch, "3D: north up, pitch 60")
let down = MapFlight.toggledTilt(of: up)
check(down.distance == flat.distance && down.pitch == 0, "back to 2D keeps the distance, pitch 0")
let turned = MapCamera(centerCoordinate: c, distance: 300, heading: 123, pitch: 0)
check(MapFlight.toggledTilt(of: turned).heading == 123, "heading-up: heading kept")
check(MapFlight.isTilted(up) && !MapFlight.isTilted(flat), "isTilted")

let ratios = MapFlight.Ratios(width: 2.0, height: 1.0)
let me = MKMapPoint(c)
let near = MKMapPoint(CLLocationCoordinate2D(latitude: c.latitude + 0.001, longitude: c.longitude + 0.0005))
let far = MKMapPoint(CLLocationCoordinate2D(latitude: c.latitude + 0.05, longitude: c.longitude))
let r1 = MapFlight.rect(showing: near, with: me)
check(r1.contains(me) && r1.contains(near), "close friend: both in view")
let r2 = MapFlight.rect(showing: far, with: me)
check(!r2.contains(me) && r2.contains(far), "far friend: only the friend")
let perMeter = MKMapPointsPerMeterAtLatitude(c.latitude)
check(abs(r2.width / perMeter - MapFlight.aloneMeters) < 1, "far friend: sensible span")
let cam = MapFlight.camera(framing: r1, current: up, ratios: ratios)
check(cam.pitch == 60 && cam.heading == 0, "flight keeps pitch and heading")
check(cam.distance >= 90, "distance within range")
let flatCam = MapFlight.camera(framing: r1, current: flat, ratios: ratios)
check(cam.distance > flatCam.distance, "tilted camera sits farther back")
check(MapFlight.hasMoved(MapCamera(centerCoordinate: near.coordinate, distance: 640, heading: 0, pitch: 0), since: flat), "pan detected")
check(!MapFlight.hasMoved(up, since: flat), "tilt alone is not a pan")
print(failed == 0 ? "ALL PASS" : "\(failed) FAILED")
exit(failed == 0 ? 0 : 1)

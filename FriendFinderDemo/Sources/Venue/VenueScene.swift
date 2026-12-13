import FriendFinderKit
import SceneKit
import UIKit

/// Somebody to stand in the 3D scene: me or a friend, already in metres around the venue's centre.
struct VenuePin: Equatable {
    let id: String
    /// The name under the head.
    let name: String
    /// What is written in the head: "A", "AM".
    let initials: String
    let color: UIColor
    /// Metres east and north of the venue's centre.
    let east: Double
    let north: Double
}

/// A SceneKit scene built in code from a venue plan: no downloaded asset. The building is the plan's
/// outline extruded (a volume per hall under a tinted roof, a glazed facade), on a paved plinth, with
/// the roads and car parks of the venue file around it; light comes from a sky drawn in code, with
/// one soft-shadow sun. People are small pins, updated live. If the owner supplies a `.usdz`, it
/// replaces the procedural building (see `VenueSceneSpec.Model` for how it is placed).
///
/// Scene axes: x is east, y is up, z is south (so north is away from a camera that starts
/// south of the building).
@MainActor
final class VenueSceneController {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    /// The middle of what the camera orbits.
    let target: SCNVector3

    private let plan: VenuePlan
    private let projection: LocalProjection
    private let look = VenueSceneLook()
    private let pinsRoot = SCNNode()
    private let sun = SCNNode()
    private var pinNodes: [String: SCNNode] = [:]
    private var pinValues: [String: VenuePin] = [:]
    private var imageCache: [String: UIImage] = [:]
    /// The starting camera has been fitted to the people around the building.
    private var framed = false
    /// The person has touched the view: the camera is theirs from now on.
    private var touched = false
    private var home = VenueOrbit(yaw: 0, elevation: 0.62, distance: 300)
    private var appliedNight: Bool?
    /// The top of the roofs, in metres: pins inside the building stand on it.
    private let roofTop: Double

    /// The starting camera fits people within this far of the venue's centre, in metres.
    private static let maxFitMeters = 90.0
    private static let introSeconds = 4.5

    init(plan: VenuePlan) {
        self.plan = plan
        projection = plan.projection
        target = SCNVector3(0, Float(plan.heightMeters / 2), 0)
        roofTop = VenueSceneBuilder.slab + plan.heightMeters
        let spec = VenueSceneSpec.load(planID: plan.id)
        let builder = VenueSceneBuilder(plan: plan, projection: projection, spec: spec, look: look)
        scene.rootNode.addChildNode(builder.makeGround())
        scene.rootNode.addChildNode(buildReachRings())
        scene.rootNode.addChildNode(suppliedModel(spec) ?? builder.makeBuilding())
        buildZoneLabels()
        buildPoints()
        buildNorthArrow()
        buildLights()
        buildCamera()
        scene.rootNode.addChildNode(pinsRoot)
        apply(night: false)
    }

    // MARK: Day and night

    /// Day for the light appearance of the app, night for the dark one: sky, light, lit windows.
    func apply(night: Bool) {
        guard appliedNight != night else { return }
        appliedNight = night
        let sky = look.sky(night: night)
        scene.background.contents = sky
        scene.lightingEnvironment.contents = sky
        scene.lightingEnvironment.intensity = night ? 1.0 : 1.2
        scene.fogColor = VenueSceneLook.horizonColor(night: night)
        look.glass.emission.intensity = night ? 1 : 0
        if let light = sun.light {
            light.color = night ? UIColor(red: 0.62, green: 0.72, blue: 1, alpha: 1) : UIColor(red: 1, green: 0.95, blue: 0.86, alpha: 1)
            light.intensity = night ? 650 : 1300
        }
        // The moon comes from the other side, so night shadows do not repeat the day's.
        sun.position = night ? SCNVector3(-120, 130, -80) : SCNVector3(130, 120, 90)
        sun.look(at: SCNVector3(0, 0, 0))
    }

    // MARK: Pins, updated live

    /// Puts the pins where `pins` say: new ones appear, moved ones glide, gone ones leave.
    func update(pins: [VenuePin]) {
        if !framed && !pins.isEmpty && !touched {
            frameCamera(including: pins)
            framed = true
        }
        let ids = Set(pins.map(\.id))
        for (id, node) in pinNodes where !ids.contains(id) {
            node.removeFromParentNode()
            pinNodes[id] = nil
            pinValues[id] = nil
        }
        for pin in pins {
            let position = SCNVector3(Float(pin.east), Float(standingHeight(of: pin)), Float(-pin.north))
            if let node = pinNodes[pin.id] {
                if pinValues[pin.id] != pin {
                    if pinValues[pin.id]?.color != pin.color || pinValues[pin.id]?.initials != pin.initials || pinValues[pin.id]?.name != pin.name {
                        node.removeFromParentNode()
                        let fresh = makePin(pin, at: position)
                        pinsRoot.addChildNode(fresh)
                        pinNodes[pin.id] = fresh
                    } else {
                        SCNTransaction.begin()
                        SCNTransaction.animationDuration = 0.6
                        node.position = position
                        SCNTransaction.commit()
                    }
                }
            } else {
                let node = makePin(pin, at: position)
                pinsRoot.addChildNode(node)
                pinNodes[pin.id] = node
            }
            pinValues[pin.id] = pin
        }
    }

    /// Where a pin's foot is: on the roof inside the outline (the screen claims no floor or hall, only where the pin stands), on the ground elsewhere.
    private func standingHeight(of pin: VenuePin) -> Double {
        let coordinate = projection.coordinate(east: pin.east, north: pin.north)
        return VenueGeometry.contains(plan.outlineCoordinates, coordinate) ? roofTop + 0.4 : 0.15
    }

    private func makePin(_ pin: VenuePin, at position: SCNVector3) -> SCNNode {
        let node = SCNNode()
        node.position = position
        // A pin is never a shadow, and is lit by nothing: it keeps its colour on a bright roof and in the dark.
        let stem = SCNNode(geometry: Self.cylinder(radius: 0.22, height: 6, segments: 8))
        stem.geometry?.firstMaterial = Self.flat(pin.color)
        stem.position = SCNVector3(0, 3, 0)
        node.addChildNode(stem)
        let halo = SCNNode(geometry: Self.cylinder(radius: 1.9, height: 0.08, segments: 24))
        halo.geometry?.firstMaterial = Self.flat(UIColor(white: 1, alpha: 0.9))
        halo.position = SCNVector3(0, 0.02, 0)
        node.addChildNode(halo)
        let foot = SCNNode(geometry: Self.cylinder(radius: 1.35, height: 0.1, segments: 24))
        foot.geometry?.firstMaterial = Self.flat(pin.color)
        foot.position = SCNVector3(0, 0.08, 0)
        node.addChildNode(foot)
        let head = billboard(image: avatar(initials: pin.initials, color: pin.color), height: 5.5)
        head.position = SCNVector3(0, 8.7, 0)
        node.addChildNode(head)
        let name = billboard(image: label(pin.name, size: 22, color: .white, background: UIColor(white: 0, alpha: 0.62)), height: 2.4)
        name.position = SCNVector3(0, 12.4, 0)
        node.addChildNode(name)
        node.enumerateHierarchy { child, _ in child.castsShadow = false }
        return node
    }

    // MARK: Around the building

    /// The model the owner supplied, placed on the plan, or `nil` for the procedural building.
    private func suppliedModel(_ spec: VenueSceneSpec) -> SCNNode? {
        guard let url = VenueSceneSpec.suppliedModelURL(), let loaded = try? SCNScene(url: url, options: nil) else { return nil }
        let node = SCNNode()
        node.name = "building"
        for child in loaded.rootNode.childNodes { node.addChildNode(child) }
        let placement = spec.model
        let scale = Float(placement?.scale ?? 1)
        node.scale = SCNVector3(scale, scale, scale)
        // Degrees clockwise seen from above, like a compass heading.
        node.eulerAngles.y = -Float((placement?.rotationDegrees ?? 0) * .pi / 180)
        node.position = SCNVector3(Float(placement?.eastMeters ?? 0), Float(placement?.upMeters ?? 0), -Float(placement?.northMeters ?? 0))
        node.enumerateHierarchy { child, _ in child.castsShadow = true }
        return node
    }

    /// Rings at 50, 100 and 150 m: the distance in which people are drawn, and a sense of scale.
    /// Flat strips, 96 segments each: a torus per ring would be thousands of triangles.
    private func buildReachRings() -> SCNNode {
        var mesh = VenueMesh()
        let segments = 96
        for meters in [50.0, 100.0, 150.0] {
            let outer = (0...segments).map { i -> GroundPoint in
                let angle = 2 * Double.pi * Double(i % segments) / Double(segments)
                return GroundPoint(cos(angle), sin(angle)) * (meters + 0.2)
            }
            let inner = (0...segments).map { i -> GroundPoint in
                let angle = 2 * Double.pi * Double(i % segments) / Double(segments)
                return GroundPoint(cos(angle), sin(angle)) * (meters - 0.2)
            }
            mesh.addFlatStrip(left: outer, right: inner, height: 0.12)
        }
        let geometry = mesh.geometry()
        geometry.firstMaterial = Self.flat(UIColor(white: 1, alpha: 0.22))
        let node = SCNNode(geometry: geometry)
        node.castsShadow = false
        return node
    }

    private func buildZoneLabels() {
        for (index, zone) in plan.zones.enumerated() {
            let color = VenueStyle.zoneUIColor(index: index)
            let text = billboard(image: label(zone.name, size: 26, color: .white, background: color.withAlphaComponent(0.85)), height: 3.2)
            let spot = projection.metres(zone.label.coordinate)
            text.position = SCNVector3(Float(spot.east), Float(VenueSceneBuilder.slab + zone.heightMeters + 11), Float(-spot.north))
            scene.rootNode.addChildNode(text)
        }
    }

    private func buildPoints() {
        for point in plan.points {
            let spot = projection.metres(point.coordinate.coordinate)
            let icon = billboard(image: symbol(point.kind.symbol), height: 5)
            icon.position = SCNVector3(Float(spot.east), 4, Float(-spot.north))
            scene.rootNode.addChildNode(icon)
            let name = billboard(image: label(point.name, size: 20, color: .white, background: UIColor(white: 0, alpha: 0.55)), height: 2)
            name.position = SCNVector3(Float(spot.east), 7.6, Float(-spot.north))
            scene.rootNode.addChildNode(name)
        }
    }

    private func buildNorthArrow() {
        let box = VenueGeometry.extent(of: plan.outlineCoordinates)
        let distance = Float(max(box.north, 60) / 2 + 28)
        let coneShape = SCNCone(topRadius: 0, bottomRadius: 2.2, height: 7)
        coneShape.radialSegmentCount = 16
        let cone = SCNNode(geometry: coneShape)
        cone.geometry?.firstMaterial = Self.flat(.systemRed)
        // A cone points up; lay it on the ground, tip to the north.
        cone.eulerAngles.x = -.pi / 2
        cone.position = SCNVector3(0, 1.5, -distance)
        cone.castsShadow = false
        scene.rootNode.addChildNode(cone)
        let north = billboard(image: label(Strings.venueNorth, size: 40, color: .systemRed, background: nil), height: 4)
        north.position = SCNVector3(0, 6.5, -distance - 2)
        scene.rootNode.addChildNode(north)
    }

    // MARK: Light and camera

    /// One sun with a soft shadow, and the sky as the rest of the light. `apply(night:)` sets colours.
    private func buildLights() {
        let light = SCNLight()
        light.type = .directional
        light.castsShadow = true
        light.shadowMode = .deferred
        light.shadowRadius = 6
        light.shadowSampleCount = 8
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.shadowColor = UIColor(white: 0, alpha: 0.5)
        // The shadow map covers the venue and its surroundings, not the whole view frustum.
        light.automaticallyAdjustsShadowProjection = false
        light.orthographicScale = 130
        light.zNear = 20
        light.zFar = 420
        sun.light = light
        scene.rootNode.addChildNode(sun)
        // Far ground fades into the sky instead of ending in an edge.
        scene.fogStartDistance = 500
        scene.fogEndDistance = 1300
        scene.fogDensityExponent = 1.4
    }

    private func buildCamera() {
        let camera = SCNCamera()
        camera.fieldOfView = 50
        camera.zNear = 1
        camera.zFar = 2500
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = 0
        camera.bloomIntensity = 0
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        frameCamera(including: [])
    }

    /// The starting view: from the south-west and above, far enough back that the building and the
    /// points and people within `maxFitMeters` of its centre fit a portrait screen. Farther ones
    /// are drawn but not fitted: the person zooms out for them. Then a slow move in from higher and
    /// wider, unless Reduce Motion is on or a finger lands on the view.
    private func frameCamera(including pins: [VenuePin]) {
        func distance(_ m: (east: Double, north: Double)) -> Double { hypot(m.east, m.north) }
        var radius = (plan.outlineCoordinates.map { distance(projection.metres($0)) }.max() ?? 45) + 4
        for point in plan.points {
            let d = distance(projection.metres(point.coordinate.coordinate)) + 8
            if d <= Self.maxFitMeters { radius = max(radius, d) }
        }
        for pin in pins {
            let d = hypot(pin.east, pin.north) + 8
            if d <= Self.maxFitMeters { radius = max(radius, d) }
        }
        // Measured on the simulator: a portrait screen shows about 0.9 of its half width at 3.9 x radius, and nearer things are wider, so 4.1 once the camera sits a little lower.
        home = VenueOrbit(yaw: -0.5, elevation: 0.62, distance: Float(radius * 4.1))
        var intro = true
        #if DEBUG
        if let angle = VenueSceneDebug.orbit() {
            home = VenueOrbit(yaw: angle.yaw, elevation: angle.elevation, distance: home.distance * angle.zoom)
            intro = false
        }
        #endif
        cameraNode.removeAction(forKey: "intro")
        home.place(cameraNode, target: target)
        if intro { startIntro() }
    }

    private func startIntro() {
        guard !UIAccessibility.isReduceMotionEnabled, !touched else { return }
        let from = VenueOrbit(yaw: home.yaw + 0.85, elevation: min(home.elevation + 0.32, 1.25), distance: home.distance * 1.4)
        let to = home
        let target = SIMD3<Float>(self.target.x, self.target.y, self.target.z)
        let duration = Self.introSeconds
        cameraNode.runAction(SCNAction.customAction(duration: duration) { node, elapsed in
            let t = Float(min(max(elapsed / duration, 0), 1))
            // Ease in and out, so it starts and ends at rest.
            let eased = t * t * (3 - 2 * t)
            VenueOrbit.between(from, to, eased).place(node, target: SCNVector3(target.x, target.y, target.z))
        }, forKey: "intro")
    }

    /// A finger is on the view: the intro stops where it is and the camera is the person's.
    func userTouched() {
        touched = true
        cameraNode.removeAction(forKey: "intro")
    }

    // MARK: Pieces

    /// A flat picture that always turns to face the camera, `height` metres tall.
    private func billboard(image: UIImage, height: CGFloat) -> SCNNode {
        let width = height * image.size.width / max(image.size.height, 1)
        let plane = SCNPlane(width: width, height: height)
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.lightingModel = .constant
        material.isDoubleSided = true
        material.readsFromDepthBuffer = false
        material.writesToDepthBuffer = false
        plane.firstMaterial = material
        let node = SCNNode(geometry: plane)
        let face = SCNBillboardConstraint()
        // Turn around the vertical only: names stay upright when the camera tilts.
        face.freeAxes = .Y
        node.constraints = [face]
        node.renderingOrder = 10
        node.castsShadow = false
        return node
    }

    /// The default cylinder has 48 sides: far more than a pin needs.
    private static func cylinder(radius: CGFloat, height: CGFloat, segments: Int) -> SCNCylinder {
        let cylinder = SCNCylinder(radius: radius, height: height)
        cylinder.radialSegmentCount = segments
        return cylinder
    }

    private static func flat(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.lightingModel = .constant
        material.isDoubleSided = true
        return material
    }

    // MARK: Pictures, drawn once

    private func label(_ text: String, size: CGFloat, color: UIColor, background: UIColor?) -> UIImage {
        cached("label|\(text)|\(size)|\(color.hash)|\(background?.hash ?? 0)") {
            let font = UIFont.systemFont(ofSize: size, weight: .semibold)
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            let textSize = (text as NSString).size(withAttributes: attributes)
            let padding = size * 0.45
            let imageSize = CGSize(width: ceil(textSize.width + padding * 2), height: ceil(textSize.height + padding * 0.8))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            return UIGraphicsImageRenderer(size: imageSize, format: format).image { _ in
                if let background {
                    background.setFill()
                    UIBezierPath(roundedRect: CGRect(origin: .zero, size: imageSize), cornerRadius: imageSize.height / 2).fill()
                }
                (text as NSString).draw(
                    at: CGPoint(x: padding, y: (imageSize.height - textSize.height) / 2), withAttributes: attributes
                )
            }
        }
    }

    private func avatar(initials: String, color: UIColor) -> UIImage {
        cached("avatar|\(initials)|\(color.hash)") {
            // No initials (me): a person glyph instead of a second name.
            let side: CGFloat = 64
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
                let rect = CGRect(x: 3, y: 3, width: side - 6, height: side - 6)
                color.setFill()
                UIBezierPath(ovalIn: rect).fill()
                UIColor.white.setStroke()
                let ring = UIBezierPath(ovalIn: rect)
                ring.lineWidth = 5
                ring.stroke()
                if initials.isEmpty {
                    let configuration = UIImage.SymbolConfiguration(pointSize: 30, weight: .bold)
                    if let glyph = UIImage(systemName: "person.fill", withConfiguration: configuration)?
                        .withTintColor(.white, renderingMode: .alwaysOriginal) {
                        glyph.draw(at: CGPoint(x: (side - glyph.size.width) / 2, y: (side - glyph.size.height) / 2))
                    }
                    return
                }
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: initials.count > 1 ? 22 : 28, weight: .bold), .foregroundColor: UIColor.white,
                ]
                let size = (initials as NSString).size(withAttributes: attributes)
                (initials as NSString).draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), withAttributes: attributes)
            }
        }
    }

    private func symbol(_ name: String) -> UIImage {
        cached("symbol|\(name)") {
            let side: CGFloat = 64
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
                UIColor(red: 0.30, green: 0.30, blue: 0.75, alpha: 1).setFill()
                UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: side - 4, height: side - 4)).fill()
                let configuration = UIImage.SymbolConfiguration(pointSize: 30, weight: .bold)
                if let image = UIImage(systemName: name, withConfiguration: configuration)?
                    .withTintColor(.white, renderingMode: .alwaysOriginal) {
                    image.draw(at: CGPoint(x: (side - image.size.width) / 2, y: (side - image.size.height) / 2))
                }
            }
        }
    }

    private func cached(_ key: String, _ make: () -> UIImage) -> UIImage {
        if let image = imageCache[key] { return image }
        let image = make()
        imageCache[key] = image
        return image
    }
}

/// Where the camera stands, as angles around the target: yaw 0 is due south of it, positive toward
/// the east; elevation is above the horizon, in radians.
struct VenueOrbit: Sendable {
    var yaw: Float
    var elevation: Float
    var distance: Float

    static func between(_ a: VenueOrbit, _ b: VenueOrbit, _ t: Float) -> VenueOrbit {
        VenueOrbit(
            yaw: a.yaw + (b.yaw - a.yaw) * t,
            elevation: a.elevation + (b.elevation - a.elevation) * t,
            distance: a.distance + (b.distance - a.distance) * t
        )
    }

    func place(_ node: SCNNode, target: SCNVector3) {
        let horizontal = distance * cos(elevation)
        node.position = SCNVector3(
            target.x + horizontal * sin(yaw),
            target.y + distance * sin(elevation),
            target.z + horizontal * cos(yaw)
        )
        node.look(at: target)
    }
}

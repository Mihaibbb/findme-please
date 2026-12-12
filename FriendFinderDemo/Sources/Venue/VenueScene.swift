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

/// A SceneKit scene built in code from a venue plan: no assets. Each hall is a translucent prism
/// at its real height with its name above it, the outline is a slab, and people are small pins.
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
    private let pinsRoot = SCNNode()
    private var pinNodes: [String: SCNNode] = [:]
    private var pinValues: [String: VenuePin] = [:]
    private var imageCache: [String: UIImage] = [:]
    /// The starting camera has been fitted to the people around the building.
    private var framed = false

    /// The slab under the halls is this thick, in metres; halls stand on it.
    private static let slab = 0.6
    /// The starting camera fits people within this far of the venue's centre, in metres.
    private static let maxFitMeters = 90.0

    init(plan: VenuePlan) {
        self.plan = plan
        projection = plan.projection
        target = SCNVector3(0, Float(plan.heightMeters / 2), 0)
        let background = UIColor(red: 0.04, green: 0.05, blue: 0.09, alpha: 1)
        scene.background.contents = background
        buildGround()
        buildSlab()
        buildZones()
        buildPoints()
        buildNorthArrow()
        buildLights()
        buildCamera()
        scene.rootNode.addChildNode(pinsRoot)
    }

    // MARK: Pins, updated live

    /// Puts the pins where `pins` say: new ones appear, moved ones glide, gone ones leave.
    func update(pins: [VenuePin]) {
        if !framed && !pins.isEmpty {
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
            let position = SCNVector3(Float(pin.east), 0, Float(-pin.north))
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

    private func makePin(_ pin: VenuePin, at position: SCNVector3) -> SCNNode {
        let node = SCNNode()
        node.position = position
        let stem = SCNNode(geometry: SCNCylinder(radius: 0.18, height: 6))
        stem.geometry?.firstMaterial = Self.flat(UIColor(white: 1, alpha: 0.85))
        stem.position = SCNVector3(0, 3, 0)
        node.addChildNode(stem)
        let foot = SCNNode(geometry: SCNCylinder(radius: 1.0, height: 0.1))
        foot.geometry?.firstMaterial = Self.flat(pin.color.withAlphaComponent(0.6))
        foot.position = SCNVector3(0, 0.7, 0)
        node.addChildNode(foot)
        let head = billboard(image: avatar(initials: pin.initials, color: pin.color), height: 5.5)
        head.position = SCNVector3(0, 8.7, 0)
        node.addChildNode(head)
        let name = billboard(image: label(pin.name, size: 22, color: .white, background: UIColor(white: 0, alpha: 0.55)), height: 2.4)
        name.position = SCNVector3(0, 12.4, 0)
        node.addChildNode(name)
        return node
    }

    // MARK: Building

    private func buildGround() {
        let ground = SCNNode(geometry: SCNPlane(width: 700, height: 700))
        ground.geometry?.firstMaterial = Self.flat(UIColor(red: 0.07, green: 0.08, blue: 0.13, alpha: 1))
        ground.eulerAngles.x = -.pi / 2
        ground.position.y = -0.05
        scene.rootNode.addChildNode(ground)
        // Rings at 50, 100 and 150 m: the distance in which people are drawn, and a sense of scale.
        for meters in [50.0, 100.0, 150.0] {
            let ring = SCNNode(geometry: SCNTorus(ringRadius: meters, pipeRadius: 0.12))
            ring.geometry?.firstMaterial = Self.flat(UIColor(white: 1, alpha: 0.12))
            ring.position.y = 0.02
            scene.rootNode.addChildNode(ring)
        }
    }

    private func buildSlab() {
        let shape = extruded(plan.outlineCoordinates, from: 0, height: Self.slab)
        shape.geometry?.firstMaterial = Self.flat(UIColor(red: 0.16, green: 0.17, blue: 0.32, alpha: 1))
        scene.rootNode.addChildNode(shape)
    }

    private func buildZones() {
        for (index, zone) in plan.zones.enumerated() {
            let color = VenueStyle.zoneUIColor(index: index)
            let prism = extruded(zone.polygon.map(\.coordinate), from: Self.slab + 0.03, height: zone.heightMeters - 0.03)
            // 3 cm above the slab so the two do not flicker where they would share a face.
            // Front and back faces are the floor and the roof of the prism, then the walls.
            let roof = Self.glass(color.withAlphaComponent(0.38))
            let walls = Self.glass(color.withAlphaComponent(0.24))
            prism.geometry?.materials = [roof, roof, walls]
            prism.renderingOrder = 2
            scene.rootNode.addChildNode(prism)
            // A bright rim along the roof so the halls read as solids.
            let rim = extruded(zone.polygon.map(\.coordinate), from: Self.slab + zone.heightMeters, height: 0.12)
            rim.geometry?.firstMaterial = Self.flat(color.withAlphaComponent(0.9))
            rim.opacity = 0.55
            scene.rootNode.addChildNode(rim)

            let text = billboard(image: label(zone.name, size: 26, color: .white, background: color.withAlphaComponent(0.8)), height: 3.2)
            let spot = projection.metres(zone.label.coordinate)
            text.position = SCNVector3(Float(spot.east), Float(Self.slab + zone.heightMeters + 11), Float(-spot.north))
            scene.rootNode.addChildNode(text)
        }
    }

    private func buildPoints() {
        for point in plan.points {
            let spot = projection.metres(point.coordinate.coordinate)
            let icon = billboard(image: symbol(point.kind.symbol), height: 5)
            icon.position = SCNVector3(Float(spot.east), 4, Float(-spot.north))
            scene.rootNode.addChildNode(icon)
            let name = billboard(image: label(point.name, size: 20, color: .white, background: UIColor(white: 0, alpha: 0.5)), height: 2)
            name.position = SCNVector3(Float(spot.east), 7.6, Float(-spot.north))
            scene.rootNode.addChildNode(name)
        }
    }

    private func buildNorthArrow() {
        let box = VenueGeometry.extent(of: plan.outlineCoordinates)
        let distance = Float(max(box.north, 60) / 2 + 28)
        let cone = SCNNode(geometry: SCNCone(topRadius: 0, bottomRadius: 2.2, height: 7))
        cone.geometry?.firstMaterial = Self.flat(.systemRed)
        // A cone points up; lay it on the ground, tip to the north.
        cone.eulerAngles.x = -.pi / 2
        cone.position = SCNVector3(0, 1.5, -distance)
        scene.rootNode.addChildNode(cone)
        let north = billboard(image: label(Strings.venueNorth, size: 40, color: .systemRed, background: nil), height: 4)
        north.position = SCNVector3(0, 6.5, -distance - 2)
        scene.rootNode.addChildNode(north)
    }

    // MARK: Light and camera

    private func buildLights() {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 750
        ambient.light?.color = UIColor(white: 1, alpha: 1)
        scene.rootNode.addChildNode(ambient)
        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 450
        sun.eulerAngles = SCNVector3(-0.9, 0.6, 0)
        scene.rootNode.addChildNode(sun)
    }

    private func buildCamera() {
        let camera = SCNCamera()
        camera.fieldOfView = 50
        camera.zNear = 1
        camera.zFar = 2500
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        frameCamera(including: [])
    }

    /// The starting view: from the south and above, far enough back that the building and the
    /// points and people within `maxFitMeters` of its centre fit a portrait screen. Farther ones
    /// are drawn but not fitted: the person zooms out for them.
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
        // Measured on the simulator: a portrait screen shows about 0.9 of its half width at 3.9 x radius, and nearer things are wider, so 4.6.
        let back = Float(radius * 4.6)
        let elevation: Float = 0.68
        cameraNode.position = SCNVector3(0, back * sin(elevation) + target.y, back * cos(elevation))
        cameraNode.look(at: target)
    }

    // MARK: Pieces

    /// A prism over `polygon` that spans y = `base` to `base + height`.
    private func extruded(_ polygon: [Coordinate], from base: Double, height: Double) -> SCNNode {
        let path = UIBezierPath()
        for (index, coordinate) in polygon.enumerated() {
            let m = projection.metres(coordinate)
            let point = CGPoint(x: m.east, y: m.north)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.close()
        // A shape lies in x/y and is extruded along z; turned onto its back, y is north and z is up.
        path.flatness = 0.05
        let shape = SCNShape(path: path, extrusionDepth: height)
        let node = SCNNode(geometry: shape)
        node.eulerAngles.x = -.pi / 2
        // SceneKit extrudes both ways from the shape's plane, so after the turn the prism is
        // centred on y = 0: lift it by half its height to stand it on `base`.
        node.position.y = Float(base + height / 2)
        return node
    }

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
        return node
    }

    private static func flat(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.lightingModel = .lambert
        material.isDoubleSided = true
        return material
    }

    private static func glass(_ color: UIColor) -> SCNMaterial {
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.lightingModel = .lambert
        material.isDoubleSided = true
        material.writesToDepthBuffer = false
        material.blendMode = .alpha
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

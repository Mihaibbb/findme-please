import SceneKit
import UIKit

/// The materials and the pictures of the 3D venue, all made in code: physically based materials, a
/// sky drawn as an equirectangular image (it is both the background and the light that glass and
/// metal reflect), and a few tiled textures. No asset is downloaded or bundled.
///
/// Day follows the light appearance of the app, night the dark one.
@MainActor
final class VenueSceneLook {
    /// How many panes one glass texture holds across; the wall's texture coordinate counts panes / this.
    static let panesPerTexture = 8.0
    /// One pane of curtain wall is this wide, in metres.
    static let paneMeters = 3.0

    let cladding = VenueSceneLook.pbr(UIColor(white: 0.84, alpha: 1), roughness: 0.55, metalness: 0.1)
    let darkWall = VenueSceneLook.pbr(UIColor(red: 0.20, green: 0.21, blue: 0.26, alpha: 1), roughness: 0.8, metalness: 0.05)
    let apron = VenueSceneLook.pbr(UIColor(white: 0.74, alpha: 1), roughness: 0.92, metalness: 0)
    let plaza = VenueSceneLook.pbr(UIColor(red: 0.70, green: 0.69, blue: 0.67, alpha: 1), roughness: 0.9, metalness: 0)
    let asphalt = VenueSceneLook.pbr(UIColor(red: 0.20, green: 0.21, blue: 0.23, alpha: 1), roughness: 0.88, metalness: 0)
    let paint = VenueSceneLook.pbr(UIColor(white: 0.92, alpha: 1), roughness: 0.7, metalness: 0)
    let equipment = VenueSceneLook.pbr(UIColor(white: 0.62, alpha: 1), roughness: 0.45, metalness: 0.7)
    let lantern = VenueSceneLook.pbr(UIColor(red: 0.74, green: 0.78, blue: 0.84, alpha: 1), roughness: 0.3, metalness: 0.85)
    let foliage = VenueSceneLook.pbr(UIColor(red: 0.20, green: 0.42, blue: 0.20, alpha: 1), roughness: 0.95, metalness: 0)
    let trunk = VenueSceneLook.pbr(UIColor(red: 0.30, green: 0.22, blue: 0.15, alpha: 1), roughness: 0.95, metalness: 0)
    let grass: SCNMaterial
    /// Curtain wall: dark mirror-like panes in light frames; the lit windows at night are its emission.
    let glass: SCNMaterial

    private var skyCache: [Bool: UIImage] = [:]

    init() {
        grass = Self.pbr(UIColor.white, roughness: 0.96, metalness: 0)
        grass.diffuse.contents = Self.grassTexture()
        grass.diffuse.wrapS = .repeat
        grass.diffuse.wrapT = .repeat
        grass.diffuse.mipFilter = .linear

        glass = Self.pbr(UIColor.white, roughness: 0.1, metalness: 0.5)
        glass.diffuse.contents = Self.glassImage(.diffuse)
        glass.roughness.contents = Self.glassImage(.roughness)
        glass.metalness.contents = Self.glassImage(.metalness)
        glass.emission.contents = Self.glassImage(.windows)
        glass.emission.intensity = 0
        for property in [glass.diffuse, glass.roughness, glass.metalness, glass.emission] {
            property.wrapS = .repeat
            property.wrapT = .clamp
            property.mipFilter = .linear
        }
    }

    // MARK: Materials

    static func pbr(_ color: UIColor, roughness: CGFloat, metalness: CGFloat) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.diffuse.contents = color
        material.roughness.contents = roughness
        material.metalness.contents = metalness
        material.isDoubleSided = false
        return material
    }

    /// A roof in the family of its hall's colour on the 2D map, so the hall reads the same everywhere.
    func roof(hue: CGFloat) -> SCNMaterial {
        let color = UIColor(hue: hue, saturation: 0.22, brightness: 0.86, alpha: 1)
        return Self.pbr(color, roughness: 0.5, metalness: 0.35)
    }

    func carPaint(_ color: UIColor) -> SCNMaterial {
        Self.pbr(color, roughness: 0.28, metalness: 0.65)
    }

    // MARK: Sky

    /// The sky as a 2:1 picture: gradient from the zenith to the horizon (the middle row), a soft
    /// sun or moon, some cloud by day and stars by night, a dim ground below.
    func sky(night: Bool) -> UIImage {
        if let image = skyCache[night] { return image }
        let image = Self.drawSky(night: night)
        skyCache[night] = image
        return image
    }

    /// The colour the ground fades into in the distance.
    static func horizonColor(night: Bool) -> UIColor {
        night ? UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1) : UIColor(red: 0.80, green: 0.88, blue: 0.95, alpha: 1)
    }

    private static func drawSky(night: Bool) -> UIImage {
        let size = CGSize(width: 1024, height: 512)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let space = CGColorSpaceCreateDeviceRGB()
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let zenith = night ? UIColor(red: 0.01, green: 0.01, blue: 0.015, alpha: 1) : UIColor(red: 0.16, green: 0.38, blue: 0.80, alpha: 1)
            let horizon = horizonColor(night: night)
            let below = night ? UIColor(red: 0.03, green: 0.03, blue: 0.035, alpha: 1) : UIColor(red: 0.42, green: 0.46, blue: 0.42, alpha: 1)
            let colors = [zenith.cgColor, horizon.cgColor, horizon.cgColor, below.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.47, 0.5, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            var generator = SeededGenerator(seed: night ? 7 : 3)
            // Sun or moon, low enough to light the south-west faces.
            let glowCenter = CGPoint(x: size.width * 0.62, y: size.height * 0.22)
            let glowColors = (night
                ? [UIColor(white: 0.95, alpha: 0.95), UIColor(red: 0.85, green: 0.85, blue: 0.90, alpha: 0.30), UIColor(white: 1, alpha: 0)]
                : [UIColor(white: 1, alpha: 1), UIColor(red: 1, green: 0.93, blue: 0.75, alpha: 0.55), UIColor(white: 1, alpha: 0)]
            ).map(\.cgColor) as CFArray
            if let glow = CGGradient(colorsSpace: space, colors: glowColors, locations: [0, 0.12, 1]) {
                cg.drawRadialGradient(glow, startCenter: glowCenter, startRadius: 0, endCenter: glowCenter, endRadius: night ? 70 : 150, options: [])
            }
            if night {
                UIColor.white.setFill()
                for _ in 0..<260 {
                    let x = CGFloat.random(in: 0..<size.width, using: &generator)
                    let y = CGFloat.random(in: 0..<(size.height * 0.46), using: &generator)
                    let s = CGFloat.random(in: 0.6..<1.7, using: &generator)
                    cg.setAlpha(CGFloat.random(in: 0.3..<0.95, using: &generator))
                    cg.fillEllipse(in: CGRect(x: x, y: y, width: s, height: s))
                }
                cg.setAlpha(1)
            } else {
                for _ in 0..<26 {
                    let x = CGFloat.random(in: 0..<size.width, using: &generator)
                    let y = CGFloat.random(in: (size.height * 0.10)..<(size.height * 0.42), using: &generator)
                    let w = CGFloat.random(in: 70..<190, using: &generator)
                    let h = w * CGFloat.random(in: 0.12..<0.22, using: &generator)
                    let cloud = [UIColor(white: 1, alpha: 0.55), UIColor(white: 1, alpha: 0)].map(\.cgColor) as CFArray
                    guard let gradient = CGGradient(colorsSpace: space, colors: cloud, locations: [0, 1]) else { continue }
                    cg.saveGState()
                    cg.translateBy(x: x, y: y)
                    cg.scaleBy(x: 1, y: h / w)
                    cg.drawRadialGradient(gradient, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: w / 2, options: [])
                    cg.restoreGState()
                }
            }
        }
    }

    // MARK: Textures

    /// Grass for a large plane, 24 m to a tile: mottled green, quiet at a distance.
    private static func grassTexture() -> UIImage {
        let side: CGFloat = 512
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var generator = SeededGenerator(seed: 11)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            UIColor(red: 0.34, green: 0.48, blue: 0.26, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            for _ in 0..<420 {
                let r = CGFloat.random(in: 10..<46, using: &generator)
                let x = CGFloat.random(in: -r..<(side + r), using: &generator)
                let y = CGFloat.random(in: -r..<(side + r), using: &generator)
                let light = CGFloat.random(in: -0.05..<0.05, using: &generator)
                UIColor(red: 0.34 + light, green: 0.48 + light * 1.2, blue: 0.26 + light * 0.6, alpha: 0.35).setFill()
                // Drawn again shifted by a whole tile where it crosses an edge, so the tile has no seam.
                for dx in [-side, 0, side] {
                    for dy in [-side, 0, side] {
                        let rect = CGRect(x: x - r + dx, y: y - r + dy, width: r * 2, height: r * 2)
                        if rect.intersects(CGRect(x: 0, y: 0, width: side, height: side)) {
                            context.cgContext.fillEllipse(in: rect)
                        }
                    }
                }
            }
        }
    }

    private enum GlassLayer { case diffuse, roughness, metalness, windows }

    /// Eight panes side by side. Frames: light aluminium, rough and metallic. Glass: dark blue,
    /// smooth. Windows: a warm colour on some panes, black elsewhere, shown only at night.
    private static func glassImage(_ layer: GlassLayer) -> UIImage {
        let pane: CGFloat = 128
        let size = CGSize(width: pane * CGFloat(panesPerTexture), height: pane)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        var generator = SeededGenerator(seed: 5)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let frame: CGFloat = 5
            // Frame layer, then the glass in each pane.
            let (frameColor, glassTop, glassBottom): (UIColor, UIColor, UIColor)
            switch layer {
            case .diffuse:
                (frameColor, glassTop, glassBottom) = (UIColor(white: 0.78, alpha: 1), UIColor(red: 0.20, green: 0.34, blue: 0.48, alpha: 1), UIColor(red: 0.08, green: 0.14, blue: 0.22, alpha: 1))
            case .roughness:
                (frameColor, glassTop, glassBottom) = (UIColor(white: 0.45, alpha: 1), UIColor(white: 0.07, alpha: 1), UIColor(white: 0.07, alpha: 1))
            case .metalness:
                (frameColor, glassTop, glassBottom) = (UIColor(white: 0.9, alpha: 1), UIColor(white: 0.55, alpha: 1), UIColor(white: 0.55, alpha: 1))
            case .windows:
                (frameColor, glassTop, glassBottom) = (.black, .black, .black)
            }
            frameColor.setFill()
            cg.fill(CGRect(origin: .zero, size: size))
            for index in 0..<Int(panesPerTexture) {
                // v = 0 is the bottom of the wall, but images are drawn from the top: flip the panes.
                let rect = CGRect(x: CGFloat(index) * pane + frame / 2, y: frame, width: pane - frame, height: pane - frame * 2)
                // A transom a third of the way up the pane.
                let transom = rect.minY + rect.height * 0.3
                let upper = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: transom - rect.minY - 2)
                let lower = CGRect(x: rect.minX, y: transom + 2, width: rect.width, height: rect.maxY - transom - 2)
                for part in [upper, lower] {
                    if layer == .windows {
                        let lit = Bool.random(using: &generator) ? CGFloat.random(in: 0.55..<1, using: &generator) : 0
                        UIColor(red: lit, green: lit * 0.82, blue: lit * 0.5, alpha: 1).setFill()
                        cg.fill(part)
                        continue
                    }
                    cg.saveGState()
                    cg.clip(to: part)
                    let colors = [glassTop.cgColor, glassBottom.cgColor] as CFArray
                    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                        cg.drawLinearGradient(gradient, start: CGPoint(x: 0, y: part.minY), end: CGPoint(x: 0, y: part.maxY), options: [])
                    }
                    cg.restoreGState()
                }
            }
        }
    }
}

/// A small, repeatable random source so the pictures and the car park look the same every launch.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
    }

    mutating func next() -> UInt64 {
        // SplitMix64.
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

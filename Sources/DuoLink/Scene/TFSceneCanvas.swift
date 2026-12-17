import SwiftUI

struct TFSceneCanvas {
    let context: GraphicsContext
    let size: CGSize
    let blend: TFSceneBlend
    let time: Double
    let glow: Double
    let still: Bool

    var w: CGFloat { size.width }
    var h: CGFloat { size.height }
    var accent: Color { Color(blend.colors.accent) }

    static func draw(_ context: GraphicsContext, size: CGSize, display: TFSceneDisplay,
                     progress: Double, time: Double, glow: Double, still: Bool) {
        guard size.width > 0, size.height > 0 else { return }
        let frame = Self(context: context, size: size,
                         blend: TFSceneBlend(from: display.previous, to: display.current, progress: progress),
                         time: time, glow: glow, still: still)
        frame.sky()
        if display.previous == display.current || frame.blend.fraction >= 1 {
            frame.setting(display.current, opacity: 1)
        } else {
            let t = frame.blend.fraction
            let difference = still ? 0 : frame.horizon(of: display.current) - frame.horizon(of: display.previous)
            frame.setting(display.previous, opacity: 1 - t, terrainLift: difference * t)
            frame.setting(display.current, opacity: t, terrainLift: difference * (t - 1))
        }
        frame.vignette()
    }

    private func sky() {
        let top = Color(blend.colors.skyTop)
        let horizon = Color(blend.colors.skyHorizon)
        let sky = Path(CGRect(origin: .zero, size: size))
        context.fill(sky, with: .linearGradient(
            Gradient(stops: [.init(color: top, location: 0), .init(color: Color(blend.colors.skyTop.blended(to: blend.colors.skyHorizon, fraction: 0.47)), location: 0.42),
                             .init(color: horizon, location: 0.67), .init(color: Color(rgb: 0x101425), location: 1)]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
        context.fill(sky, with: .radialGradient(
            Gradient(colors: [accent.opacity(0.28 + glow * 0.12), accent.opacity(0.09), .clear]),
            center: CGPoint(x: w * 0.66, y: h * 0.47), startRadius: 0, endRadius: max(w, h) * 0.57))
    }

    private func horizon(of spec: TFSceneSpec) -> Double {
        switch spec.environment {
        case .snowPeak: return 0.42
        case .cosmos, .meadow: return 0.60
        case .cityNight, .forest: return 0.50
        default: return 0.55
        }
    }

    private func setting(_ spec: TFSceneSpec, opacity: Double, terrainLift: Double = 0) {
        guard opacity > 0 else { return }
        if opacity >= 1 {
            drawSetting(spec, in: context, terrainLift: terrainLift)
        } else {
            var compositing = context
            compositing.opacity = opacity
            compositing.drawLayer { drawSetting(spec, in: $0, terrainLift: terrainLift) }
        }
    }

    private func drawSetting(_ spec: TFSceneSpec, in world: GraphicsContext, terrainLift: Double) {
        if spec.timeOfDay == .night || spec.environment == .cosmos || spec.timeOfDay == .dusk {
            stars(world, faint: spec.timeOfDay != .night && spec.environment != .cosmos)
        }
        if spec.weather == .aurora { aurora(world) }
        if spec.weather == .clear && spec.timeOfDay != .night { clouds(world) }
        celestial(world, spec: spec)
        var land = world
        land.translateBy(x: 0, y: h * terrainLift)
        terrain(land, environment: spec.environment)
        if let focal = spec.focalElement, focal != .moon { drawFocal(focal, in: land) }
        weather(world, type: spec.weather)
    }

    private func celestial(_ layer: GraphicsContext, spec: TFSceneSpec) {
        let moon = spec.timeOfDay == .night || spec.focalElement == .moon
        let center = CGPoint(x: w * 0.69, y: h * (moon ? 0.25 : spec.timeOfDay == .day ? 0.24 : 0.40))
        let radius = min(w, h) * (moon ? 0.048 : 0.075)
        let tint: Color = moon ? Color(rgb: 0xDDEAFF) : accent
        let halo = Path(ellipseIn: rect(around: center, radius: radius * 4.6))
        layer.fill(halo, with: .radialGradient(
            Gradient(colors: [tint.opacity(0.52 + glow * 0.16), tint.opacity(0.11), .clear]),
            center: center, startRadius: radius * 0.38, endRadius: radius * 4.6))
        let disk = rect(around: center, radius: radius)
        let orb = Path(ellipseIn: disk)
        layer.fill(orb, with: .linearGradient(Gradient(colors: [.white.opacity(0.95), tint]),
                                              startPoint: disk.origin, endPoint: CGPoint(x: disk.maxX, y: disk.maxY)))
        if moon {
            var craters = Path()
            craters.addEllipse(in: rect(around: CGPoint(x: center.x - radius * 0.26, y: center.y - radius * 0.21),
                                        radius: radius * 0.26))
            craters.addEllipse(in: rect(around: CGPoint(x: center.x + radius * 0.35, y: center.y + radius * 0.21),
                                        radius: radius * 0.16))
            layer.fill(craters, with: .color(Color(rgb: 0x536997).opacity(0.28)))
        }
    }

    private func vignette() {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
            Gradient(stops: [.init(color: .clear, location: 0.38), .init(color: .black.opacity(0.26), location: 1)]),
            center: CGPoint(x: w * 0.52, y: h * 0.38), startRadius: 0, endRadius: max(w, h) * 0.77))
    }

    func rect(around point: CGPoint, radius: CGFloat) -> CGRect {
        CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
    }

    func wrap(_ value: Double) -> Double { value - floor(value) }
}

extension Color {
    init(_ rgb: TFSceneSpec.RGB) {
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    init(rgb: UInt32) { self.init(TFSceneSpec.RGB(rgb)) }


}

struct TFSceneSeed: Sendable {
    let x: Double
    let y: Double
    let size: Double
    let phase: Double

    static let bank: [Self] = {
        var state: UInt32 = 0x52CE3A91
        func next() -> Double {
            state = state &* 1_664_525 &+ 1_013_904_223
            return Double(state >> 8) / 16_777_216
        }
        return (0..<112).map { _ in Self(x: next(), y: next(), size: next(), phase: next()) }
    }()
}

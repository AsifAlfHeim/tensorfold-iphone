import SwiftUI

private struct TFSceneTerrain {
    struct Band {
        let shape: Path
        var highlights = Path()
    }

    var bands: [Band]
    var structure = Path()
    var lights = Path()

    static let atlas = Dictionary(uniqueKeysWithValues: TFSceneSpec.Environment.allCases.map { ($0, make($0)) })

    private static func make(_ environment: TFSceneSpec.Environment) -> Self {
        switch environment {
        case .forest:
            return Self(bands: [
                ridge([(0, 0.55), (0.18, 0.47), (0.42, 0.62), (0.73, 0.52), (1, 0.61)], smooth: true),
                pines(ground: 0.69, height: 0.15, interval: 0.045, seedOffset: 0),
                pines(ground: 0.86, height: 0.33, interval: 0.081, seedOffset: 24)
            ])
        case .ocean:
            return Self(bands: [
                ridge([(0, 0.54), (1, 0.54)], smooth: false),
                water(ground: 0.69, height: 0.038),
                water(ground: 0.84, height: 0.071)
            ])
        case .cityNight:
            return Self(bands: [
                skyline(ground: 0.66, height: 0.18, width: 0.043, seedOffset: 0),
                skyline(ground: 0.75, height: 0.25, width: 0.065, seedOffset: 24),
                skyline(ground: 0.94, height: 0.26, width: 0.105, seedOffset: 45)
            ])
        case .cosmos:
            return Self(bands: [
                ridge([(0, 0.79), (0.14, 0.62), (0.38, 0.56), (0.64, 0.60), (1, 0.88)], smooth: true),
                ridge([(0, 0.82), (0.22, 0.74), (0.49, 0.8), (0.81, 0.68), (1, 0.71)], smooth: true),
                ridge([(0, 0.88), (0.27, 0.9), (0.46, 0.84), (0.66, 0.9), (1, 0.8)], smooth: false)
            ])
        case .snowPeak:
            return Self(bands: [
                peaks([(0, 0.67), (0.16, 0.45), (0.25, 0.53), (0.39, 0.29), (0.68, 0.68), (0.83, 0.42), (1, 0.63)]),
                peaks([(0, 0.6), (0.14, 0.51), (0.38, 0.78), (0.63, 0.60), (0.83, 0.76), (1, 0.63)]),
                pines(ground: 0.92, height: 0.18, interval: 0.083, seedOffset: 7)
            ])
        case .desert:
            return Self(bands: [
                ridge([(0, 0.57), (0.24, 0.61), (0.73, 0.52), (1, 0.65)], smooth: true),
                ridge([(0, 0.61), (0.31, 0.69), (0.6, 0.83), (1, 0.65)], smooth: true),
                ridge([(0, 0.88), (0.37, 0.78), (0.65, 0.79), (1, 0.92)], smooth: true)
            ])
        case .hearth:
            return building(bands: [
                ridge([(0, 0.57), (0.19, 0.51), (0.4, 0.58), (0.7, 0.53), (1, 0.64)], smooth: true),
                pines(ground: 0.72, height: 0.13, interval: 0.061, seedOffset: 10),
                ridge([(0, 0.79), (0.52, 0.76), (1, 0.86)], smooth: true)
            ], environment: environment)
        case .workshop:
            return building(bands: [
                skyline(ground: 0.67, height: 0.13, width: 0.11, seedOffset: 4),
                ridge([(0, 0.69), (0.44, 0.73), (1, 0.66)], smooth: true),
                ridge([(0, 0.89), (0.42, 0.79), (1, 0.85)], smooth: true)
            ], environment: environment)
        case .sanctuary:
            return building(bands: [
                ridge([(0, 0.54), (0.22, 0.57), (0.56, 0.49), (1, 0.61)], smooth: true),
                pines(ground: 0.74, height: 0.11, interval: 0.07, seedOffset: 25),
                ridge([(0, 0.87), (0.52, 0.8), (1, 0.85)], smooth: true)
            ], environment: environment)
        case .meadow:
            return Self(bands: [
                ridge([(0, 0.58), (0.18, 0.54), (0.56, 0.61), (0.82, 0.55), (1, 0.57)], smooth: true),
                ridge([(0, 0.74), (0.36, 0.64), (0.62, 0.68), (1, 0.74)], smooth: true),
                flowers()
            ])
        case .neutral:
            return Self(bands: [
                ridge([(0, 0.58), (0.28, 0.54), (0.62, 0.65), (1, 0.55)], smooth: true),
                ridge([(0, 0.72), (0.21, 0.68), (0.56, 0.72), (0.83, 0.64), (1, 0.69)], smooth: true),
                ridge([(0, 0.86), (0.22, 0.78), (0.68, 0.89), (1, 0.77)], smooth: true)
            ])
        }
    }

    private static func ridge(_ points: [(Double, Double)], smooth: Bool) -> Band {
        var outline = Path()
        var extended = points
        if let first = points.first, let last = points.last {
            extended.insert((-0.12, first.1), at: 0)
            extended.append((1.12, last.1))
        }
        guard let first = extended.first else { return Band(shape: outline) }
        outline.move(to: CGPoint(x: first.0, y: first.1))
        var previous = first
        for next in extended.dropFirst() {
            let end = CGPoint(x: next.0, y: next.1)
            let middle = (next.0 + previous.0) / 2
            if smooth {
                outline.addCurve(to: end, control1: CGPoint(x: middle, y: previous.1),
                                 control2: CGPoint(x: middle, y: next.1))
            } else {
                outline.addLine(to: end)
            }
            previous = next
        }
        outline.addLine(to: CGPoint(x: 1.12, y: 1.08))
        outline.addLine(to: CGPoint(x: -0.12, y: 1.08))
        outline.closeSubpath()
        return Band(shape: outline)
    }

    private static func pines(ground: Double, height: Double, interval: Double, seedOffset: Int) -> Band {
        var shape = ridge([(0, ground), (0.36, ground + 0.026), (0.65, ground - 0.039), (1, ground)], smooth: true).shape
        for index in 0...Int(1.2 / interval) {
            let seed = TFSceneSeed.bank[index + seedOffset]
            let x = Double(index) * interval - 0.10 + seed.x * interval * 0.51
            let y = ground + 0.055 + sin(x * 12) * 0.037
            let treeHeight = height * (0.47 + seed.size * 0.58)
            let base = interval * (0.28 + seed.y * 0.29)
            shape.addRect(CGRect(x: x - base * 0.14, y: y - treeHeight * 0.8, width: base * 0.28,
                                 height: treeHeight * 0.92))
            for branch in 0..<4 {
                let tier = Double(branch)
                shape.polygon([(x, y - treeHeight * (1 - tier * 0.195)),
                               (x + base * (0.52 + tier * 0.17), y - treeHeight * (0.63 - tier * 0.175)),
                               (x, y - treeHeight * (0.69 - tier * 0.175)),
                               (x - base * (0.52 + tier * 0.17), y - treeHeight * (0.63 - tier * 0.175))])
            }
        }
        return Band(shape: shape)
    }

    private static func water(ground: Double, height: Double) -> Band {
        var points: [(Double, Double)] = []
        for index in 0...9 {
            let x = Double(index) / 9
            points.append((x, ground + sin(x * 19) * height))
        }
        var highlights = Path()
        for seed in TFSceneSeed.bank.prefix(39) {
            let x = seed.x * 1.2 - 0.1
            let y = ground + height + seed.y * 0.13
            let length = 0.007 + seed.size * 0.12
            highlights.polygon([(x, y), (x + length * 0.68, y - 0.004), (x + length, y),
                                (x + length * 0.22, y + 0.003)])
        }
        return Band(shape: ridge(points, smooth: true).shape, highlights: highlights)
    }

    private static func skyline(ground: Double, height: Double, width: Double, seedOffset: Int) -> Band {
        var shape = Path(CGRect(x: -0.12, y: ground - 0.02, width: 1.24, height: 1.08 - ground))
        var lights = Path()
        for index in 0...Int(1.2 / width) {
            let seed = TFSceneSeed.bank[index + seedOffset]
            let x = Double(index) * width - 0.11
            let buildingWidth = width * (0.65 + seed.x * 0.25)
            let top = ground - height * (0.25 + seed.size * 0.75)
            shape.addRect(CGRect(x: x, y: top, width: buildingWidth, height: ground - top))
            if seed.phase > 0.74 {
                shape.addRect(CGRect(x: x + buildingWidth * 0.47, y: top - 0.037, width: 0.002, height: 0.037))
            }
            for row in 0..<Int((ground - top) / 0.021) {
                for column in 0..<3 where (row + column + index) % 5 != 2 {
                    lights.addRoundedRect(in: CGRect(x: x + buildingWidth * (0.18 + Double(column) * 0.23),
                                                     y: top + 0.012 + Double(row) * 0.021,
                                                     width: buildingWidth * 0.12, height: 0.006),
                                          cornerSize: CGSize(width: 0.001, height: 0.001))
                }
            }
        }
        return Band(shape: shape, highlights: lights)
    }

    private static func peaks(_ points: [(Double, Double)]) -> Band {
        var band = ridge(points, smooth: false)
        for index in 1..<(points.count - 1) {
            let (x, y) = points[index]
            guard y < points[index - 1].1, y < points[index + 1].1 else { continue }
            let left = points[index - 1]
            let right = points[index + 1]
            band.highlights.polygon([(x, y), (x + (right.0 - x) * 0.39, y + (right.1 - y) * 0.39),
                                     (x + 0.013, y + 0.062), (x - 0.008, y + 0.091),
                                     (x + (left.0 - x) * 0.46, y + (left.1 - y) * 0.46)])
        }
        return band
    }

    private static func building(bands: [Band], environment: TFSceneSpec.Environment) -> Self {
        var structure = Path()
        var lights = Path()
        switch environment {
        case .sanctuary:
            structure.polygon([(0.18, 0.73), (0.18, 0.57), (0.28, 0.53), (0.36, 0.43), (0.45, 0.55),
                               (0.58, 0.57), (0.58, 0.73)])
            for x in [0.235, 0.30, 0.37, 0.44, 0.505] {
                lights.addRoundedRect(in: CGRect(x: x, y: 0.597, width: 0.024, height: 0.084),
                                      cornerSize: CGSize(width: 0.012, height: 0.024))
            }
        case .workshop:
            structure.polygon([(0.18, 0.76), (0.18, 0.56), (0.32, 0.47), (0.33, 0.55), (0.46, 0.47),
                               (0.47, 0.55), (0.61, 0.47), (0.62, 0.76)])
            structure.addRect(CGRect(x: 0.52, y: 0.40, width: 0.032, height: 0.21))
            for x in [0.224, 0.35, 0.47] {
                lights.addRect(CGRect(x: x, y: 0.605, width: 0.075, height: 0.045))
            }
        default:
            structure.polygon([(0.20, 0.77), (0.20, 0.61), (0.16, 0.61), (0.33, 0.45), (0.54, 0.60),
                               (0.50, 0.60), (0.50, 0.77)])
            structure.addRect(CGRect(x: 0.42, y: 0.45, width: 0.032, height: 0.15))
            for x in [0.25, 0.29, 0.41, 0.45] {
                lights.addRect(CGRect(x: x, y: 0.63, width: 0.024, height: 0.042))
            }
        }
        return Self(bands: bands, structure: structure, lights: lights)
    }

    private static func flowers() -> Band {
        var band = ridge([(0, 0.82), (0.4, 0.77), (0.64, 0.84), (1, 0.86)], smooth: true)
        for seed in TFSceneSeed.bank.prefix(51) {
            let y = 0.84 + seed.y * 0.14
            let size = 0.002 + seed.size * 0.004
            band.highlights.addEllipse(in: CGRect(x: seed.x, y: y, width: size, height: size))
        }
        return band
    }
}

extension TFSceneCanvas {
    func terrain(_ layer: GraphicsContext, environment: TFSceneSpec.Environment) {
        guard let landscape = TFSceneTerrain.atlas[environment] else { return }
        for (index, band) in landscape.bands.enumerated() {
            var world = layer
            let depth = Double(index + 1) / Double(landscape.bands.count)
            let drift = still ? 0 : sin(time * 0.25 + depth) * blend.cameraDrift * depth * 0.027
            world.translateBy(x: w * drift, y: 0)
            world.scaleBy(x: w, y: h)
            let top = Color(blend.colors.skyHorizon.blended(to: TFSceneSpec.RGB(0x0E152B), fraction: 0.25 + depth * 0.68))
            let bottom = Color(blend.colors.skyTop.blended(to: TFSceneSpec.RGB(0x070E1C), fraction: 0.56 + depth * 0.36))
            world.fill(band.shape, with: .linearGradient(Gradient(colors: [top, bottom]),
                                                        startPoint: CGPoint(x: 0, y: 0.46), endPoint: CGPoint(x: 0, y: 1)))
            let detail: Color = environment == .cityNight ? Color(rgb: 0xFFD28C) : accent
            let highlight = environment == .snowPeak ? 0.73 : environment == .cityNight ? 0.43 : 0.23
            world.fill(band.highlights, with: .color(detail.opacity(highlight + glow * 0.07)))
        }
        if !landscape.structure.isEmpty {
            var world = layer
            world.scaleBy(x: w, y: h)
            world.fill(landscape.structure, with: .color(Color(rgb: 0x141326)))
            world.fill(landscape.lights, with: .color(Color(rgb: 0xFFD48E).opacity(0.83 + glow * 0.12)))
        }
        if environment == .ocean { reflections(layer) }
    }

    private func reflections(_ layer: GraphicsContext) {
        var flecks = Path()
        for seed in TFSceneSeed.bank.prefix(22) {
            let y = h * (0.55 + seed.y * 0.38)
            let spread = (y - h * 0.54) * 0.8
            let x = w * 0.69 + (seed.x - 0.5) * spread + sin(time * 0.79 + seed.phase * 12) * 3
            flecks.addEllipse(in: CGRect(x: x, y: y, width: 3 + seed.size * spread * 0.29, height: 1 + seed.y))
        }
        layer.fill(flecks, with: .color(accent.opacity(0.39 + glow * 0.12)))
    }

    func drawFocal(_ focal: TFSceneSpec.FocalElement, in layer: GraphicsContext) {
        var world = layer
        let unit = min(w, h)
        world.translateBy(x: w * (focal == .lighthouse ? 0.29 : 0.38), y: h * 0.70)
        world.scaleBy(x: unit, y: unit)
        var silhouette = Path()
        var light = CGPoint(x: 0, y: 0)
        let tint = Color(rgb: 0xFFE5AB)
        switch focal {
        case .lighthouse:
            light = CGPoint(x: 0, y: -0.226)
            var beam = Path()
            let sway = sin(time * 0.65) * 0.065
            beam.polygon([(0, -0.235), (0.83, -0.25 + sway), (0.83, -0.11 + sway), (0, -0.219)])
            world.fill(beam, with: .linearGradient(Gradient(colors: [tint.opacity(0.35), .clear]),
                                                   startPoint: light, endPoint: CGPoint(x: 0.8, y: -0.22)))
            silhouette.polygon([(-0.038, 0), (-0.023, -0.21), (0.023, -0.21), (0.038, 0)])
            silhouette.polygon([(-0.033, -0.239), (0, -0.27), (0.033, -0.239)])
            silhouette.addRect(CGRect(x: -0.031, y: -0.222, width: 0.062, height: 0.009))
            let stripe = Path(CGRect(x: -0.025, y: -0.147, width: 0.05, height: 0.023))
            world.fill(silhouette, with: .color(Color(rgb: 0x0C172B)))
            world.fill(stripe, with: .color(accent.opacity(0.35)))
        case .ship:
            silhouette.polygon([(-0.098, -0.017), (0.095, -0.017), (0.068, 0.018), (-0.06, 0.018)])
            silhouette.polygon([(0.005, -0.177), (0.073, -0.028), (0.005, -0.028)])
            silhouette.polygon([(-0.006, -0.139), (-0.006, -0.028), (-0.068, -0.028)])
            world.fill(silhouette, with: .color(Color(rgb: 0x101A32)))
            return
        case .campfire:
            light = CGPoint(x: 0, y: -0.025)
            silhouette.move(to: CGPoint(x: -0.027, y: 0))
            silhouette.addQuadCurve(to: CGPoint(x: 0.006 + sin(time * 3) * 0.009, y: -0.105),
                                    control: CGPoint(x: -0.045, y: -0.027))
            silhouette.addQuadCurve(to: CGPoint(x: 0.027, y: 0), control: CGPoint(x: 0.04, y: -0.026))
            silhouette.closeSubpath()
            world.fill(silhouette, with: .color(Color(rgb: 0xFF985F)))
        case .lantern:
            light = CGPoint(x: 0, y: -0.049)
            silhouette.polygon([(-0.026, -0.014), (-0.032, -0.07), (0, -0.094), (0.032, -0.07), (0.026, -0.014)])
            world.fill(silhouette, with: .color(Color(rgb: 0x161328)))
        case .moon: return
        }
        let radius = 0.065 + glow * 0.018
        world.fill(Path(ellipseIn: rect(around: light, radius: radius)), with: .radialGradient(
            Gradient(colors: [tint, tint.opacity(0.33), .clear]), center: light, startRadius: 0, endRadius: radius))
    }
}

private extension Path {
    mutating func polygon(_ points: [(Double, Double)]) {
        guard let first = points.first else { return }
        move(to: CGPoint(x: first.0, y: first.1))
        for (x, y) in points.dropFirst() { addLine(to: CGPoint(x: x, y: y)) }
        closeSubpath()
    }
}

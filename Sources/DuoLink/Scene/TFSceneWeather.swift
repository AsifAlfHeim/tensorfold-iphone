import SwiftUI

extension TFSceneCanvas {
    func clouds(_ layer: GraphicsContext) {
        for index in 0..<3 {
            let offset = sin(time * 0.09 + Double(index) * 2) * (still ? 0 : w * 0.035)
            let x = w * (0.18 + Double(index) * 0.36) + offset
            let y = h * (0.21 + Double(index % 2) * 0.08)
            let cloud = CGRect(x: x - w * 0.24, y: y, width: w * 0.48, height: h * 0.08)
            layer.fill(Path(ellipseIn: cloud), with: .radialGradient(
                Gradient(colors: [accent.opacity(0.18), .clear]),
                center: CGPoint(x: x, y: cloud.midY), startRadius: 0, endRadius: h * 0.14))
        }
    }

    func stars(_ layer: GraphicsContext, faint: Bool) {
        var small = Path()
        var bright = Path()
        for seed in TFSceneSeed.bank {
            let x = w * seed.x
            let y = h * 0.58 * seed.y
            let twinkle = still ? 0.6 : 0.62 + 0.38 * sin(time * (1.6 + seed.size * 2) + seed.phase * 19)
            let radius = (0.5 + seed.size * 1.27) * (0.64 + 0.36 * twinkle)
            let dot = rect(around: CGPoint(x: x, y: y), radius: radius)
            if seed.size > 0.82 {
                bright.addEllipse(in: dot)
            } else { small.addEllipse(in: dot) }
        }
        layer.fill(small, with: .color(.white.opacity(faint ? 0.34 : 0.57)))
        layer.fill(bright, with: .color(accent.opacity(faint ? 0.66 : 0.94)))
    }

    func aurora(_ layer: GraphicsContext) {
        for band in 0..<3 {
            let phase = Double(band) * 0.9 + time * 0.19
            var ribbon = Path()
            let y = h * (0.25 + Double(band) * 0.052)
            ribbon.move(to: CGPoint(x: -w * 0.08, y: y * 1.12))
            ribbon.addCurve(to: CGPoint(x: w * 1.06, y: y * 0.76),
                            control1: CGPoint(x: w * 0.38, y: y - h * (0.24 + sin(phase) * 0.07)),
                            control2: CGPoint(x: w * 0.63, y: y + h * (0.26 + cos(phase) * 0.08)))
            let tint = band.isMultiple(of: 2) ? Color(rgb: 0x76F4C3) : Color(rgb: 0xB98AFD)
            layer.stroke(ribbon, with: .linearGradient(Gradient(colors: [.clear, tint.opacity(0.21), .clear]),
                                                       startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: w, y: y)),
                         style: StrokeStyle(lineWidth: h * 0.067, lineCap: .round))
            layer.stroke(ribbon, with: .linearGradient(Gradient(colors: [.clear, tint.opacity(0.54), .clear]),
                                                       startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: w, y: y)),
                         lineWidth: 1.4)
        }
    }

    func weather(_ layer: GraphicsContext, type: TFSceneSpec.Weather) {
        switch type {
        case .clear, .aurora: return
        case .fog:
            for band in 0..<4 {
                let travel = still ? 0 : sin(time * 0.14 + Double(band)) * w * 0.18
                let y = h * (0.46 + Double(band) * 0.11)
                var mist = layer
                mist.translateBy(x: w * (band.isMultiple(of: 2) ? 0.23 : 0.72) + travel, y: y)
                mist.scaleBy(x: w * 0.68, y: h * 0.13)
                let fog = Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2))
                mist.fill(fog, with: .radialGradient(
                    Gradient(colors: [.white.opacity(0.15), accent.opacity(0.07), .clear]),
                    center: .zero, startRadius: 0, endRadius: 1))
            }
        case .rain:
            rain(layer)
        case .snow, .embers, .petals:
            flakes(layer, type: type)
        }
    }

    private func rain(_ layer: GraphicsContext) {
        var near = Path()
        var far = Path()
        for seed in TFSceneSeed.bank.prefix(60 + Int(blend.energy * 52)) {
            let speed = 0.58 + seed.size * (0.76 + blend.energy * 0.3)
            let y = wrap(seed.y + time * speed) * (h + 24) - 12
            let x = wrap(seed.x + time * speed * 0.065) * (w + 20) - 10
            let length = 7 + seed.size * 19
            let start = CGPoint(x: x, y: y)
            let end = CGPoint(x: x + length * 0.23, y: y + length)
            if seed.size > 0.65 {
                near.move(to: start)
                near.addLine(to: end)
            } else {
                far.move(to: start)
                far.addLine(to: end)
            }
        }
        layer.stroke(far, with: .color(accent.opacity(0.24)), lineWidth: 0.7)
        layer.stroke(near, with: .color(Color(rgb: 0xCDE8FF).opacity(0.51)), lineWidth: 1.15)
    }

    private func flakes(_ layer: GraphicsContext, type: TFSceneSpec.Weather) {
        let rising = type == .embers
        let petals = type == .petals
        let count = rising ? 46 : petals ? 38 : 76
        var light = Path()
        var dim = Path()
        var halos = Path()
        for seed in TFSceneSeed.bank.prefix(count) {
            let speed = (0.042 + seed.size * 0.11) * (0.75 + blend.energy)
            let cycle = wrap(seed.y + time * speed)
            let y = rising ? h * (0.94 - cycle * 0.67) : cycle * (h + 16) - 8
            let drift = sin(seed.phase * 13 + time * 0.9) * (8 + seed.size * 16)
            let x = rising ? w * (0.14 + seed.x * 0.71) + drift : seed.x * w + drift
            let radius = 0.75 + seed.size * (petals ? 4.1 : rising ? 1.7 : 2.5)
            let point = CGPoint(x: x, y: y)
            let dot = petals ? CGRect(x: x - radius, y: y - radius * 0.45, width: radius * 2, height: radius * 0.9)
                : rect(around: point, radius: radius)
            if seed.size > 0.55 {
                light.addEllipse(in: dot)
                if rising { halos.addEllipse(in: rect(around: point, radius: radius * 2.8)) }
            } else { dim.addEllipse(in: dot) }
        }
        let tint: Color = rising ? Color(rgb: 0xFFC57A) : petals ? Color(rgb: 0xFFC1D5) : Color(rgb: 0xEEFBFF)
        layer.fill(halos, with: .color(tint.opacity(0.13)))
        layer.fill(dim, with: .color(tint.opacity(rising ? 0.43 : 0.53)))
        layer.fill(light, with: .color(tint.opacity(0.86)))
    }
}

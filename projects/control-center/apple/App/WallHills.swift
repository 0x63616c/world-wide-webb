import SwiftUI

/// A monochrome view across Griffith Park. Keep the terrain static while the
/// sky follows the panel clock or a locally scrubbed time.
struct WallHills: View {
    let date: Date
    let weather: WeatherState
    let expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce

    static func daylight(_ date: Date, weather: WeatherState) -> Double {
        let minute = Double(WallClock.minute(date))
        let rise = weather.sunrise.map { Double(WallClock.minute($0)) } ?? 420
        let set = weather.sunset.map { Double(WallClock.minute($0)) } ?? 1080
        return min(1, max(0, min(minute - rise + 35, set - minute + 35) / 70))
    }
    var body: some View {
        let day = Self.daylight(date, weather: weather)
        let hour = Double(WallClock.minute(date)) / 60
        ZStack {
            LinearGradient(
                colors: [
                    Color(white: 0.04 + day * 0.08), Color(white: 0.15 + day * 0.23), Color(white: 0.40 + day * 0.39),
                    .black,
                ], startPoint: .top, endPoint: .bottom)
            Canvas { ctx, size in
                let width = size.width
                let height = size.height
                ctx.scaleBy(x: width / 600, y: height / 460)
                var seed = Seed()
                for _ in 0..<125 {
                    let star = CGRect(x: seed.next() * 600, y: seed.next() * 249, width: 1.6, height: 1.6)
                    ctx.fill(Path(ellipseIn: star), with: .color(.white.opacity((1 - day) * seed.next())))
                }
                let rise = weather.sunrise.map { Double(WallClock.minute($0)) / 60 } ?? 7
                let set = weather.sunset.map { Double(WallClock.minute($0)) / 60 } ?? 18
                let phase =
                    day > 0.5
                    ? (hour - rise) / max(1, set - rise)
                    : ((hour - set + 24).truncatingRemainder(dividingBy: 24)) / max(1, 24 - set + rise)
                let x = expanded ? 59 + phase * 475 : 269 + phase * 126
                let y = expanded ? 253 - 11 * sin(phase * .pi) : 125 - 36 * sin(phase * .pi)
                ctx.translateBy(x: x, y: y)
                ctx.scaleBy(x: 1, y: width * 460 / (height * 600))
                let r: CGFloat = expanded ? 15 : 30
                let halo = Path(ellipseIn: CGRect(x: -r * 4, y: -r * 4, width: r * 8, height: r * 8))
                ctx.fill(
                    halo,
                    with: .radialGradient(
                        Gradient(colors: [.white.opacity(0.55), .clear]), center: .zero, startRadius: 0,
                        endRadius: r * 4))
                if day < 0.5 {
                    ctx.clip(
                        to: Path(ellipseIn: CGRect(x: -r * 0.5, y: -r * 1.2, width: r * 1.8, height: r * 1.8)),
                        options: .inverse)
                }
                ctx.fill(Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)), with: .color(.white))
            }
            Canvas { ctx, size in
                ctx.scaleBy(x: size.width / 600, y: size.height / 460)
                if expanded {
                    ctx.translateBy(x: 0, y: 151)
                    ctx.scaleBy(x: 1, y: 0.68)
                }
                Self.terrain(&ctx)
            }.opacity(0.82 + 0.18 * day)
            TimelineView(.animation(minimumInterval: 1 / 8, paused: reduce)) { timeline in
                Canvas { ctx, size in
                    let t = reduce ? 0 : timeline.date.timeIntervalSinceReferenceDate
                    ctx.scaleBy(x: size.width / 600, y: size.height / 460)
                    let progress = t.truncatingRemainder(dividingBy: 55) / 55
                    let x = progress * 710 - 40
                    let y = 111 - progress * 37
                    ctx.fill(
                        Path(CGRect(x: x - 90, y: y, width: 91, height: 0.9)),
                        with: .linearGradient(
                            Gradient(colors: [.clear, .white.opacity(0.5)]), startPoint: .init(x: x - 90, y: y),
                            endPoint: .init(x: x, y: y)))
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y - 1, width: 3, height: 3)), with: .color(.white))
                    if expanded {
                        ctx.translateBy(x: 0, y: 151)
                        ctx.scaleBy(x: 1, y: 0.68)
                    }
                    var seed = Seed()
                    for i in 0..<85 {
                        let x = seed.next() * 600
                        let alpha = (0.6 + 0.3 * sin(Double(i) + t)) * (1 - day * 0.65)
                        ctx.fill(
                            Path(
                                CGRect(
                                    x: x, y: 302 + 29 * seed.next() - x * 0.064, width: 1 + 3 * seed.next(), height: 1.6
                                )), with: .color(.white.opacity(alpha)))
                    }
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: 117, y: 124, width: 4, height: 4)),
                        with: .color(.white.opacity(max(0.15, sin(t * 2.6)))))
                }
            }
        }.clipped().allowsHitTesting(false).accessibilityHidden(true)
    }
    private struct Seed {
        var value = 275
        mutating func next() -> CGFloat {
            value = value * 16807 % 2_147_483_647
            return CGFloat(value) / 2_147_483_647
        }
    }
    private static func terrain(_ ctx: inout GraphicsContext) {
        var seed = Seed()
        func ridge(_ points: [CGFloat]) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: 0, y: 470))
            for x in 0...600 {
                let u = CGFloat(x) / 600 * CGFloat(points.count - 1)
                let i = min(points.count - 2, Int(u))
                let y = points[i] + (points[i + 1] - points[i]) * (u - CGFloat(i))
                let noise = sin(CGFloat(x) * 0.086) * 1.7 + (seed.next() - 0.5) * 5
                path.addLine(to: CGPoint(x: CGFloat(x), y: y + noise))
            }
            path.addLine(to: CGPoint(x: 600, y: 470))
            path.closeSubpath()
            return path
        }
        func layer(_ points: [CGFloat], _ white: Double, in c: inout GraphicsContext) {
            c.fill(ridge(points), with: .color(Color(white: white)))
        }
        layer([211, 189, 216, 197, 233, 185, 166, 192, 181, 174, 195, 191, 210], 0.59, in: &ctx)
        layer([226, 239, 216, 241, 222, 227, 193, 215, 194, 231, 203, 203, 186], 0.46, in: &ctx)
        layer([194, 175, 168, 181, 198, 201, 220, 239, 255, 242, 271, 256, 245], 0.26, in: &ctx)
        ctx.stroke(
            Path("119 168 m 119 126 l 115 168 l 124 168 l 119 126 l 129 168 m 129 142 l 105 168 m 105 144 l")!,
            with: .color(.black.opacity(0.65)), lineWidth: 1.8)
        let xs: [CGFloat] = [29, 54, 77, 99, 121, 149, 180, 205, 230]
        let ys: [CGFloat] = [212, 208, 205, 203, 204, 208, 211, 215, 220]
        for (i, letter) in "HOLLYWOOD".enumerated() {
            var sign = ctx
            sign.translateBy(x: xs[i], y: ys[i])
            sign.rotate(by: .degrees([-4, -4, -2, 1, 3, 5, 3, 2, 6][i]))
            sign.draw(Text(String(letter)).font(.system(size: 31, weight: .heavy)).foregroundColor(.white), at: .zero)
        }
        layer([236, 231, 229, 232, 245, 257, 269, 249, 246, 268, 278, 258, 245], 0.16, in: &ctx)
        layer([302, 281, 271, 291, 305, 286, 265, 253, 226, 225, 223, 235, 214], 0.33, in: &ctx)
        for x: CGFloat in [391, 462, 533] {
            let center = x == 462
            let r: CGFloat = center ? 34 : 18
            let y: CGFloat = center ? 195 : 212
            ctx.fill(
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                with: .color(Color(white: 0.09)))
            var glint = Path()
            glint.move(to: CGPoint(x: x - r * 0.69, y: y))
            glint.addQuadCurve(to: CGPoint(x: x, y: y - r * 0.94), control: CGPoint(x: x - r * 0.55, y: y - r * 0.88))
            glint.addQuadCurve(to: CGPoint(x: x - r * 0.37, y: y), control: CGPoint(x: x - r * 0.34, y: y - r * 0.64))
            ctx.fill(glint, with: .color(Color(white: 0.4)))
            let w = r + 4
            ctx.fill(Path(CGRect(x: x - w, y: y, width: 2 * w, height: 250 - y)), with: .color(.white.opacity(0.84)))
            ctx.fill(Path(CGRect(x: x - w - 2, y: y, width: 2 * w + 4, height: 5)), with: .color(Color(white: 0.12)))
            for col in -2...2 {
                ctx.fill(
                    Path(CGRect(x: x + CGFloat(col) * r * 0.41 - 2, y: 229, width: 5, height: 17)),
                    with: .color(Color(white: 0.15)))
            }
        }
        ctx.fill(Path(CGRect(x: 375, y: 222, width: 174, height: 5)), with: .color(.black))
        layer([348, 335, 323, 301, 300, 288, 283, 258, 246, 250, 245, 250, 239], 0.10, in: &ctx)
        layer([291, 307, 341, 337, 336, 349, 324, 314, 306, 291, 297, 313, 282], 0.036, in: &ctx)
        for (x, y, z) in [(21.0, 266.0, 0.69), (66, 290, 0.45), (568, 280, 0.63), (598, 244, 0.85)] {
            var palm = ctx
            palm.translateBy(x: x, y: y)
            palm.scaleBy(x: z, y: z)
            palm.fill(Path("-4 131 m 4 90 -1 0 q 2 0 l 7 73 4 131 q h")!, with: .color(.black))
            let leaf = Path(
                "0 0 m 1 -33 30 -43 q 27 -40 l 38 -42 l 35 -40 l 47 -38 l 27 -37 22 -28 q 22 -33 l 16 -25 l 15 -29 l 12 -19 l 10 -23 l 8 -15 l 7 -18 l h"
            )!
            palm.rotate(by: .degrees(-114))
            for _ in 0..<13 {
                var frond = palm
                let scale = 0.7 + seed.next() * 0.44
                frond.scaleBy(x: scale, y: scale)
                frond.fill(leaf, with: .color(.black))
                palm.rotate(by: .degrees(19))
            }
        }
    }
}

import SwiftUI

struct WallGlance: View {
    let store: any HomeDataSource
    @Binding var light: Bool
    let openApps: () -> Void
    let openClock: () -> Void
    @AppStorage("wall.twelveHour") private var twelve = false
    @State private var clockOptions = false
    private var paper: Color { Color(uiColor: .systemBackground) }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            VStack(spacing: 14) {
                TimelineView(.everyMinute) { _ in
                    let date = store.now
                    VStack(spacing: 14) {
                        dates(date).padding(7).wallTile(h * 0.152)
                        Button {
                            clockOptions = true
                        } label: {
                            StackTime(date: date, twelve: twelve)
                                .foregroundStyle(paper)
                                .background(Color.primary, in: .rect(cornerRadius: 32))
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 25).onEnded { drag in
                                if drag.translation.height < -60 { openApps() }
                            }
                        )
                        .confirmationDialog("Stack", isPresented: $clockOptions) {
                            Button(twelve ? "Use 24-hour time" : "Use 12-hour time") { twelve.toggle() }
                            Button("Full-screen clocks", action: openClock)
                            Button("Open apps", action: openApps)
                        }
                        .frame(height: min(304, h * 0.47))
                    }
                }
                weather.wallTile()
            }
        }
    }

    private func dates(_ date: Date) -> some View {
        HStack(spacing: 4) {
            VStack(spacing: 5) {
                Button(action: openApps) {
                    Text(date, format: .dateTime.month(.abbreviated)).font(.system(size: 24, weight: .semibold))
                        .frame(maxHeight: .infinity)
                }.accessibilityLabel("Open apps").accessibilityIdentifier("launcher-clock")
                Button {
                    withAnimation(.smooth(duration: 0.3)) { light.toggle() }
                } label: {
                    Image(systemName: light ? "moon" : "sun.max").contentTransition(.symbolEffect(.replace))
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(
                            .primary.opacity(0.14), in: Capsule())
                }.accessibilityLabel(light ? "Dark mode" : "Light mode")
            }.frame(width: 51)
            Divider().padding(.horizontal, 3)
            ForEach(0..<4, id: \.self) { index in
                let day = PanelTimeZone.calendar.date(byAdding: .day, value: index, to: date) ?? date
                VStack(spacing: 4) {
                    Text(day, format: .dateTime.weekday(.abbreviated)).textCase(.uppercase).font(
                        .system(size: 14, weight: .semibold))
                    Text(day, format: .dateTime.day(.twoDigits)).font(.system(size: 28))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundStyle(index == 0 ? paper : Color.primary)
                    .background(index == 0 ? Color.primary : .clear, in: Capsule())
            }
        }
    }
    @ViewBuilder private var weather: some View {
        if store.status(for: .weather) == .live {
            let w = store.weather
            VStack(spacing: 2) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(w.condition)
                        Text("\(w.temperature)°").font(.system(size: 70)).tracking(-4)
                    }
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text("H \(w.high)°")
                        Text("L \(w.low)°")
                    }.foregroundStyle(.secondary)
                }.padding(.horizontal, 5)
                trend(w.hours.map(\.temperature))
                HStack(spacing: 8) {
                    solar(w.sunrise, "sunrise")
                    Divider().frame(height: 23)
                    solar(w.sunset, "sunset")
                }.font(.system(size: 18)).frame(maxWidth: .infinity, minHeight: 40).background(
                    .primary.opacity(0.13), in: .rect(cornerRadius: 15))
            }.padding(9)
        } else {
            Text("Weather unavailable")
        }
    }
    private func solar(_ date: Date?, _ image: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: image)
            if let date { Text(date, style: .time) } else { Text("—") }
        }.frame(maxWidth: .infinity)
    }
    private func trend(_ values: [Int]) -> some View {
        Canvas { context, size in
            guard values.count > 1, let low = values.min(), let high = values.max() else { return }
            let step = size.width / CGFloat(values.count - 1)
            var path = Path()
            var last = CGPoint.zero
            for (i, value) in values.enumerated() {
                let point = CGPoint(
                    x: CGFloat(i) * step,
                    y: high == low
                        ? size.height / 2 : 2 + max(0, size.height - 8) * CGFloat(high - value) / CGFloat(high - low))
                if i == 0 {
                    path.move(to: point)
                } else {
                    path.addCurve(
                        to: point, control1: CGPoint(x: last.x + step / 2, y: last.y),
                        control2: CGPoint(x: point.x - step / 2, y: point.y))
                }
                last = point
            }
            context.stroke(path, with: .foreground, lineWidth: 2)
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.addLine(to: CGPoint(x: 0, y: size.height))
            context.fill(
                path,
                with: .linearGradient(
                    Gradient(colors: [.primary.opacity(0.35), .clear]), startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)))
        }
    }
}

struct StackTime: View {
    let date: Date
    var twelve = false
    static func digits(_ date: Date, twelve: Bool = false) -> [Int] {
        let calendar = PanelTimeZone.calendar
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let h = twelve ? (hour + 11) % 12 + 1 : hour
        return [h / 10, h % 10, minute / 10, minute % 10]
    }
    var body: some View {
        let digits = Self.digits(date, twelve: twelve)
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let scale = min(size.width, size.height) / 490
            context.scaleBy(x: scale, y: scale)
            for row in [0, 2] {
                let a = digits[row]
                let b = digits[row + 1]
                let w: CGFloat = a == 1 ? 79 : 105
                let span: CGFloat = (a == 1 || b == 1 ? 293 : 337) * 0.93
                var pair = context
                pair.translateBy(x: -span / 2 - 6, y: row == 0 ? -181 : 14)
                pair.scaleBy(x: span / (w + 33 + (b == 1 ? 79 : 105)), y: 1.02)
                for d in [a, b] {
                    pair.stroke(
                        Self.paths[d], with: .foreground,
                        style: StrokeStyle(lineWidth: 36, lineCap: .round, lineJoin: .round))
                    pair.translateBy(x: w + 33, y: 0)
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if twelve {
                Text(PanelTimeZone.calendar.component(.hour, from: date) < 12 ? "AM" : "PM").font(.caption.bold())
                    .padding(12)
            }
        }
        .accessibilityLabel(Text(date, style: .time))
    }
    // Rounded centerlines of the Stack numerals in the 490-unit clock artwork.
    private static let paths: [Path] = [
        Path("10 51 m 10 9 51 9 q 92 9 92 51 q 92 113 l 92 155 51 155 q 10 155 10 113 q h")!,
        Path("18 38 m 56 10 l 56 155 l")!,
        Path("10 46 m 14 9 52 9 q 92 9 92 45 q 92 67 72 86 q 11 148 l 11 154 l 94 154 l")!,
        Path("12 40 m 18 1 90 -5 90 45 c 90 80 48 80 q 111 73 110 155 51 155 c 15 155 9 122 q")!,
        Path("76 155 m 76 10 l 69 10 l 7 106 l 7 112 l 97 112 l")!,
        Path("89 10 m 22 10 l 16 77 l 33 64 54 64 q 94 64 94 108 q 94 155 51 155 q 16 155 9 125 q")!,
        Path("88 37 m 80 9 52 9 q 9 9 9 82 q 9 111 l 9 155 51 155 q 93 155 93 110 q 93 68 53 68 q 9 68 9 110 q")!,
        Path("8 10 m 95 10 l 95 14 l 32 155 l")!,
        Path("51 79 m -2 79 2 9 51 9 c 100 9 104 79 51 79 c 109 79 109 155 51 155 c -7 155 -7 79 51 79 c")!,
        Path("13 128 m 21 155 50 155 q 93 155 93 82 q 93 53 l 93 9 51 9 q 9 9 9 54 q 9 96 49 96 q 93 96 93 54 q")!,
    ]
}

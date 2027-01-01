import SwiftUI

struct WallGlance: View {
    let store: any HomeDataSource
    @Binding var light: Bool
    let openClock: () -> Void
    @Environment(WallFeedback.self) private var feedback
    @AppStorage("wall.twelveHour") private var twelve = false
    @State private var dayOffset = 0
    @State private var hour: Int?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Namespace private var highlight
    private var paper: Color { Color(uiColor: .systemBackground) }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            VStack(spacing: 14) {
                TimelineView(.everyMinute) { _ in
                    let date = store.now
                    if h < 400 {
                        HStack(spacing: 12) {
                            clock(date, compact: true).frame(width: 100, height: 100)
                            dates(date, compact: true).padding(6).wallTile(100)
                        }
                    } else {
                        VStack(spacing: 14) {
                            dates(date, compact: false).padding(10).wallTile(h * 0.152)
                            clock(date, compact: false).frame(height: min(304, h * 0.47))
                        }
                    }
                }
                weather.wallTile()
                    .task(id: dayOffset) {
                        guard dayOffset != 0 else { return }
                        do { try await Task.sleep(for: .seconds(30)) } catch { return }
                        dayOffset = 0
                    }
                    .task(id: hour) {
                        guard hour != nil else { return }
                        do { try await Task.sleep(for: .seconds(7)) } catch { return }
                        hour = nil
                    }
            }
        }
    }

    private func clock(_ date: Date, compact: Bool) -> some View {
        Button {
            openClock()
        } label: {
            StackTime(date: date, twelve: twelve, compact: compact)
                .opacity(feedback.reading == nil ? 1 : 0)
                .overlay {
                    if let reading = feedback.reading {
                        WallMeter(reading: reading).transition(.scale(scale: 0.93).combined(with: .opacity))
                    }
                }
                .animation(reduce ? nil : .easeOut(duration: 0.18), value: feedback.reading != nil)
                .foregroundStyle(paper)
                .background(Color.primary, in: .rect(cornerRadius: compact ? 18 : 32))
        }
        .accessibilityIdentifier("stack-clock")
        .accessibilityHint("Expand clock")
    }

    private func dates(_ date: Date, compact: Bool) -> some View {
        let outer = compact ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 4))
        let inner = compact ? AnyLayout(HStackLayout(spacing: 5)) : AnyLayout(VStackLayout(spacing: 5))
        return outer {
            inner {
                Text(
                    PanelTimeZone.calendar.date(byAdding: .day, value: dayOffset, to: date) ?? date,
                    format: .dateTime.month(.abbreviated)
                ).font(.system(size: compact ? 18 : 24, weight: .semibold))
                    .frame(maxHeight: .infinity)
                if compact { Spacer() }
                Button {
                    withAnimation(.smooth(duration: 0.3)) { light.toggle() }
                } label: {
                    Image(systemName: light ? "moon" : "sun.max").contentTransition(.symbolEffect(.replace))
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(
                            .primary.opacity(0.14), in: Capsule())
                }.frame(width: compact ? 44 : nil).accessibilityLabel(light ? "Dark mode" : "Light mode")
            }.frame(width: compact ? nil : 51, height: compact ? 32 : nil)
            if !compact { Divider().padding(.horizontal, 3) }
            HStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { index in
                    let day = PanelTimeZone.calendar.date(byAdding: .day, value: index, to: date) ?? date
                    Button {
                        hour = nil
                        withAnimation(reduce ? nil : .spring(duration: 0.34, bounce: 0.14)) { dayOffset = index }
                    } label: {
                        VStack(spacing: 4) {
                            Text(day, format: .dateTime.weekday(.abbreviated)).textCase(.uppercase).font(
                                .system(size: compact ? 11 : 14, weight: .semibold))
                            Text(day, format: .dateTime.day(.twoDigits)).font(.system(size: compact ? 21 : 28))
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                            .foregroundStyle(index == dayOffset ? paper : Color.primary)
                            .background {
                                if index == dayOffset { Capsule().matchedGeometryEffect(id: "day", in: highlight) }
                            }
                    }.accessibilityAddTraits(index == dayOffset ? .isSelected : [])
                        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).month().day()))
                }
            }
        }
    }
    @ViewBuilder private var weather: some View {
        if store.status(for: .weather) == .live {
            if dayOffset > 0 {
                forecast
            } else {
                let w = store.weather
                let sample = hour.flatMap { w.hours.indices.contains($0) ? w.hours[$0] : nil }
                VStack(spacing: 2) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 0) {
                            if let sample {
                                HStack(spacing: 5) {
                                    if let instant = sample.instant {
                                        Text(instant, style: .time)
                                    } else {
                                        Text(sample.time)
                                    }
                                    Text(sample.condition ?? "")
                                }.font(.system(size: 17))
                            } else {
                                Text(w.condition)
                            }
                            Text("\(sample?.temperature ?? w.temperature)°").font(.system(size: 55)).tracking(-4)
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text("H \(w.high)°")
                            Text("L \(w.low)°")
                        }.foregroundStyle(.secondary)
                    }.padding(.horizontal, 4).padding(.top, 2)
                    Spacer(minLength: 0)
                    trend(w.hours.map(\.temperature)).frame(height: 39)
                    HStack(spacing: 8) {
                        solar(w.sunrise, "sunrise")
                        Divider().frame(height: 23)
                        solar(w.sunset, "sunset")
                    }.font(.system(size: 18)).frame(maxWidth: .infinity, minHeight: 40).background(
                        .primary.opacity(0.13), in: .rect(cornerRadius: 15))
                }.padding(10).foregroundStyle(.white)
                    .background { WallHills(date: sample?.instant ?? store.now, weather: w, expanded: false) }
                    .clipShape(.rect(cornerRadius: 25))
            }
        } else {
            Text("Weather unavailable")
        }
    }
    static func key(_ date: Date, offset: Int) -> String {
        let calendar = PanelTimeZone.calendar
        let d = calendar.date(byAdding: .day, value: offset, to: date) ?? date
        return String(
            format: "%04d-%02d-%02d", calendar.component(.year, from: d), calendar.component(.month, from: d),
            calendar.component(.day, from: d))
    }
    @ViewBuilder private var forecast: some View {
        if let day = store.weather.days.first(where: { $0.date == Self.key(store.now, offset: dayOffset) }) {
            VStack(alignment: .leading, spacing: 12) {
                Text(WeatherPresentation.condition(code: day.weatherCode)).font(.system(size: 22))
                HStack(alignment: .firstTextBaseline) {
                    Text("H")
                    Text("\(day.hi,specifier:"%.0f")°").font(.system(size: 47))
                    Spacer()
                    Text("L")
                    Text("\(day.lo,specifier:"%.0f")°").font(.system(size: 47))
                }
                if let chance = day.precipProbability {
                    HStack {
                        Image(systemName: "drop")
                        Text("Precipitation")
                        Spacer()
                        Text("\(chance, specifier:"%.0f")%")
                    }
                    .padding(12).background(.primary.opacity(0.1), in: .rect(cornerRadius: 14))
                }
            }.padding(15)
        } else {
            Text("Forecast unavailable")
        }
    }
    private func solar(_ date: Date?, _ image: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: image)
            if let date { Text(date, style: .time) } else { Text("—") }
        }.frame(maxWidth: .infinity)
    }
    private func trend(_ values: [Int]) -> some View {
        GeometryReader { geo in
            Canvas { context, size in
                guard values.count > 1, let low = values.min(), let high = values.max() else { return }
                let step = size.width / CGFloat(values.count - 1)
                var path = Path()
                var last = CGPoint.zero
                for (i, value) in values.enumerated() {
                    let point = CGPoint(
                        x: CGFloat(i) * step,
                        y: high == low
                            ? size.height / 2
                            : 2 + max(0, size.height - 8) * CGFloat(high - value) / CGFloat(high - low))
                    if i == (hour ?? 0) {
                        let x = min(size.width - 5, max(5, point.x))
                        let y = min(size.height - 5, max(5, point.y))
                        let dot = Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                        context.stroke(dot, with: .color(.black), lineWidth: 4)
                        context.fill(dot, with: .foreground)
                    }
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
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { drag in
                    let fraction = min(1, max(0, drag.location.x / max(1, geo.size.width)))
                    hour = Int((fraction * CGFloat(max(0, values.count - 1))).rounded())
                }
            )
            .accessibilityElement().accessibilityLabel("Hourly forecast")
            .accessibilityAdjustableAction { direction in
                hour = min(max(0, values.count - 1), max(0, (hour ?? 0) + (direction == .increment ? 1 : -1)))
            }
        }
    }
}

struct StackTime: View {
    let date: Date
    var twelve = false
    var compact = false
    var expanded = false
    var rolling = true
    @Environment(\.accessibilityReduceMotion) private var reduce
    static func digits(_ date: Date, twelve: Bool = false) -> [Int] {
        let calendar = PanelTimeZone.calendar
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let h = twelve ? (hour + 11) % 12 + 1 : hour
        return [h / 10, h % 10, minute / 10, minute % 10]
    }
    var body: some View {
        let digits = Self.digits(date, twelve: twelve)
        GeometryReader { geo in
            let scale = min(geo.size.width / (expanded ? 790 : 490), geo.size.height / (expanded ? 190 : 490))
            ZStack {
                ForEach(0..<4, id: \.self) { index in
                    let left = index / 2 * 2
                    let a = digits[left]
                    let b = digits[left + 1]
                    let w: CGFloat = a == 1 ? 79 : 105
                    let span: CGFloat = (a == 1 || b == 1 ? 293 : 337) * (expanded ? 1 : 0.93)
                    let stretch = span / (w + 33 + (b == 1 ? 79 : 105))
                    let x =
                        (expanded ? (left == 0 ? -218.0 : 218.0) : 0) - span / 2
                        + (index % 2 == 1 ? (w + 33) * stretch : 0)
                    let y: CGFloat = expanded ? 0 : (left == 0 ? -97 : 97)
                    ZStack {
                        Canvas { ctx, _ in
                            ctx.scaleBy(x: scale * stretch, y: scale)
                            ctx.translateBy(x: 16, y: 10)
                            ctx.stroke(
                                Self.paths[digits[index]], with: .foreground,
                                style: StrokeStyle(lineWidth: 36, lineCap: .round, lineJoin: .round))
                        }.id(digits[index])
                            .transition(.asymmetric(insertion: .move(edge: .bottom), removal: .move(edge: .top)))
                    }.frame(width: 144 * stretch * scale, height: 184 * scale).clipped()
                        .offset(x: (x + 56 * stretch) * scale, y: y * scale)
                        .animation(
                            rolling && !reduce ? .smooth(duration: 0.48).delay(Double(3 - index) * 0.042) : nil,
                            value: digits)
                }
                if expanded {
                    ForEach([-1, 1], id: \.self) { i in
                        Circle().frame(width: 28 * scale, height: 28 * scale).offset(y: CGFloat(i) * 42 * scale)
                    }
                }
            }.frame(width: geo.size.width, height: geo.size.height)
        }
        .padding(.bottom, compact && twelve ? 14 : 0)
        .overlay(alignment: .bottomTrailing) {
            if twelve {
                Text(PanelTimeZone.calendar.component(.hour, from: date) < 12 ? "AM" : "PM").font(
                    .system(size: expanded ? 16 : 10, weight: .bold)
                ).padding(.trailing, compact ? 0 : 12).padding(.bottom, compact ? 4 : 7).frame(
                    maxWidth: compact ? .infinity : nil)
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

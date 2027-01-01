import SwiftUI

struct WallClock: View {
    let store: any HomeDataSource
    let close: () -> Void
    @AppStorage("wall.twelveHour") private var twelve = false
    @State private var browse: Int?
    @State private var preview: Int?
    static func minute(_ date: Date) -> Int {
        let c = PanelTimeZone.calendar
        return c.component(.hour, from: date) * 60 + c.component(.minute, from: date)
    }
    static func sample(_ minute: Int, on date: Date) -> Date {
        PanelTimeZone.calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date) ?? date
    }
    static func forecast(_ date: Date, weather: WeatherState) -> Int? {
        weather.hours.first { sample in
            guard let instant = sample.instant else { return false }
            return PanelTimeZone.calendar.isDate(instant, equalTo: date, toGranularity: .hour)
        }?.temperature
    }
    var body: some View {
        TimelineView(.everyMinute) { _ in
            let now = store.now
            let minute = preview ?? browse
            let date = minute.map { Self.sample($0, on: now) } ?? now
            let w = store.weather
            let temperature = minute == nil ? w.temperature : Self.forecast(date, weather: w)
            GeometryReader { geo in
                let h = geo.size.height
                let compact = geo.size.width < 540
                ZStack {
                    WallHills(date: date, weather: w, expanded: true)
                    Button(action: close) {
                        StackTime(date: date, twelve: twelve, expanded: true, rolling: minute == nil)
                            .frame(width: geo.size.width * 0.89, height: h * 0.33)
                    }.position(x: geo.size.width / 2, y: h * 0.29)
                    VStack {
                        HStack {
                            Button(twelve ? "12h" : "24h") { twelve.toggle() }
                                .frame(width: 64, height: 44).background(.white.opacity(0.14), in: Capsule())
                                .accessibilityLabel(twelve ? "Use 24-hour time" : "Use 12-hour time")
                            Spacer()
                            Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                            if store.status(for: .weather) == .live, let temperature { Text("·  \(temperature)°") }
                            Spacer()
                            Button(action: close) {
                                Image(systemName: "xmark").frame(width: 44, height: 44).background(
                                    .white.opacity(0.14), in: Circle())
                            }.accessibilityLabel("Close clock")
                        }
                        Spacer()
                        HStack(spacing: 17) {
                            Image(systemName: "moon")
                            rail(minute ?? Self.minute(now))
                            Button {
                                browse = nil
                            } label: {
                                HStack(spacing: compact ? 7 : 9) {
                                    Circle().frame(width: compact ? 8 : 10, height: compact ? 8 : 10)
                                    Text("Live").font(.system(size: compact ? 16 : 20, weight: .medium))
                                }
                                .fixedSize()
                                .padding(.horizontal, compact ? 14 : 18)
                                .frame(height: compact ? 44 : 46)
                                .foregroundStyle(minute == nil ? .black : .white)
                                .background(.white.opacity(minute == nil ? 1 : 0.14), in: Capsule())
                            }.accessibilityLabel("Return to live time")
                        }
                    }.padding(compact ? 12 : 24)
                }.foregroundStyle(.white).font(.system(size: compact ? 16 : 22, weight: .medium)).lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
        }.frame(maxHeight: 920).clipShape(.rect(cornerRadius: 30))
    }
    private func rail(_ position: Int) -> some View {
        GeometryReader { geo in
            Canvas { context, size in
                for i in 0...96 {
                    let h: CGFloat = i % 12 == 0 ? 24 : i % 4 == 0 ? 15 : 8
                    context.fill(
                        Path(CGRect(x: CGFloat(i) / 96 * size.width, y: (size.height - h) / 2, width: 1, height: h)),
                        with: .color(.white.opacity(0.65)))
                }
                context.fill(
                    Path(
                        roundedRect: CGRect(
                            x: CGFloat(position) / 1439 * size.width - 2, y: 4, width: 4, height: size.height - 8),
                        cornerRadius: 2), with: .color(.white))
            }.modifier(
                WallDrag(
                    label: "Time", value: position, range: 0...1439, length: geo.size.width, showMeter: false,
                    preview: $preview
                ) { browse = $0 }
            )
            .accessibilityElement().accessibilityLabel("Explore time of day")
            .accessibilityValue(String(format: "%02d:%02d", position / 60, position % 60))
            .accessibilityAdjustableAction { d in browse = min(1439, max(0, position + (d == .increment ? 15 : -15))) }
        }.frame(height: 54)
    }
}

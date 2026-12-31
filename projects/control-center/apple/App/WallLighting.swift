import PanelKit
import SwiftUI

struct WallLighting: View {
    let store: any HomeDataSource
    @State private var room: Accessory = .bedroom
    @State private var detail = false
    @State private var hue = 0.6
    @State private var saturation = 0.8
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var paper: Color { Color(uiColor: .systemBackground) }
    private var lamps: LampState { store.lamps }
    private var live: Bool { store.status(for: .lights) == .live }
    private var members: Range<Int> { LampState.members(room) }
    private var active: [PanelLamp] { members.compactMap { lamps.readings[LampState.ids[$0]] }.filter(\.on) }
    private var ready: Bool { live && lamps.readings.values.contains { $0.available == true } }
    private var lit: Bool { lamps.anyOn || lamps.ceiling || lamps.cabinet }
    private var kelvin: Int? {
        guard let first = active.first?.color?.kelvin, (2000...6500).contains(first),
            active.allSatisfy({ $0.color?.kelvin == first })
        else {
            return nil
        }
        return Int(first.rounded())
    }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            VStack(spacing: 14) {
                quick.padding(9).wallTile(h * 0.33)
                moods.padding(6).wallTile(h * 0.10).disabled(!ready)
                if ready {
                    VStack(spacing: 6) {
                        HStack(spacing: 0) {
                            Button {
                                detail = true
                            } label: {
                                roomInfo
                            }
                            TemperatureDial(value: kelvin) { store.send(.adjust(room, kelvin: $0)) }
                        }
                        Button {
                            detail = true
                        } label: {
                            HStack {
                                Image(systemName: "slider.horizontal.3")
                                Text("White & color")
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                            .padding(.horizontal, 12).frame(height: 52).background(
                                .primary.opacity(0.14), in: .rect(cornerRadius: 17))
                        }
                    }.padding(9).wallTile()
                } else {
                    Text(live ? "Room controls unavailable" : "Lights unavailable").wallTile()
                }
                power.frame(height: h * 0.125).disabled(!live)
            }
        }
        .sheet(isPresented: $detail) { controls }
        .animation(.smooth(duration: 0.25), value: lamps.on)
    }

    private var quick: some View {
        let mix = WallSpeaker.balance(store.rooms)
        return HStack(spacing: 8) {
            VStack(spacing: 7) {
                HStack(spacing: 6) {
                    key(.bedroom, "Bedroom", "bed.double.fill")
                    key(.livingRoom, "Lamps", "lamp.table.fill")
                }
                HStack(spacing: 6) {
                    key(.ceiling, "Ceiling", "ceiling")
                    key(.cabinet, "Counter", "counter")
                }
            }.frame(width: 144)
            WallLevel(label: "Lamp brightness", value: live ? lamps.brightness : nil, symbol: "sun.max") { value in
                if ready { store.send(.adjust(.lamps, pct: value)) } else { store.send(.brightness(value)) }
            }
            WallLevel(
                label: "Volume excluding TV",
                value: mix.levels.isEmpty ? nil : SonosVolumeBalance.average(Array(mix.levels.values)),
                symbol: "speaker.wave.2.fill"
            ) {
                store.send(.roomVolumes(mix.adjusted(to: $0)))
            }
        }
    }
    private func key(_ group: Accessory, _ name: String, _ icon: String) -> some View {
        let on = lamps.isOn(group)
        return Button {
            if group == .bedroom || group == .livingRoom { room = group }
            store.send(.toggle(group))
        } label: {
            VStack(spacing: 4) {
                Circle().fill(.primary.opacity(on ? 1 : 0.14))
                    .overlay(
                        lampIcon(icon).foregroundStyle(on ? paper : Color.primary))
                Text(name).font(.system(size: 15, weight: .medium))
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.disabled(!live).accessibilityLabel(group == .livingRoom ? "Living room lamps" : group.name)
            .accessibilityValue(!live ? "Unavailable" : on ? "On" : "Off")
    }
    @ViewBuilder private func lampIcon(_ icon: String) -> some View {
        switch icon {
        case "ceiling":
            Path(
                "12 1 m 24 1 l 24 5 l 20 5 l 20 12 l 31 12 34 21 34 27 c 2 27 l 2 21 5 12 16 12 c 16 5 l 12 5 l h 13 29 m 23 29 l 22 36 14 36 13 29 c h"
            )!.fill().frame(width: 36, height: 36)
        case "counter":
            VStack(spacing: 3) {
                Capsule().frame(width: 35, height: 10)
                Capsule().frame(width: 35, height: 4)
                HStack(spacing: 8) {
                    ForEach(-1...1, id: \.self) { n in
                        Capsule().frame(width: 3, height: 10).rotationEffect(.degrees(-Double(n) * 28))
                    }
                }
            }
        default: Image(systemName: icon).font(.system(size: 30))
        }
    }
    private static let scenes: [(String, Int, Int?)] = [
        ("Read", 85, 3900), ("Relax", 65, 2700), ("Movie", 28, nil), ("Night", 10, 2200),
    ]
    private var moods: some View {
        HStack(spacing: 0) {
            ForEach(Self.scenes, id: \.0) { scene in
                let selected =
                    lamps.readings.count == LampState.ids.count
                    && lamps.readings.values.allSatisfy {
                        $0.on && $0.brightness == scene.1
                            && (scene.2 == nil
                                ? Self.matches($0, hex: "#856bef") : $0.color?.kelvin == scene.2.map(Double.init))
                    }
                Button {
                    store.send(.adjust(.lamps, pct: scene.1, kelvin: scene.2, hex: scene.2 == nil ? "#856bef" : nil))
                } label: {
                    Text(scene.0).font(.system(size: 18)).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(selected ? paper : Color.primary)
                        .background(selected ? Color.primary : .clear, in: .rect(cornerRadius: 18))
                }
            }
        }.opacity(ready ? 1 : 0.4)
    }
    private var activeSummary: String {
        let unavailable = members.count { lamps.readings[LampState.ids[$0]]?.available != true }
        if unavailable > 0 { return "\(active.count) on · \(unavailable) offline" }
        return "●  \(active.count) of \(members.count) on"
    }
    private var roomInfo: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(room.name)
                Image(systemName: "chevron.down").font(.system(size: 14))
            }
            .font(.system(size: 22))
            Text(activeSummary).font(.system(size: 17)).foregroundStyle(.secondary)
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                if let kelvin {
                    Text(String(kelvin)).tracking(-2)
                    Text("K").font(.system(size: 21))
                } else {
                    Text(active.isEmpty ? "Off" : active.allSatisfy { $0.color?.xy != nil } ? "Color" : "Mixed")
                }
            }.font(.system(size: 46)).padding(.bottom, 18)
        }.padding(.leading, 4).frame(width: 132, alignment: .leading)
    }
    private var power: some View {
        Button {
            store.send(.setAllLights(!lit))
        } label: {
            HStack {
                Text(!live ? "Unavailable" : lit ? "All lights off" : "All lights on").font(
                    .system(size: 24, weight: .medium)
                ).tracking(-0.8).padding(.leading, 14)
                Spacer()
                TimelineView(.animation(minimumInterval: 1 / 12, paused: reduce || !lit)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6)
                    HStack(spacing: 6) {
                        ForEach(0..<2, id: \.self) { _ in
                            Circle().overlay(
                                Circle().fill(Color.primary).frame(width: 17, height: 17)
                                    .offset(x: reduce ? -6 : 8 * sin(phase * Double.pi / 3), y: -7)
                            )
                            .scaleEffect(y: lit && (reduce || phase > 0.16) ? 1 : 0.12)
                        }
                    }.frame(width: 110)
                }
            }.padding(12).foregroundStyle(paper).background(Color.primary, in: Capsule())
        }
    }
    // Match the server's sRGB -> CIE xy conversion and tolerance against
    // reported lamp state so a physical change clears the selected preset.
    private static func matches(_ lamp: PanelLamp, hex: String) -> Bool {
        guard let xy = lamp.color?.xy, xy.count == 2, let rgb = Int(hex.dropFirst(), radix: 16) else { return false }
        func channel(_ shift: Int) -> Double {
            let n = Double((rgb >> shift) & 255) / 255
            return n <= 0.04045 ? n / 12.92 : pow((n + 0.055) / 1.055, 2.4)
        }
        let r = channel(16)
        let g = channel(8)
        let b = channel(0)
        let x = 0.4124 * r + 0.3576 * g + 0.1805 * b
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        let z = 0.0193 * r + 0.1192 * g + 0.9505 * b
        return abs(x / (x + y + z) - xy[0]) <= 0.005 && abs(y / (x + y + z) - xy[1]) <= 0.005
    }
    private static let colors = [
        ("Red", "#ff5a52"), ("Coral", "#ff8676"), ("Amber", "#ffb132"), ("Lemon", "#ffe76d"), ("Lime", "#bcdf45"),
        ("Jade", "#56d49c"), ("Aqua", "#43d7d6"), ("Sky", "#65baff"), ("Blue", "#5165ff"), ("Violet", "#a283fc"),
        ("Orchid", "#de89fa"), ("Pink", "#ff76af"),
    ]
    private var controls: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Picker("Room", selection: $room) {
                        Text("Bedroom").tag(Accessory.bedroom)
                        Text("Living room").tag(Accessory.livingRoom)
                    }.pickerStyle(.segmented)
                    if ready {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 112))]) {
                            ForEach(members, id: \.self) { i in
                                let id = LampState.ids[i]
                                let available = lamps.readings[id]?.available == true
                                choice(LampState.names[i], lamps.on[i]) { store.send(.lamp(id, !lamps.on[i])) }
                                    .disabled(!available).opacity(available ? 1 : 0.4)
                            }
                        }
                        WallLevel(label: "Brightness", value: SonosVolumeBalance.average(active.map(\.brightness))) {
                            store.send(.adjust(room, pct: $0))
                        }.frame(height: 56)
                        HStack {
                            ForEach([2200, 2700, 3900, 5000, 6500], id: \.self) { k in
                                choice("\(k)K", kelvin == k) { store.send(.adjust(room, kelvin: k)) }
                            }
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))]) {
                            ForEach(Self.colors, id: \.0) { color in
                                choice(color.0, !active.isEmpty && active.allSatisfy { Self.matches($0, hex: color.1) })
                                { store.send(.adjust(room, hex: color.1)) }
                            }
                        }
                        VStack {
                            HStack {
                                Text("Hue")
                                Slider(value: $hue)
                                Text("\(Int(hue*360))°")
                            }
                            HStack {
                                Text("Saturation")
                                Slider(value: $saturation)
                                Text("\(Int(saturation*100))%")
                            }
                            choice("Apply custom color", true) {
                                store.send(.adjust(room, hex: LampColor.hex(hue: hue, saturation: saturation)))
                            }
                        }
                    } else {
                        Text("Lights unavailable")
                    }
                }.padding(22)
            }.navigationTitle("White & color").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { detail = false } }
        }.buttonStyle(WallPress()).tint(.primary)
    }
    private func choice(_ text: String, _ selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(selected ? paper : Color.primary)
                .background(.primary.opacity(selected ? 1 : 0.10), in: Capsule())
        }
    }
}

private struct TemperatureDial: View {
    let value: Int?
    let commit: (Int) -> Void
    @GestureState private var draft: Int?
    private var current: Int? { draft ?? value }
    private func read(_ location: CGPoint, _ size: CGSize) -> Int {
        let angle = atan2(max(0, size.height - location.y), max(0, size.width - location.x))
        return 2000 + Int((angle / (CGFloat.pi / 2) * 45).rounded()) * 100
    }
    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                let radius = min(size.width, size.height) - 8
                func point(_ fraction: Double, _ r: CGFloat) -> CGPoint {
                    CGPoint(
                        x: size.width - 6 - cos(fraction * Double.pi / 2) * r,
                        y: size.height - 6 - sin(fraction * Double.pi / 2) * r)
                }
                let progress = Double((current ?? 2000) - 2000) / 4500
                for i in 0...42 {
                    let f = Double(i) / 42
                    var tick = Path()
                    tick.move(to: point(f, radius))
                    tick.addLine(to: point(f, radius - (i % 7 == 0 ? 23 : 14)))
                    context.opacity = current != nil && f <= progress ? 1 : 0.4
                    context.stroke(tick, with: .foreground, lineWidth: i % 7 == 0 ? 2.8 : 1.8)
                }
                if current != nil {
                    context.opacity = 1
                    let p = point(progress, radius - 9)
                    let rect = CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)
                    context.fill(
                        Path(ellipseIn: rect.insetBy(dx: -4, dy: -4)), with: .color(Color(uiColor: .systemBackground)))
                    context.stroke(Path(ellipseIn: rect), with: .foreground, lineWidth: 4)
                }
            }.overlay(alignment: .bottomTrailing) {
                if let current {
                    Text(draft != nil ? "\(current)K" : current < 3300 ? "Warm" : current < 4600 ? "Neutral" : "Cool")
                        .padding(.bottom, 32).padding(.trailing, 13)
                }
            }.contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($draft) { drag, state, _ in state = read(drag.location, geo.size) }
                        .onEnded { commit(read($0.location, geo.size)) }
                )
                .accessibilityElement().accessibilityLabel("White temperature")
                .accessibilityValue(current.map { "\($0) Kelvin" } ?? "Unset")
                .accessibilityAdjustableAction {
                    commit(min(6500, max(2000, (value ?? 3900) + ($0 == .increment ? 100 : -100))))
                }
        }
    }
}

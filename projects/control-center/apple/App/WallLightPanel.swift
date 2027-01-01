import PanelKit
import SwiftUI

enum LightTab: String, CaseIterable {
    case lamps = "Lamps"
    case white = "White"
    case color = "Color"
    case custom = "Custom"
}

struct WallRoom {
    let lamps: LampState
    let room: Accessory
    var members: Range<Int> { LampState.members(room) }
    // Use the same optimistic on/off flags as the buttons. Tone and level
    // still come from actual per-lamp readings, including during a toggle.
    var active: [PanelLamp] {
        members.filter { lamps.on[$0] }.compactMap { lamps.readings[LampState.ids[$0]] }
    }
    var available: Bool { members.contains { lamps.readings[LampState.ids[$0]]?.available == true } }
    var summary: String {
        let unavailable = members.count { lamps.readings[LampState.ids[$0]]?.available != true }
        if unavailable > 0 { return "\(active.count) on · \(unavailable) offline" }
        return "\(active.count) of \(members.count) on"
    }
    var level: Int { SonosVolumeBalance.average(active.map(\.brightness)) }
    var tone: String {
        if let kelvin { return "\(kelvin) K" }
        if active.isEmpty { return available ? "Off" : "Offline" }
        if let named = Self.colors.first(where: { pair in active.allSatisfy { Self.matches($0, hex: pair.1) } }) {
            return named.0
        }
        return active.allSatisfy { $0.color?.xy != nil } ? "Custom" : "Mixed"
    }
    var kelvin: Int? {
        guard let first = active.first?.color?.kelvin, (2000...6500).contains(first),
            active.allSatisfy({ $0.color?.kelvin == first })
        else {
            return nil
        }
        return Int(first.rounded())
    }

    // Match the server's sRGB -> CIE xy conversion and tolerance against
    // reported lamp state so a physical change clears the selected preset.
    static func matches(_ lamp: PanelLamp, hex: String) -> Bool {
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
    static let colors = [
        ("Red", "#ff5a52"), ("Coral", "#ff8676"), ("Amber", "#ffb132"), ("Lemon", "#ffe76d"), ("Lime", "#bcdf45"),
        ("Jade", "#56d49c"), ("Aqua", "#43d7d6"), ("Sky", "#65baff"), ("Blue", "#5165ff"), ("Violet", "#a283fc"),
        ("Orchid", "#de89fa"), ("Pink", "#ff76af"),
    ]
}

struct WallLightPanel: View {
    let store: any HomeDataSource
    @State private var room: Accessory = .lamps
    @State private var tab: LightTab = .lamps
    let close: () -> Void
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var hue = 210.0
    @State private var saturation = 75.0
    private var paper: Color { Color(uiColor: .systemBackground) }
    private var state: WallRoom { WallRoom(lamps: store.lamps, room: room) }
    private var motion: Animation? { reduce ? nil : .spring(duration: 0.32, bounce: 0.14) }
    private var hex: String { LampColor.hex(hue: hue / 360, saturation: saturation / 100) }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("Lights").font(.system(size: 26, weight: .semibold))
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 44, height: 44).background(
                        .primary.opacity(0.09), in: Circle())
                }.accessibilityLabel("Close lights")
            }
            if store.status(for: .lights) == .live {
                if tab != .lamps {
                    HStack(spacing: 0) {
                        ForEach([Accessory.lamps, .bedroom, .livingRoom]) { target in
                            segment(target == .lamps ? "All" : target.name, room == target, group: "room") {
                                room = target
                            }
                        }
                    }.padding(4).background(.primary.opacity(0.09), in: .rect(cornerRadius: 19))
                    roomControls
                }
                HStack(spacing: 0) {
                    ForEach(LightTab.allCases, id: \.self) { option in
                        segment(option.rawValue, option == tab, group: "tab") {
                            tab = option
                            if option == .lamps { room = .lamps }
                        }
                    }
                }
                Group {
                    switch tab {
                    case .lamps: lamps
                    case .white: whites
                    case .color: colors
                    case .custom: custom
                    }
                }.id(room.rawValue + tab.rawValue)
                    .transition(reduce ? .identity : .opacity.combined(with: .offset(y: 8)))
                    .frame(maxWidth: .infinity, minHeight: 292, alignment: .top)
                    .disabled(!state.available)
            } else {
                Text("Lights unavailable").frame(height: 100)
            }
        }.font(.system(size: 18, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.74)
            .padding(20)
            .frame(maxWidth: tab == .lamps ? 920 : 520)
            .background(.primary.opacity(0.065), in: .rect(cornerRadius: 32)).background(
                paper, in: .rect(cornerRadius: 32)
            )
            .overlay(RoundedRectangle(cornerRadius: 32).strokeBorder(.primary.opacity(0.13)))
            .modifier(FitPanel())
    }

    private func segment(_ title: String, _ active: Bool, group: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(motion, action)
        } label: {
            Text(title).frame(maxWidth: .infinity, minHeight: 46)
                .foregroundStyle(active && group == "tab" ? paper : Color.primary)
                .background {
                    if active {
                        RoundedRectangle(cornerRadius: 15).fill(group == "tab" ? Color.primary : paper)
                            .matchedGeometryEffect(id: group, in: selection)
                    }
                }
        }.accessibilityAddTraits(active ? .isSelected : [])
    }
    private var roomControls: some View {
        let on = store.lamps.isOn(room)
        return HStack(spacing: 18) {
            Button {
                store.send(.toggle(room))
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "power").font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(on ? paper : Color.primary)
                        .frame(width: 46, height: 46).background(.primary.opacity(on ? 1 : 0.09), in: Circle())
                    Text(state.summary)
                }
            }.accessibilityLabel(room.name + (on ? " off" : " on"))
            PanelRange(label: "Brightness", value: state.level, range: 0...100, step: 1, unit: "%", compact: true) {
                store.send(.adjust(room, pct: $0))
            }.id(room)
        }.frame(height: 55).disabled(!state.available)
    }

    private static let silhouettes = [
        "12 7 m 42 7 l 51 30 l 3 30 l h 24 32 m 30 32 l 30 46 l 43 46 l 43 50 l 11 50 l 11 46 l 24 46 l h",
        "10 7 m 44 7 l 44 26 l 10 26 l h 25 28 m 29 28 l 29 34 l 45 44 34 50 q 20 50 l 9 44 25 34 q h",
        "27 2 m 45 2 45 20 q 45 49 l 9 49 l 9 20 l 9 2 27 2 q h 27 6 m 13 6 13 20 q 13 45 l 41 45 l 41 20 l 41 6 27 6 q h 20 22 m 31 11 l 33 13 l 22 24 l h 20 30 m 34 16 l 36 18 l 22 32 l h",
        "27 5 m 55 5 55 46 27 46 c -1 46 -1 5 27 5 c h 14 47 m 40 47 l 40 51 l 14 51 l h",
        "13 16 m 13 4 27 4 q 41 4 41 16 q 41 43 l 41 48 35 48 q 19 48 l 13 48 13 43 q h 16 20 m 38 20 l 38 18 l 16 18 l h 16 26 m 38 26 l 38 24 l 16 24 l h 16 32 m 38 32 l 38 30 l 16 30 l h 16 38 m 38 38 l 38 36 l 16 36 l h",
        "7 4 m 34 4 l 40 19 l 1 19 l h 19 21 m 22 21 l 22 46 l 35 46 l 35 50 l 7 50 l 7 46 l 19 46 l h 30 21 m 32 21 l 32 28 l 30 28 l h",
        "5 47 m 26 47 l 26 51 l 5 51 l h 15 47 m 5 23 l 30 5 l 34 9 l 11 25 l 20 47 l h 25 18 m 41 0 48 19 q 50 25 l 23 25 l h",
        "25 1 m 29 1 l 29 14 l 47 14 51 34 q 3 34 l 7 14 25 14 q h 17 37 m 37 37 l 37 51 17 51 17 37 c h",
    ]
    private func silhouette(_ i: Int) -> some View {
        Canvas { ctx, size in
            guard let path = Path(Self.silhouettes[i]) else { return }
            ctx.scaleBy(x: size.width / 54, y: size.height / 54)
            ctx.fill(path, with: .foreground, style: FillStyle(eoFill: true))
        }.aspectRatio(1, contentMode: .fit)
    }
    private var lamps: some View {
        ViewThatFits(in: .horizontal) {
            grid(4).frame(minWidth: 560)
            grid(2)
        }
    }
    private func grid(_ columns: Int) -> some View {
        VStack(spacing: 14) {
            WallScenes(store: store)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
                ForEach(LampState.ids.indices, id: \.self) { i in
                    let id = LampState.ids[i]
                    let available = store.lamps.readings[id]?.available == true
                    let on = store.lamps.on[i] && available
                    Button {
                        store.send(.lamp(id, !on))
                    } label: {
                        VStack(spacing: columns == 4 ? 10 : 5) {
                            silhouette(i)
                                .frame(height: columns == 4 ? 52 : 30)
                            Text(LampState.names[i])
                            Text(!available ? "Offline" : on ? "On" : "Off").opacity(0.72).font(.system(size: 16))
                        }.frame(maxWidth: .infinity).frame(height: columns == 4 ? 161 : 103)
                            .foregroundStyle(on ? paper : Color.primary)
                            .background(Color.primary.opacity(on ? 1 : 0.09), in: .rect(cornerRadius: 23))
                            .animation(motion, value: on)
                    }.disabled(!available)
                }
            }
            HStack(spacing: 0) {
                ForEach([("Candle", 2200), ("Warm", 2700), ("Neutral", 4000), ("Daylight", 6500)], id: \.1) {
                    label, k in
                    segment(label, state.kelvin == k, group: "white") { store.send(.adjust(.lamps, kelvin: k)) }
                }
            }.padding(4).background(.primary.opacity(0.09), in: Capsule())
        }
    }
    private var whites: some View {
        VStack(spacing: 16) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                ForEach([("Candle", 2200), ("Warm", 2700), ("Neutral", 4000), ("Daylight", 6500)], id: \.1) {
                    title, k in
                    let selected = state.kelvin == k
                    Button {
                        store.send(.adjust(room, kelvin: k))
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title).fontWeight(.semibold)
                                Text(String(k) + " K").font(.system(size: 16)).opacity(0.76)
                            }
                            Spacer()
                            if selected { Image(systemName: "checkmark") }
                        }.padding(.horizontal, 13).frame(height: 72)
                            .foregroundStyle(selected ? paper : Color.primary)
                            .background(.primary.opacity(selected ? 1 : 0.09), in: .rect(cornerRadius: 18))
                    }.accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            PanelRange(label: "Temperature", value: state.kelvin, range: 2000...6500, step: 50, unit: " K") {
                store.send(.adjust(room, kelvin: $0))
            }
            HStack {
                Text("Warm")
                Spacer()
                Text("Cool")
            }.foregroundStyle(.secondary)
        }
    }
    private var colors: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(WallRoom.colors, id: \.0) { name, color in
                let selected = state.tone == name
                Button {
                    store.send(.adjust(room, hex: color))
                } label: {
                    Text(name).frame(maxWidth: .infinity, minHeight: 62)
                        .foregroundStyle(selected ? paper : Color.primary)
                        .background(.primary.opacity(selected ? 1 : 0.09), in: .rect(cornerRadius: 18))
                }.accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
    private var custom: some View {
        VStack(spacing: 12) {
            HStack {
                Text(LampColor.name(hex: hex)).font(.title2)
                Spacer()
                Text(hex.uppercased()).foregroundStyle(.secondary)
            }.padding(16).background(.primary.opacity(0.09), in: .rect(cornerRadius: 18))
            PanelRange(label: "Hue", value: Int(hue), range: 0...360, step: 1, unit: "°") { hue = Double($0) }
            PanelRange(label: "Saturation", value: Int(saturation), range: 0...100, step: 1, unit: "%") {
                saturation = Double($0)
            }
            Button {
                store.send(.adjust(room, hex: hex))
            } label: {
                Text("Apply color").foregroundStyle(paper).frame(maxWidth: .infinity, minHeight: 48).background(
                    Color.primary, in: Capsule())
            }
        }
    }
}

private struct FitPanel: ViewModifier {
    func body(content: Content) -> some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView { content }
        }
    }
}

private struct PanelRange: View {
    let label: String
    let value: Int?
    let range: ClosedRange<Int>
    let step: Int
    let unit: String
    var compact = false
    let commit: (Int) -> Void
    @State private var draft: Int?
    var body: some View {
        let display = (draft ?? value).map { String($0) + unit } ?? "—"
        VStack(spacing: 5) {
            if !compact {
                HStack {
                    Text(label)
                    Spacer()
                    Text(display)
                }
            }
            HStack(spacing: 6) {
                GeometryReader { geo in
                    let base = value ?? (range.lowerBound + range.upperBound) / 2
                    let fraction =
                        CGFloat((draft ?? base) - range.lowerBound) / CGFloat(range.upperBound - range.lowerBound)
                    let width = max(0, geo.size.width - 26)
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.14)).frame(height: 6)
                        Capsule().frame(width: width * fraction + 13, height: 6)
                        Capsule().frame(width: 26, height: 20).offset(x: width * fraction)
                    }.frame(maxHeight: .infinity)
                        .modifier(
                            WallDrag(
                                label: label, value: base, range: range, step: step, length: width, showMeter: false,
                                preview: $draft, commit: commit))
                }.frame(height: 42)
                    .accessibilityElement()
                    .accessibilityLabel(label)
                    .accessibilityValue(display)
                    .accessibilityAdjustableAction { direction in
                        let n =
                            (value ?? (range.lowerBound + range.upperBound) / 2)
                            + (direction == .increment ? step : -step)
                        commit(min(range.upperBound, max(range.lowerBound, n)))
                    }
                if compact { Text(display).frame(width: 50, alignment: .trailing) }
            }
        }
    }
}

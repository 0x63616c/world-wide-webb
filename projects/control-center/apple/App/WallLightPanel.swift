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
    @Binding var room: Accessory
    @State var tab: LightTab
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
        VStack(spacing: 10) {
            HStack {
                Text("Lights").font(.system(size: 26, weight: .semibold))
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 44, height: 44).background(
                        .primary.opacity(0.09), in: Circle())
                }.accessibilityLabel("Close lights")
            }
            HStack(spacing: 0) {
                ForEach([Accessory.bedroom, .livingRoom]) { target in
                    segment(target == .bedroom ? "Bedroom" : "Living room", room == target, group: "room") {
                        room = target
                    }
                }
            }.padding(4).background(.primary.opacity(0.09), in: .rect(cornerRadius: 19))
            if store.status(for: .lights) == .live {
                roomControls
                HStack(spacing: 0) {
                    ForEach(LightTab.allCases, id: \.self) { option in
                        segment(option.rawValue, option == tab, group: "tab") { tab = option }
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
            .padding(18)
            .frame(maxWidth: 440)
            .background(.primary.opacity(0.065), in: .rect(cornerRadius: 32)).background(
                paper, in: .rect(cornerRadius: 32)
            )
            .overlay(RoundedRectangle(cornerRadius: 32).strokeBorder(.primary.opacity(0.13)))
            .modifier(FitPanel())
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, close)
            .onKeyPress(.escape) {
                close()
                return .handled
            }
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
        return HStack(spacing: 10) {
            Button {
                store.send(.toggle(room))
            } label: {
                HStack(spacing: 9) {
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

    private var lamps: some View {
        VStack(spacing: 0) {
            ForEach(state.members, id: \.self) { i in
                let id = LampState.ids[i]
                let available = store.lamps.readings[id]?.available == true
                let on = store.lamps.on[i]
                Button {
                    store.send(.lamp(id, !on))
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "lamp.table.fill").frame(width: 28)
                        Text(LampState.names[i])
                        Spacer()
                        if available {
                            Capsule().fill(.primary.opacity(on ? 1 : 0.14))
                                .frame(width: 52, height: 31)
                                .overlay(alignment: on ? .trailing : .leading) {
                                    Circle().fill(on ? paper : Color.primary).frame(width: 24, height: 24).padding(3.5)
                                }.animation(motion, value: on)
                        } else {
                            Text("Offline").foregroundStyle(.secondary)
                        }
                    }.padding(.horizontal, 7).frame(height: 56)
                }.disabled(!available).accessibilityValue(!available ? "Offline" : on ? "On" : "Off")
                if i != state.members.last { Divider().padding(.leading, 46) }
            }
            if room == .bedroom {
                Button {
                    withAnimation(motion) { tab = state.active.contains { $0.color?.xy != nil } ? .color : .white }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("White & color")
                            Text(state.tone).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "sun.max").font(.title)
                        Image(systemName: "chevron.right")
                    }.padding(16).background(.primary.opacity(0.09), in: .rect(cornerRadius: 18))
                }.padding(.top, 16)
            }
        }
    }
    private var whites: some View {
        VStack(spacing: 16) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 2), spacing: 9) {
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
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 10) {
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
            HStack {
                Text("Hue")
                Spacer()
                Text("\(Int(hue))°")
            }
            Slider(value: $hue, in: 0...360, step: 1).accessibilityLabel("Hue")
            HStack {
                Text("Saturation")
                Spacer()
                Text("\(Int(saturation))%")
            }
            Slider(value: $saturation, in: 0...100, step: 1).accessibilityLabel("Saturation")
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
                Slider(
                    value: Binding(
                        get: { Double(draft ?? value ?? range.lowerBound) }, set: { draft = Int($0.rounded()) }),
                    in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step)
                ) { editing in
                    if !editing, let draft {
                        commit(draft)
                        self.draft = nil
                    }
                }
                .accessibilityLabel(label)
                .accessibilityValue(display)
                .accessibilityAdjustableAction { direction in
                    let n = (value ?? range.lowerBound) + (direction == .increment ? step : -step)
                    commit(min(range.upperBound, max(range.lowerBound, n)))
                }
                if compact { Text(display).frame(width: 50, alignment: .trailing) }
            }
        }
    }
}

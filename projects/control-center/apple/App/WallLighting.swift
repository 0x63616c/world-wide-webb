import PanelKit
import SwiftUI

struct WallLighting: View {
    let store: any HomeDataSource
    @Binding var panel: WallPanel?
    @State private var memory: LightMemory?
    @State private var pulse = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var paper: Color { Color(uiColor: .systemBackground) }
    private var lamps: LampState { store.lamps }
    private var live: Bool { store.status(for: .lights) == .live }
    private var state: WallRoom { WallRoom(lamps: lamps, room: .lamps) }
    private var ready: Bool { live && lamps.readings.values.contains { $0.available == true } }
    private var lit: Bool { lamps.anyOn || lamps.ceiling || lamps.cabinet }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            VStack(spacing: 14) {
                quick.padding(10).wallTile(h * 0.33)
                WallClimate(store: store).wallTile(h * 0.10)
                if ready {
                    VStack(spacing: 6) {
                        if !lit, let memory, memory.canResume(lamps) {
                            Button {
                                for command in memory.commands { store.send(command) }
                                self.memory = nil
                                pulse += 1
                            } label: {
                                VStack(spacing: 8) {
                                    Image(systemName: "arrow.counterclockwise").font(.title)
                                    Text(memory.title).font(.title2.weight(.semibold))
                                    Text(memory.detail).font(.body).foregroundStyle(.secondary)
                                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        } else {
                            TemperatureDial(state: state) {
                                store.send(.adjust(.lamps, kelvin: $0))
                            }.disabled(!state.available)
                        }
                        Button {
                            panel = .lamps
                        } label: {
                            HStack {
                                Image(systemName: "slider.horizontal.3")
                                Text("Individual lamps")
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                            .padding(.horizontal, 12).frame(height: 52).background(
                                .primary.opacity(0.14), in: .rect(cornerRadius: 17))
                        }
                    }.padding(10).wallTile()
                } else {
                    Text(live ? "Room controls unavailable" : "Lights unavailable").wallTile()
                }
                power.frame(height: h * 0.125).disabled(!live)
            }
        }.onChange(of: lit) { _, on in
            if on { memory = nil }
        }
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
            WallLevel(
                label: "Lamp brightness",
                value: live ? (ready ? state.level : lamps.brightness) : nil,
                symbol: "sun.max"
            ) { value in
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
            memory = nil
            store.send(.toggle(group))
        } label: {
            VStack(spacing: 4) {
                Circle().fill(.primary.opacity(on ? 1 : 0.14))
                    .overlay(
                        lampIcon(icon).foregroundStyle(on ? paper : Color.primary)
                    )
                    .animation(reduce ? nil : .easeOut(duration: 0.19), value: on)
                    .modifier(LightPulse(trigger: pulse))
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
    private var power: some View {
        Button {
            pulse += 1
            memory = lit ? LightMemory(lamps, scene: WallScenes.activeName(in: lamps)) : nil
            store.send(.setAllLights(!lit))
        } label: {
            HStack {
                Text(!live ? "Unavailable" : lit ? "All lights off" : "All lights on").font(
                    .system(size: 24, weight: .medium)
                ).tracking(-0.8).padding(.leading, 14)
                Spacer()
                WallEyes(open: lit).frame(width: 110, height: 52)
            }.padding(.horizontal, 12).frame(maxHeight: .infinity).foregroundStyle(paper).background(
                Color.primary, in: Capsule())
        }
        .modifier(LightPulse(trigger: pulse))
    }
}

struct WallScenes: View {
    let store: any HomeDataSource
    @GestureState private var audition: Int?
    @Namespace private var sceneHighlight
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var paper: Color { Color(uiColor: .systemBackground) }
    private static let scenes: [(String, Int, Int?)] = [
        ("Read", 85, 3900), ("Relax", 65, 2700), ("Movie", 28, nil), ("Night", 10, 2200),
    ]
    static func activeName(in lamps: LampState) -> String? {
        guard lamps.on.allSatisfy({ $0 }), lamps.readings.count == LampState.ids.count else { return nil }
        return scenes.first { scene in
            lamps.readings.values.allSatisfy {
                $0.on && $0.brightness == scene.1
                    && (scene.2 == nil
                        ? WallRoom.matches($0, hex: "#856bef") : $0.color?.kelvin == scene.2.map(Double.init))
            }
        }?.0
    }
    private func apply(_ i: Int) {
        let scene = Self.scenes[i]
        store.send(.adjust(.lamps, pct: scene.1, kelvin: scene.2, hex: scene.2 == nil ? "#856bef" : nil))
    }
    var body: some View {
        let selection = audition.map { Self.scenes[$0].0 } ?? Self.activeName(in: store.lamps)
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Self.scenes.indices, id: \.self) { i in
                    Text(Self.scenes[i].0).font(.system(size: 18)).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(selection == Self.scenes[i].0 ? paper : Color.primary)
                        .background {
                            if selection == Self.scenes[i].0 {
                                RoundedRectangle(cornerRadius: 18).fill(Color.primary).matchedGeometryEffect(
                                    id: "scene", in: sceneHighlight)
                            }
                        }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { apply(i) }
                }
            }.animation(reduce ? nil : .spring(duration: 0.34), value: selection)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0).updating($audition) { drag, state, _ in
                        state = Self.sceneIndex(drag.location.x, geo.size.width)
                    }.onChanged { drag in
                        if sceneStart == nil { sceneStart = drag.time }
                    }.onEnded { drag in
                        defer { sceneStart = nil }
                        let i = Self.sceneIndex(drag.location.x, geo.size.width)
                        guard i == Self.sceneIndex(drag.startLocation.x, geo.size.width),
                            abs(drag.translation.width) < 10, abs(drag.translation.height) < 10,
                            drag.time.timeIntervalSince(sceneStart ?? .distantPast) < 0.3
                        else { return }
                        apply(i)
                    }
                )
                .onChange(of: audition != nil) { _, active in if !active { sceneStart = nil } }
        }.frame(height: 46)
            .padding(4).background(.primary.opacity(0.09), in: .rect(cornerRadius: 19))
            .overlay(alignment: .top) {
                if let audition {
                    let scene = Self.scenes[audition]
                    let tone = scene.2.map { "\($0) K" } ?? "Violet"
                    Text("\(scene.0) · \(scene.1)% · \(tone)")
                        .padding(.horizontal, 16).frame(height: 44)
                        .foregroundStyle(paper).background(Color.primary, in: Capsule())
                        .offset(y: -52).allowsHitTesting(false)
                }
            }
    }
    @State private var sceneStart: Date?
    private static func sceneIndex(_ x: CGFloat, _ width: CGFloat) -> Int {
        max(0, min(scenes.count - 1, Int(x * CGFloat(scenes.count) / max(1, width))))
    }
}

private struct LightPulse: ViewModifier {
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduce
    func body(content: Content) -> some View {
        let reduce = reduce
        return content.keyframeAnimator(initialValue: CGFloat(1), trigger: trigger) { view, scale in
            view.scaleEffect(reduce ? 1 : scale)
        } keyframes: { _ in
            CubicKeyframe(0.90, duration: 0.09)
            CubicKeyframe(1.045, duration: 0.15)
            CubicKeyframe(1, duration: 0.15)
        }
    }
}

private struct WallEyes: View {
    let open: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduce || !open)) { time in
            let phase = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 5.7)
            let blink = reduce ? 1 : max(0.08, min(1, abs(phase - 3.25) / 0.115))
            HStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { _ in
                    WallEye(opening: open ? blink : 0, gaze: reduce ? -5 : 8 * sin(phase * 2 * Double.pi / 5.7))
                        .frame(width: 52, height: 52)
                        .animation(reduce ? nil : .smooth(duration: 0.2), value: open)
                }
            }
        }.accessibilityHidden(true)
    }
}

// One continuous outline closes around the pupil, ending in a curved lid.
nonisolated private struct WallEye: View, Animatable {
    var opening: Double
    let gaze: Double
    var animatableData: Double {
        get { opening }
        set { opening = newValue }
    }
    var body: some View {
        Canvas { context, _ in
            let t = opening
            let width = 16 + 7 * t
            let left = CGPoint(x: 26 - width, y: 25 + t)
            let right = CGPoint(x: 26 + width, y: 25 + t)
            // Interpolate four quarter circles into the two halves of one lid.
            let bend = 8.5 * (1 - t)
            let middle = left.y + bend
            let tangent = width * 0.552285
            let rise = tangent * t
            let inset = width * (1 - t) / 3
            var shape = Path()
            shape.move(to: left)
            for sign: Double in [-1, 1] {
                let a = sign < 0 ? left : right
                let b = sign < 0 ? right : left
                let apex = middle + sign * width * t
                shape.addCurve(
                    to: CGPoint(x: 26, y: apex),
                    control1: CGPoint(x: a.x - sign * inset, y: a.y + bend * 2 / 3 + sign * rise),
                    control2: CGPoint(x: 26 + sign * tangent, y: apex))
                shape.addCurve(
                    to: b,
                    control1: CGPoint(x: 26 - sign * tangent, y: apex),
                    control2: CGPoint(x: b.x + sign * inset, y: b.y + bend * 2 / 3 + sign * rise))
            }
            shape.closeSubpath()
            context.fill(shape, with: .foreground)
            context.stroke(shape, with: .foreground, style: StrokeStyle(lineWidth: 5.7, lineJoin: .round))
            context.clip(to: shape)
            context.fill(Path(ellipseIn: CGRect(x: 17 + gaze, y: 11, width: 18, height: 18)), with: .color(.primary))
        }
    }
}

// Only restore the outputs that were on. The existing toggle action preserves
// each lamp's stored tone and level, including different colors in one room.
struct LightMemory {
    let ids: [String]
    let ceiling: Bool
    let counter: Bool
    let title: String
    let detail: String
    init?(_ lamps: LampState, scene: String? = nil) {
        let active = LampState.ids.indices.filter { lamps.on[$0] }.map { LampState.ids[$0] }
        guard active.allSatisfy({ lamps.readings[$0]?.available == true }) else { return nil }
        ids = active
        ceiling = lamps.ceiling
        counter = lamps.cabinet
        let count = active.count + (ceiling ? 1 : 0) + (counter ? 1 : 0)
        guard count > 0 else { return nil }
        title = scene.map { "Restore " + $0 } ?? "Restore lights"
        let levels = active.compactMap { lamps.readings[$0]?.brightness }
        let summary = count == 1 ? "1 light" : "\(count) lights"
        detail = levels.isEmpty ? summary : summary + " · \(SonosVolumeBalance.average(levels))%"
    }
    func canResume(_ lamps: LampState) -> Bool {
        !lamps.anyOn && !lamps.ceiling && !lamps.cabinet && ids.allSatisfy { lamps.readings[$0]?.available == true }
    }
    var commands: [HomeCommand] {
        var result = ids.map { HomeCommand.lamp($0, true) }
        if ceiling { result.append(.toggle(.ceiling)) }
        if counter { result.append(.toggle(.cabinet)) }
        return result
    }
}

private struct TemperatureDial: View {
    let state: WallRoom
    let commit: (Int) -> Void
    @State private var draft: Int?
    private var current: Int? { draft ?? state.kelvin }
    private var status: String {
        guard let k = current else { return state.tone }
        return k < 2400 ? "Candle" : k < 3400 ? "Warm" : k < 4700 ? "Neutral" : "Cool"
    }
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Lighting").font(.system(size: 23, weight: .medium))
                    Text(state.summary).font(.system(size: 17)).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        if let current {
                            Text(String(current)).tracking(-2)
                            Text("K").font(.system(size: 19))
                        } else {
                            Text(status)
                        }
                    }.font(.system(size: 43)).padding(.top, 14)
                }.frame(maxWidth: .infinity, alignment: .leading)
                ZStack {
                    Circle().fill(
                        LinearGradient(
                            colors: [.primary.opacity(0.14), .primary.opacity(0.035)], startPoint: .topLeading,
                            endPoint: .bottomTrailing)
                    )
                    .overlay(Circle().strokeBorder(.primary.opacity(0.17))).shadow(
                        color: .black.opacity(0.26), radius: 4, y: 3
                    ).padding(29)
                    Text(status).font(.system(size: 16)).frame(width: 80)
                    Canvas { ctx, size in
                        ctx.translateBy(x: size.width / 2, y: size.height / 2)
                        ctx.rotate(by: .degrees(-138))
                        let progress = Double((current ?? 2000) - 2000) / 4500
                        for i in 0...60 {
                            let fraction = Double(i) / 60
                            var tick = ctx
                            tick.rotate(by: .degrees(fraction * 276))
                            tick.opacity = current != nil && fraction <= progress ? 1 : 0.32
                            tick.fill(
                                Path(
                                    CGRect(x: -1, y: -68, width: i % 5 == 0 ? 2.6 : 1.7, height: i % 5 == 0 ? 16 : 10)),
                                with: .foreground)
                        }
                        if current != nil {
                            ctx.rotate(by: .degrees(progress * 276))
                            let dot = Path(ellipseIn: CGRect(x: -8.5, y: -71, width: 17, height: 17))
                            ctx.fill(dot, with: .color(Color(uiColor: .systemBackground)))
                            ctx.stroke(dot, with: .foreground, lineWidth: 4)
                        }
                    }
                }.frame(width: 144, height: 144)
            }.padding(.horizontal, 4).frame(maxHeight: .infinity)
                .modifier(
                    WallDrag(
                        label: "White", value: state.kelvin ?? 3900, range: 2000...6500, step: 50, eitherAxis: true,
                        length: geo.size.width, preview: $draft, commit: commit)
                )
                .accessibilityElement().accessibilityLabel("White temperature").accessibilityValue(
                    current.map { "\($0) Kelvin" } ?? status
                )
                .accessibilityAdjustableAction { direction in
                    commit(min(6500, max(2000, (current ?? 3900) + (direction == .increment ? 100 : -100))))
                }
        }
    }
}

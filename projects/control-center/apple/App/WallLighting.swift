import PanelKit
import SwiftUI

struct WallLighting: View {
    let store: any HomeDataSource
    @Binding var room: Accessory
    @Binding var panel: LightTab?
    @State private var pulse = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var paper: Color { Color(uiColor: .systemBackground) }
    private var lamps: LampState { store.lamps }
    private var live: Bool { store.status(for: .lights) == .live }
    private var state: WallRoom { WallRoom(lamps: lamps, room: room) }
    private var ready: Bool { live && lamps.readings.values.contains { $0.available == true } }
    private var lit: Bool { lamps.anyOn || lamps.ceiling || lamps.cabinet }
    private var kelvin: Int? { state.kelvin }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            VStack(spacing: 14) {
                quick.padding(10).wallTile(h * 0.33)
                moods.padding(6).wallTile(h * 0.10).disabled(!ready)
                if ready {
                    VStack(spacing: 6) {
                        HStack(spacing: 0) {
                            Button {
                                panel = .lamps
                            } label: {
                                roomInfo
                            }
                            TemperatureDial(value: kelvin) { store.send(.adjust(room, kelvin: $0)) }.disabled(
                                !state.available)
                        }.background { Color.clear.contentShape(.rect).onTapGesture { panel = .lamps } }
                        Button {
                            panel = state.active.contains { $0.color?.xy != nil } ? .color : .white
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
                    }.padding(10).wallTile()
                } else {
                    Text(live ? "Room controls unavailable" : "Lights unavailable").wallTile()
                }
                power.frame(height: h * 0.125).disabled(!live)
            }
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
                value: live ? (ready ? WallRoom(lamps: lamps, room: .lamps).level : lamps.brightness) : nil,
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
            if group == .bedroom || group == .livingRoom { room = group }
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
                                ? WallRoom.matches($0, hex: "#856bef") : $0.color?.kelvin == scene.2.map(Double.init))
                    }
                Button {
                    pulse += 1
                    store.send(.adjust(.lamps, pct: scene.1, kelvin: scene.2, hex: scene.2 == nil ? "#856bef" : nil))
                } label: {
                    Text(scene.0).font(.system(size: 18)).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(selected ? paper : Color.primary)
                        .background(selected ? Color.primary : .clear, in: .rect(cornerRadius: 18))
                }
            }
        }.opacity(ready ? 1 : 0.4)
    }
    private var roomInfo: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(room.name)
                Image(systemName: "chevron.down").font(.system(size: 14))
            }
            .font(.system(size: 22))
            Text("●  " + state.summary).font(.system(size: 17)).foregroundStyle(.secondary)
            Spacer()
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                if let kelvin {
                    Text(String(kelvin)).tracking(-2)
                    Text("K").font(.system(size: 21))
                } else {
                    Text(state.tone)
                }
            }.font(.system(size: 46)).padding(.bottom, 18)
        }.padding(.leading, 4).padding(.top, 2).padding(.trailing, 10).frame(width: 138, alignment: .leading)
    }
    private var power: some View {
        Button {
            pulse += 1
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

private struct DialTrack: Shape {
    func path(in rect: CGRect) -> Path {
        var arc = Path()
        arc.addArc(
            center: .init(x: rect.maxX - 6, y: rect.maxY - 6), radius: max(1, min(rect.width, rect.height) - 23),
            startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        return arc.strokedPath(StrokeStyle(lineWidth: 54, lineCap: .round))
    }
}

private struct TemperatureDial: View {
    let value: Int?
    let commit: (Int) -> Void
    @GestureState private var draft: Int?
    private var current: Int? { draft ?? value }
    private func read(_ location: CGPoint, _ size: CGSize) -> Int {
        let angle = atan2(max(0, size.height - 6 - location.y), max(0, size.width - 6 - location.x))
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
            }.contentShape(DialTrack())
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

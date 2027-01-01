import SwiftUI

struct WallDashboard: View {
    let store: any HomeDataSource
    @Environment(\.panelContentInsets) private var insets
    @State private var room: Accessory = .bedroom
    @State private var panel: LightTab?
    @Environment(\.accessibilityReduceMotion) private var reduce
    @AppStorage("wall.light") private var light = false

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 860 && geo.size.width > geo.size.height && geo.size.height >= 590
            let count = wide ? 3 : (geo.size.width >= 670 ? 2 : 1)
            let scale = min(
                wide ? geo.size.height / 643 : count == 1 ? 1.12 : 1.45, geo.size.width / CGFloat(318 * count + 14))
            let height = wide ? geo.size.height / scale - 28 : 646
            Group {
                if wide {
                    HStack(spacing: 14) { columns(height) }
                } else {
                    VStack(spacing: 14) {
                        if count == 2 {
                            HStack(spacing: 14) {
                                glance(height)
                                lighting(height)
                            }
                            audio(height)
                        } else {
                            glance(332)
                            lighting(height)
                            audio(height)
                        }
                    }
                }
            }
            .padding(.vertical, 14)
            .font(.system(size: 20, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.6)
            .scaleEffect(scale, anchor: .top)
            .frame(width: geo.size.width, height: wide ? geo.size.height : nil, alignment: .top)
            .modifier(WallScroll(enabled: !wide, height: (count == 2 ? 1334 : 1680) * scale))
        }
        .padding(insets)
        .allowsHitTesting(panel == nil)
        .accessibilityHidden(panel != nil)
        .overlay {
            if let panel {
                Color.black.opacity(0.56).ignoresSafeArea()
                    .onTapGesture { self.panel = nil }.accessibilityHidden(true)
                WallLightPanel(store: store, room: $room, tab: panel, close: { self.panel = nil })
                    .padding(insets).padding(12)
                    .transition(
                        reduce ? .opacity : .scale(scale: 0.82, anchor: .init(x: 0.5, y: 0.7)).combined(with: .opacity))
            }
        }
        .animation(reduce ? nil : .spring(duration: 0.36, bounce: 0.18), value: panel != nil)
        .buttonStyle(WallPress())
        .foregroundStyle(Color.primary)
        .tint(.primary)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .environment(\.colorScheme, light ? .light : .dark)
    }

    @ViewBuilder private func columns(_ h: CGFloat) -> some View {
        glance(h)
        lighting(h)
        audio(h)
    }
    private func glance(_ h: CGFloat) -> some View {
        WallGlance(store: store, light: $light)
            .frame(width: 304, height: h)
    }
    private func lighting(_ h: CGFloat) -> some View {
        WallLighting(store: store, room: $room, panel: $panel).frame(width: 304, height: h)
    }
    private func audio(_ h: CGFloat) -> some View {
        WallAudio(store: store).frame(width: 304, height: h)
    }
}

private struct WallScroll: ViewModifier {
    let enabled: Bool
    let height: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if enabled { ScrollView { content.frame(height: height, alignment: .top) } } else { content }
    }
}

struct WallPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduce
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(.rect)
            .scaleEffect(configuration.isPressed && !reduce ? 0.965 : 1)
            .animation(.spring(duration: 0.24), value: configuration.isPressed)
    }
}

extension View {
    func wallTile(_ height: CGFloat? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
        return frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(height: height)
            .background(Color.primary.opacity(0.072), in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
    }
}

// Keep a drag local until release, including when polling refreshes the level.
struct WallLevel: View {
    let label: String
    let value: Int?
    var symbol: String? = nil
    var muted = false
    var leadingIcon: String? = nil
    let commit: (Int) -> Void
    @GestureState private var preview: Int?
    private var amount: Int { preview ?? value ?? 0 }
    private var fraction: CGFloat { CGFloat(amount) / 100 }
    private var percent: String { value == nil ? "—" : "\(amount)%" }
    var body: some View {
        GeometryReader { geo in
            Group {
                if let symbol {
                    ZStack {
                        Capsule().fill(.primary.opacity(0.14))
                        legend(symbol)
                        ZStack {
                            Rectangle().fill(Color.primary)
                            legend(symbol).foregroundStyle(Color(uiColor: .systemBackground))
                        }.mask(alignment: .bottom) { Rectangle().frame(height: geo.size.height * fraction) }
                    }.clipShape(Capsule())
                } else {
                    VStack(spacing: 6) {
                        HStack {
                            if let leadingIcon { Image(systemName: leadingIcon) }
                            Text(label)
                            Spacer()
                            Text(muted && preview == nil ? "Muted" : percent).foregroundStyle(.secondary)
                        }
                        Capsule().fill(.primary.opacity(0.14)).frame(height: 13)
                            .overlay(alignment: .leading) {
                                Capsule().frame(width: geo.size.width * fraction).opacity(muted ? 0.45 : 1)
                            }
                    }.frame(maxHeight: .infinity)
                }
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 8)
                    .updating($preview) { drag, state, _ in
                        if aligned(drag.translation) { state = level(drag.location, geo.size) }
                    }
                    .onEnded { drag in
                        if aligned(drag.translation) { commit(level(drag.location, geo.size)) }
                    }
                    .exclusively(
                        before: SpatialTapGesture().onEnded { tap in
                            if symbol != nil || tap.location.y >= geo.size.height / 2 {
                                commit(level(tap.location, geo.size))
                            }
                        })
            )

            .accessibilityElement().accessibilityLabel(label).accessibilityValue(muted ? "Muted, " + percent : percent)
            .accessibilityAdjustableAction { commit(min(100, max(0, amount + ($0 == .increment ? 5 : -5)))) }
        }.disabled(value == nil)
    }
    private func legend(_ symbol: String) -> some View {
        VStack {
            Text(percent).font(.system(size: 18, weight: .semibold))
            Spacer()
            Image(systemName: symbol).font(.system(size: 25))
        }.padding(.vertical, 18)
    }
    private func aligned(_ translation: CGSize) -> Bool {
        let horizontal = abs(translation.width) > abs(translation.height)
        return horizontal == (symbol == nil)
    }
    private func level(_ point: CGPoint, _ size: CGSize) -> Int {
        let ratio = symbol == nil ? point.x / max(1, size.width) : 1 - point.y / max(1, size.height)
        return Int((min(1, max(0, ratio)) * 100).rounded())
    }
}

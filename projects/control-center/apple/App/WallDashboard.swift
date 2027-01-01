import SwiftUI

enum WallPanel { case lamps, mixer, clock }

struct WallDashboard: View {
    let store: any HomeDataSource
    @Environment(\.panelContentInsets) private var insets
    @State private var feedback = WallFeedback()
    @State private var panel: WallPanel?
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
                Group {
                    switch panel {
                    case .lamps: WallLightPanel(store: store, close: dismiss)
                    case .mixer: WallMixer(store: store, close: dismiss)
                    case .clock: WallClock(store: store, close: dismiss)
                    }
                }
                .padding(insets).padding(12)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape, dismiss)
                .onKeyPress(.escape) {
                    dismiss()
                    return .handled
                }
                .transition(
                    reduce ? .opacity : .scale(scale: 0.82, anchor: .init(x: 0.5, y: 0.7)).combined(with: .opacity))
            }
        }
        .animation(reduce ? nil : .spring(duration: 0.36, bounce: 0.18), value: panel != nil)
        .environment(feedback)
        .buttonStyle(WallPress())
        .foregroundStyle(Color.primary)
        .tint(.primary)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .environment(\.colorScheme, light ? .light : .dark)
    }

    private func dismiss() { panel = nil }
    @ViewBuilder private func columns(_ h: CGFloat) -> some View {
        glance(h)
        lighting(h)
        audio(h)
    }
    private func glance(_ h: CGFloat) -> some View {
        WallGlance(store: store, light: $light, openClock: { panel = .clock })
            .frame(width: 304, height: h)
    }
    private func lighting(_ h: CGFloat) -> some View {
        WallLighting(store: store, panel: $panel).frame(width: 304, height: h)
    }
    private func audio(_ h: CGFloat) -> some View {
        WallAudio(store: store, openMixer: { panel = .mixer }).frame(width: 304, height: h)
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
            .background(
                LinearGradient(
                    colors: [.primary.opacity(0.118), .primary.opacity(0.073)], startPoint: .topLeading,
                    endPoint: .bottomTrailing), in: shape
            )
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
    var showMeter = true
    let commit: (Int) -> Void
    @State private var preview: Int?
    private var amount: Int { preview ?? value ?? 0 }
    private var fraction: CGFloat { CGFloat(amount) / 100 }
    private var percent: String { value == nil ? "—" : "\(amount)%" }
    var body: some View {
        GeometryReader { geo in
            Group {
                if let symbol {
                    ZStack {
                        Capsule().fill(.primary.opacity(0.14))
                        VStack(spacing: 7) {
                            ForEach(0..<10, id: \.self) { _ in Capsule().frame(width: 7, height: 1) }
                        }.foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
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
            .modifier(
                WallDrag(
                    label: symbol == "speaker.wave.2.fill" ? "Master volume" : label,
                    value: value, vertical: symbol != nil, length: symbol == nil ? geo.size.width : geo.size.height,
                    showMeter: showMeter, preview: $preview, commit: commit)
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
}

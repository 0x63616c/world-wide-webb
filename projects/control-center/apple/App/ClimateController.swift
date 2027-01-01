import SwiftUI

/// A full-page thermostat: drag vertically, preview locally, commit on release.
struct ClimateController: View {
    let store: any HomeDataSource
    @State private var editingLow = false
    @State private var showingMore = false
    @Environment(\.panelContentInsets) private var contentInsets
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var compact: Bool { sizeClass == .compact }
    private var climate: ClimateState { store.climate }
    private var fanSetOn: Bool { climate.selectedFanMode == "on" || (climate.selectedFanMode == nil && climate.fanOn) }
    private var levelColor: Color {
        switch climate.mode {
        case .cool: .cyan
        case .heat: .orange
        case .heatCool: editingLow ? .orange : .cyan
        case .off: .gray
        }
    }
    private var target: Int { climate.mode == .heatCool ? (editingLow ? climate.low : climate.high) : climate.target }
    private var bounds: ClosedRange<Int> {
        guard climate.mode == .heatCool else { return 67...77 }
        return editingLow ? 67...max(67, climate.high - 2) : min(77, climate.low + 2)...77
    }
    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                if climate.mode == .off {
                    Text("Off").font(
                        .system(
                            size: min(compact ? 100 : 180, geometry.size.height * 0.65), weight: .regular,
                            design: .rounded)
                    )
                    .accessibilityIdentifier("climate-value")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 0) {
                        if climate.mode == .heatCool {
                            HStack(spacing: compact ? 8 : 16) {
                                rangeSelection(low: true)
                                rangeSelection(low: false)
                            }.padding(.horizontal, compact ? 12 : 32).padding(.top, 16)
                                .padding(.top, contentInsets.top)
                                .padding(.leading, contentInsets.leading)
                                .padding(.trailing, contentInsets.trailing)
                        }
                        ClimateTemperatureSurface(
                            value: target, ambient: climate.ambient, range: bounds,
                            mode: climate.mode, accent: levelColor,
                            title: climate.mode == .heatCool ? (editingLow ? "Heat to" : "Cool to") : "Set temperature",
                            commit: setTemperature
                        )
                        .id("\(climate.mode.rawValue)-\(editingLow)")
                    }
                }
            }.background { Color(white: 0.055).ignoresSafeArea() }
                .overlay(alignment: .bottomLeading) {
                    if fanSetOn {
                        FanSymbol(on: true)
                            .font(.title3.weight(.medium))
                            .frame(width: 52, height: 52)
                            .glassEffect(.regular, in: .circle)
                            .accessibilityLabel("Fan on")
                            .accessibilityIdentifier("climate-fan-indicator")
                            .padding(24)
                            .padding(contentInsets)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    controls(availableSize: geometry.size).padding(24).padding(contentInsets)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("climate-page")
        }
    }
    private func controls(availableSize: CGSize) -> some View {
        HStack {
            Button {
                showingMore = true
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 52, height: 52)
            }.buttonStyle(.glass).buttonBorderShape(.circle)
                .accessibilityLabel("More").accessibilityIdentifier("climate-more")
                .popover(isPresented: $showingMore, arrowEdge: .bottom) {
                    ScrollView {
                        ClimateOptions(store: store)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(
                        width: min(
                            280, max(1, availableSize.width - contentInsets.leading - contentInsets.trailing - 32)),
                        // Leave room above the More button for the popover arrow and margins.
                        height: max(44, min(460, availableSize.height - contentInsets.top - contentInsets.bottom - 144))
                    )
                    .presentationCompactAdaptation(.popover)
                }
        }.font(.title3.weight(.medium))
    }

    private func rangeSelection(low: Bool) -> some View {
        Button {
            editingLow = low
        } label: {
            HStack(spacing: 12) {
                Image(systemName: low ? "sun.max.fill" : "snowflake").foregroundStyle(low ? .orange : .cyan)
                Text(low ? "Heat to" : "Cool to").foregroundStyle(.secondary)
                Text("\(low ? climate.low : climate.high)°").monospacedDigit()
            }.font(compact ? .body.weight(.medium) : .title2.weight(.medium)).padding(.horizontal, compact ? 12 : 24)
                .frame(height: 64)
                .background(editingLow == low ? .white.opacity(0.12) : .clear, in: .capsule)
        }.buttonStyle(.plain).accessibilityAddTraits(editingLow == low ? .isSelected : [])
            .accessibilityIdentifier(low ? "climate-range-low" : "climate-range-high")
    }
    private func setTemperature(_ value: Int) {
        if climate.mode == .heatCool {
            store.send(editingLow ? .low(value) : .high(value))
        } else {
            store.send(.target(value))
        }
    }
}

struct ClimateOptions: View {
    let store: any HomeDataSource

    var body: some View {
        let climate = store.climate
        VStack(alignment: .leading, spacing: 8) {
            Text("Climate mode").font(.headline)
            ForEach(ClimateMode.selectable, id: \.self) { mode in
                choice(mode.label, selected: climate.mode == mode, id: "mode-\(mode.rawValue)") {
                    store.send(.mode(mode))
                }
            }
            .disabled(store.status(for: .climate) != .live)
            Divider()
            if store.status(for: .fan) == .live, !climate.fanModes.isEmpty {
                Text("Fan").font(.headline)
                ForEach(climate.fanModes, id: \.self) { mode in
                    choice(mode.capitalized, selected: climate.selectedFanMode == mode, id: "climate-fan-\(mode)") {
                        store.send(.fanMode(mode))
                    }
                }
            } else {
                Text("Fan unavailable").foregroundStyle(.secondary)
            }
        }.padding(20)
    }

    private func choice(_ title: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if selected { Image(systemName: "checkmark") }
            }.frame(minHeight: 44).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityIdentifier(id)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Room-temperature marker: labels sit on the line at its quarter and three-quarter marks.
private struct AmbientLine: View {
    static let height: CGFloat = 32
    let width: CGFloat
    let ambient: Int
    private let labelWidth: CGFloat = 104
    private let gap: CGFloat = 10
    private let color = Color.white.opacity(0.3)

    var body: some View {
        let edge = max(0, width / 4 - labelWidth / 2 - gap)
        let middle = max(0, width / 2 - labelWidth - 2 * gap)
        HStack(spacing: gap) {
            segment(edge)
            label("current")
            segment(middle)
            label("\(ambient)°")
            segment(edge)
        }
        .frame(width: width, height: Self.height)
    }

    private func segment(_ length: CGFloat) -> some View {
        Capsule().fill(color).frame(width: length, height: 3)
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 24, weight: .medium, design: .rounded)).monospacedDigit()
            .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: labelWidth)
    }
}

private struct ClimateTemperatureSurface: View {
    let value: Int
    let ambient: Int
    let range: ClosedRange<Int>
    let mode: ClimateMode
    let accent: Color
    let title: String
    let commit: (Int) -> Void
    @State private var dragFraction: Double?

    // 73° always sits at the vertical center; the full 67–77 setpoint range stays reachable.
    private let center = 73.0
    private func fraction(for value: Double) -> Double {
        value <= center
            ? 0.5 * (value - 67) / (center - 67)
            : 0.5 + 0.5 * (value - center) / (77 - center)
    }
    private func temperature(at fraction: Double) -> Double {
        fraction <= 0.5
            ? 67 + fraction * 2 * (center - 67)
            : center + (fraction - 0.5) * 2 * (77 - center)
    }
    private func bounded(_ value: Int) -> Int { min(range.upperBound, max(range.lowerBound, value)) }
    private var position: Double { min(1, max(0, dragFraction ?? fraction(for: Double(value)))) }
    private var displayed: Int { bounded(Int(temperature(at: position).rounded())) }
    private var levelFill: AnyShapeStyle {
        if mode == .heatCool {
            AnyShapeStyle(
                LinearGradient(
                    colors: [.orange.opacity(0.42), .cyan.opacity(0.42)],
                    startPoint: .bottom, endPoint: .top))
        } else {
            AnyShapeStyle(accent.gradient.opacity(0.38))
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            ZStack(alignment: .bottom) {
                Rectangle().fill(accent.opacity(0.08))
                Rectangle().fill(levelFill)
                    .frame(height: height * position)
                Rectangle().fill(accent.opacity(0.65)).frame(height: 1)
                    .offset(y: -height * position)
                // A faint line marks the current room temperature; unavailable data reports 0.
                if ambient > 0 {
                    AmbientLine(width: proxy.size.width, ambient: ambient)
                        .offset(y: -height * fraction(for: Double(min(77, max(67, ambient)))) + AmbientLine.height / 2)
                        .accessibilityHidden(true)
                }
                Capsule().fill(accent)
                    .frame(width: 112, height: 7)
                    .offset(y: -min(max(0, height - 9), max(9, height * position - 3.5)))
                    .accessibilityHidden(true)
                Text("\(displayed)°")
                    .font(
                        .system(
                            size: min(310, proxy.size.width * 0.32, proxy.size.height * 0.72), weight: .medium,
                            design: .rounded)
                    )
                    .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                    .contentTransition(.numericText(value: Double(displayed)))
                    .animation(.easeOut(duration: 0.16), value: displayed)
                    .shadow(color: .black.opacity(0.55), radius: 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("climate-value")
            }.contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { gesture in
                            let start = fraction(for: Double(value))
                            let proposed = start - gesture.translation.height / max(1, height)
                            dragFraction = min(
                                fraction(for: Double(range.upperBound)),
                                max(fraction(for: Double(range.lowerBound)), proposed))
                        }
                        .onEnded { _ in
                            let target = displayed
                            withAnimation(.smooth(duration: 0.22)) {
                                if target != value { commit(target) }
                                dragFraction = nil
                            }
                        }
                )
                .accessibilityElement(children: .contain)
                .accessibilityLabel(title).accessibilityValue(
                    "\(mode.label) mode, \(displayed) degrees Fahrenheit"
                        + (ambient > 0 ? ", currently \(ambient) degrees" : "")
                )
                .accessibilityAdjustableAction { direction in
                    withAnimation(.smooth(duration: 0.22)) {
                        if direction == .increment {
                            commit(bounded(value + 1))
                        } else if direction == .decrement {
                            commit(bounded(value - 1))
                        }
                    }
                }
                .accessibilityIdentifier("climate-temperature-surface")
        }
    }
}

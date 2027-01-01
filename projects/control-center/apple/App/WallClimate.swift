import SwiftUI

struct WallClimate: View {
    let store: any HomeDataSource
    @State private var showingOptions = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if store.status(for: .climate) == .live {
            let climate = store.climate
            HStack(spacing: 4) {
                step(-1)
                Button {
                    showingOptions = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: symbol).font(.system(size: 21))
                        VStack(spacing: 0) {
                            Text(target).font(.system(size: 21, weight: .semibold))
                                .contentTransition(.numericText())
                                .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: target)
                            Text("Room \(climate.ambient)°").font(.system(size: 16)).foregroundStyle(.secondary)
                        }.monospacedDigit()
                        Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .accessibilityLabel("Climate mode and fan")
                .accessibilityValue("\(target), room \(climate.ambient)°")
                .accessibilityIdentifier("wall-climate-options")
                .popover(isPresented: $showingOptions) {
                    ViewThatFits(in: .vertical) {
                        ClimateOptions(store: store).fixedSize(horizontal: false, vertical: true)
                        ScrollView { ClimateOptions(store: store) }
                    }.frame(width: 260).presentationCompactAdaptation(.popover)
                }
                step(1)
            }.padding(.horizontal, 8)
        } else {
            Text(store.status(for: .climate) == .loading ? "Loading climate…" : "Climate unavailable")
        }
    }

    private var symbol: String {
        switch store.climate.mode {
        case .cool: "snowflake"
        case .heat: "flame.fill"
        case .heatCool: "thermometer.medium"
        case .off: "power"
        }
    }

    private var target: String {
        let climate = store.climate
        switch climate.mode {
        case .cool: return "Cool to \(climate.target)°"
        case .heat: return "Heat to \(climate.target)°"
        case .heatCool: return "\(climate.low)–\(climate.high)°"
        case .off: return "A/C off"
        }
    }

    private func step(_ delta: Int) -> some View {
        let enabled = store.climate.temperatureStep(delta) != nil
        return Button {
            if let command = store.climate.temperatureStep(delta) { store.send(command) }
        } label: {
            Image(systemName: delta < 0 ? "minus" : "plus")
                .font(.system(size: 23, weight: .semibold))
                .frame(width: 50, height: 50)
                .background(.primary.opacity(0.14), in: Circle())
        }
        .disabled(!enabled).opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(delta < 0 ? "Lower temperature" : "Raise temperature")
        .accessibilityIdentifier(delta < 0 ? "tile-climate-down" : "tile-climate-up")
    }
}

import SwiftUI

struct WallReading: Equatable {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    var fraction: Double { Double(value - range.lowerBound) / Double(range.upperBound - range.lowerBound) }
    var text: String { range.upperBound == 100 ? "\(value)%" : "\(value) K" }
}

@MainActor @Observable final class WallFeedback {
    var reading: WallReading?
    private var hide: Task<Void, Never>?

    func display(_ reading: WallReading) {
        hide?.cancel()
        self.reading = reading
    }
    func release() {
        hide?.cancel()
        hide = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
            self?.reading = nil
        }
    }
}

struct WallMeter: View {
    let reading: WallReading
    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            VStack(spacing: side * 0.075) {
                Text(reading.label).font(.system(size: max(11, side * 0.078), weight: .medium))
                Text(reading.text).font(.system(size: side * 0.28, weight: .semibold)).tracking(-side * 0.013)
                    .monospacedDigit()
                HStack(spacing: 0) {
                    ForEach(0...40, id: \.self) { i in
                        Capsule().frame(width: side * 0.009, height: side * (i % 5 == 0 ? 0.10 : 0.065))
                            .opacity(Double(i) < reading.fraction * 41 ? 1 : 0.17)
                            .frame(maxWidth: .infinity)
                    }
                }.frame(width: side * 0.77)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.accessibilityHidden(true)
    }
}

// Keep the initial reading through polls. At a limit, shed excess travel so
// reversing the drag responds immediately even if the finger left the track.
struct RelativeLevel {
    let start: Int
    let range: ClosedRange<Int>
    let step: Int
    private var excess: CGFloat = 0
    init(_ value: Int, range: ClosedRange<Int> = 0...100, step: Int = 1) {
        self.start = value
        self.range = range
        self.step = step
    }
    mutating func sample(_ translation: CGFloat, length: CGFloat) -> Int {
        let delta = translation * CGFloat(range.upperBound - range.lowerBound) / max(1, length)
        let raw = CGFloat(start) + delta - excess
        let clipped = min(CGFloat(range.upperBound), max(CGFloat(range.lowerBound), raw))
        excess += raw - clipped
        return min(range.upperBound, max(range.lowerBound, Int((clipped / CGFloat(step)).rounded()) * step))
    }
}

struct WallDrag: ViewModifier {
    let label: String
    let value: Int?
    var range: ClosedRange<Int> = 0...100
    var step = 1
    var vertical = false
    var eitherAxis = false
    let length: CGFloat
    var showMeter = true
    @Binding var preview: Int?
    let commit: (Int) -> Void
    @Environment(WallFeedback.self) private var feedback
    @GestureState private var active = false
    @State private var session: RelativeLevel?
    @State private var axis: Bool?

    func body(content: Content) -> some View {
        content.contentShape(.rect).gesture(
            DragGesture(minimumDistance: 5)
                .updating($active) { _, flag, _ in flag = true }
                .onChanged { drag in
                    guard let value else { return }
                    let travel = drag.translation
                    let useY = axis ?? (abs(travel.height) > abs(travel.width))
                    axis = useY
                    guard eitherAxis || useY == vertical else { return }
                    var tracking = session ?? RelativeLevel(value, range: range, step: step)
                    let next = tracking.sample(useY ? -travel.height : travel.width, length: length)
                    session = tracking
                    preview = next
                    if showMeter { feedback.display(WallReading(label: label, value: next, range: range)) }
                }
                .onEnded { _ in
                    if let session, let preview, value != nil, preview != session.start { commit(preview) }
                    clear()
                }
        )
        .onChange(of: active) { _, tracking in if !tracking { clear() } }
        .onDisappear { clear() }
    }
    private func clear() {
        if showMeter && session != nil { feedback.release() }
        preview = nil
        session = nil
        axis = nil
    }
}

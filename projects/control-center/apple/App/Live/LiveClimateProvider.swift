import Foundation
import OSLog
import Observation
import PanelKit

/// Opt-in only. No networking at initialization and no invented initial readings.
@MainActor @Observable final class LiveClimateProvider {
    private(set) var climate: ClimateState?
    private(set) var serverState: ClimateAPIState?
    private(set) var reportedAction: ClimateAction?
    private(set) var ambientFahrenheit: Double?
    private(set) var availability: LiveAvailability = .loading
    private(set) var pending: Set<String> = []
    private(set) var lastError: PanelAPIError?
    private(set) var errorMessage: String?
    private(set) var errorRevision = 0
    @ObservationIgnored private var confirmedClimate: ClimateState?
    @ObservationIgnored private let api: ClimateAPI
    @ObservationIgnored private var queue: [HomeCommand] = []
    @ObservationIgnored private var mutationTask: Task<Void, Never>?
    @ObservationIgnored private let clock: SyncClock
    @ObservationIgnored private var pollingTask: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var refreshing = false

    init(api: ClimateAPI, clock: SyncClock = .continuous()) {
        self.api = api
        self.clock = clock
    }
    deinit {
        mutationTask?.cancel()
        pollingTask?.cancel()
    }

    func refresh() async {
        guard queue.isEmpty, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let startedAt = revision
        do {
            let state = try await api.get()
            guard !Task.isCancelled, revision == startedAt else { return }
            accept(state)
        } catch {
            guard !Task.isCancelled, revision == startedAt else { return }
            fail(error)
        }
    }

    func startPolling(every interval: Duration = .seconds(30)) {
        guard interval > .zero else { return }
        pollingTask?.cancel()
        let clock = self.clock
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                await self?.refresh()
                do { try await clock.sleep(interval) } catch { return }
            }
        }
    }

    func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        mutationTask?.cancel()
        mutationTask = nil
        revision += 1
        for _ in queue { PanelCommandLog.shared.record(control: "climate.queued", error: "cancelled") }
        queue.removeAll()
        if !pending.isEmpty { pending = [] }
        if climate != confirmedClimate { climate = confirmedClimate }
    }

    @discardableResult func send(_ command: HomeCommand) -> Bool {
        switch command {
        case .mode, .target, .low, .high, .shiftRange: break
        default: return false
        }
        // Range edits require real confirmed setpoints, never the prototype fixture.
        guard climate != nil else { return false }
        queue.append(command)
        errorMessage = nil
        render()
        revision += 1
        pending = ["climate"]
        guard mutationTask == nil else { return true }
        mutationTask = Task { [weak self] in
            while !Task.isCancelled, let self, let command = self.queue.first {
                do {
                    let state = try await self.perform(command)
                    guard !Task.isCancelled else { return }
                    self.queue.removeFirst()
                    self.accept(state)
                    if self.queue.isEmpty {
                        self.pending = []
                        self.mutationTask = nil
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    for _ in self.queue.dropFirst() {
                        PanelCommandLog.shared.record(control: "climate.queued", error: "dropped: action unavailable")
                    }
                    self.queue.removeAll()
                    self.pending = []
                    self.mutationTask = nil
                    self.climate = self.confirmedClimate
                    self.lastError = error as? PanelAPIError
                    self.errorMessage = "Couldn’t change the temperature. Try again."
                    self.errorRevision += 1
                    Logger(subsystem: "co.worldwidewebb.panel", category: "commands").error("Climate command failed")
                    return
                }
            }
        }
        return true
    }

    static func boundedInt(_ value: Double, min lower: Int = -1_000_000, max upper: Int = 1_000_000) -> Int? {
        guard value.isFinite else { return nil }
        let rounded = value.rounded()
        if rounded <= Double(lower) { return lower }
        if rounded >= Double(upper) { return upper }
        return Int(rounded)
    }

    private static func apiMode(for mode: ClimateMode) -> ClimateAPIMode {
        switch mode {
        case .cool: .cool
        case .heat: .heat
        case .heatCool: .heatCool
        case .off: .off
        }
    }

    private static func climateMode(for mode: ClimateAPIMode) -> ClimateMode {
        switch mode {
        case .cool: .cool
        case .heat: .heat
        case .heatCool: .heatCool
        case .off: .off
        }
    }

    private func perform(_ command: HomeCommand) async throws -> ClimateAPIState {
        guard let climate = confirmedClimate else { throw PanelAPIError.notConfigured }
        switch command {
        case .mode(let mode): return try await api.setMode(Self.apiMode(for: mode))
        case .target(let target): return try await api.setTarget(target)
        case .low(let low): return try await api.setRange(low: low, high: climate.high)
        case .high(let high): return try await api.setRange(low: climate.low, high: high)
        case .shiftRange(let delta):
            // Preserve width at the boundaries, matching MockHomeDataSource.
            let step = min(77 - climate.high, max(67 - climate.low, delta))
            return try await api.setRange(low: climate.low + step, high: climate.high + step)
        default: preconditionFailure("Unsupported climate command")
        }
    }

    private func accept(_ state: ClimateAPIState) {
        var mapped = confirmedClimate ?? ClimateState()
        mapped.mode = Self.climateMode(for: state.mode)
        mapped.ambient = Self.boundedInt(state.ambient) ?? mapped.ambient
        switch state.setpoints {
        case .single(let target):
            mapped.target = target
            (mapped.low, mapped.high) = Self.range(around: target)
        case .range(let low, let high):
            mapped.low = low
            mapped.high = high
            mapped.target = Self.boundedInt((Double(low) + Double(high)) / 2) ?? mapped.target
        case .off(let target, let low, let high):
            if let target, let value = Self.boundedInt(target) { mapped.target = value }
            if let low, let high, let lowInt = Self.boundedInt(low), let highInt = Self.boundedInt(high) {
                mapped.low = lowInt
                mapped.high = highInt
                if target == nil, let mid = Self.boundedInt((low + high) / 2) { mapped.target = mid }
            } else if let target, let value = Self.boundedInt(target) {
                (mapped.low, mapped.high) = Self.range(around: value)
            }
        }
        // fanOn is not exposed by climate.get; do not infer fan activity from HVAC action.
        confirmedClimate = mapped
        render()
        // Polled: assign only changes so identical samples don't invalidate readers.
        if serverState != state { serverState = state }
        if reportedAction != state.action { reportedAction = state.action }
        if ambientFahrenheit != state.ambient { ambientFahrenheit = state.ambient }
        if lastError != nil { lastError = nil }
        if availability != .live { availability = .live }
    }

    /// Rebase pending intent over each confirmed response so an earlier response
    /// never flashes over the latest mode or setpoint the person selected.
    private func render() {
        guard var value = confirmedClimate else { return }
        for command in queue {
            switch command {
            case .mode(let mode): value.mode = mode
            case .target(let target): value.target = min(77, max(67, target))
            case .low(let low): value.low = min(value.high - 2, max(67, low))
            case .high(let high): value.high = min(77, max(value.low + 2, high))
            case .shiftRange(let delta):
                let step = min(77 - value.high, max(67 - value.low, delta))
                value.low += step
                value.high += step
            default: break
            }
        }
        if climate != value { climate = value }
    }

    private static func range(around target: Int) -> (Int, Int) {
        let low = min(75, max(67, target - 3))
        return (low, min(77, max(low + 2, target + 3)))
    }

    private func fail(_ error: any Error) {
        Logger(subsystem: "co.worldwidewebb.panel", category: "commands").error("Climate provider request failed")
        let apiError = error as? PanelAPIError
        if lastError != apiError { lastError = apiError }
        let unavailable = LiveAvailability.unavailable(
            panelFailureReason(error, fallback: "Climate is unavailable. Try again."))
        if availability != unavailable { availability = unavailable }
    }
}

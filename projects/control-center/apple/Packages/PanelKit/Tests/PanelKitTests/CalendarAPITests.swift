import Foundation
import Testing

@testable import PanelKit

private actor CalendarStoreStub: CalendarEventStore {
    var access: CalendarAccess
    let grants: Bool
    let revokeAfterRead: Bool
    let values: [CalendarEvent]
    private(set) var requests = 0
    private(set) var reads: [DateInterval] = []

    init(access: CalendarAccess, grants: Bool = true, revokeAfterRead: Bool = false, values: [CalendarEvent] = []) {
        self.access = access
        self.grants = grants
        self.revokeAfterRead = revokeAfterRead
        self.values = values
    }
    func authorization() -> CalendarAccess { access }
    func requestFullAccess() -> Bool {
        requests += 1
        access = grants ? .fullAccess : .denied
        return grants
    }
    func events(in interval: DateInterval) -> [CalendarEvent] {
        reads.append(interval)
        if revokeAfterRead { access = .denied }
        return values
    }
}

private let calendarInterval = DateInterval(start: Date(timeIntervalSince1970: 1_793_343_600), duration: 604800)

@Test func calendarFixturesPreserveDatesAndOccurrenceIdentity() async throws {
    let url = try #require(
        Bundle.module.url(forResource: "events", withExtension: "json", subdirectory: "Fixtures/calendar"))
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let values = try decoder.decode([CalendarEvent].self, from: Data(contentsOf: url))
    #expect(values.count == 7)
    #expect(Set(values.map(\.id)).count == 7)
    #expect(values.filter { $0.id.hasPrefix("fixture_series@") }.count == 2)
    #expect(values.contains { $0.isAllDay && $0.location == nil })
    let store = CalendarStoreStub(access: .fullAccess, values: values)
    let api = CalendarAPI(store: store)
    #expect(try await api.events(in: calendarInterval) == values)
    #expect(await store.reads == [calendarInterval])
    #expect(await store.requests == 0)
}

@Test func calendarPromptsOnlyWhenUndeterminedAndOnlyOnce() async throws {
    let store = CalendarStoreStub(access: .notDetermined)
    let api = CalendarAPI(store: store)
    #expect(await store.requests == 0)
    _ = try await api.events(in: calendarInterval)
    _ = try await api.events(in: calendarInterval)
    #expect(await store.requests == 1)
    #expect(await store.reads.count == 2)
}

@Test(arguments: [CalendarAccess.denied, .restricted, .writeOnly])
func calendarCannotReadWithoutFullAccess(_ access: CalendarAccess) async {
    let store = CalendarStoreStub(access: access)
    await #expect(throws: CalendarAPIError.self) { try await CalendarAPI(store: store).events(in: calendarInterval) }
    #expect(await store.requests == 0)
    #expect(await store.reads.isEmpty)
}

@Test func calendarDeniedPromptAndRevocationFailClosed() async {
    let denied = CalendarStoreStub(access: .notDetermined, grants: false)
    let api = CalendarAPI(store: denied)
    for _ in 0..<2 {
        await #expect(throws: CalendarAPIError.self) { try await api.events(in: calendarInterval) }
    }
    #expect(await denied.requests == 1)
    #expect(await denied.reads.isEmpty)
    let revoked = CalendarStoreStub(access: .fullAccess, revokeAfterRead: true)
    await #expect(throws: CalendarAPIError.self) { try await CalendarAPI(store: revoked).events(in: calendarInterval) }
}

@Test func calendarCancellationDoesNotRequestPermission() async {
    let store = CalendarStoreStub(access: .notDetermined)
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        await #expect(throws: CancellationError.self) {
            try await CalendarAPI(store: store).events(in: calendarInterval)
        }
    }
    await task.value
    #expect(await store.requests == 0)
    #expect(await store.reads.isEmpty)
}

private actor SelectedCalendarStore: CalendarEventStore {
    private(set) var predicates: [Set<String>] = []
    func authorization() -> CalendarAccess { .fullAccess }
    func requestFullAccess() -> Bool { false }
    func calendars() -> [CalendarInfo] {
        ["work", "personal"].map {
            CalendarInfo(id: $0, title: $0, sourceID: "account", sourceTitle: "Account", red: 1, green: 0, blue: 0)
        }
    }
    func events(in interval: DateInterval) -> [CalendarEvent] { [] }
    func events(in interval: DateInterval, calendarIDs: Set<String>) -> [CalendarEvent] {
        predicates.append(calendarIDs)
        return calendarIDs.sorted().map {
            CalendarEvent(id: $0, title: $0, location: nil, start: interval.start, end: interval.end, isAllDay: false)
        }
    }
}

@Test func calendarAPIUsesPersistedSelectionForEventPredicate() async throws {
    let suite = "CalendarAPITests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = SelectedCalendarStore()
    let api = CalendarAPI(store: store, selection: CalendarSelection(suiteName: suite))
    #expect(try await api.events(in: calendarInterval).count == 2)
    await api.setCalendarShown(false, identifier: "work")
    let relaunched = CalendarAPI(store: store, selection: CalendarSelection(suiteName: suite))
    #expect(try await relaunched.events(in: calendarInterval).map(\.id) == ["personal"])
    await relaunched.setCalendarShown(false, identifier: "personal")
    #expect(try await relaunched.events(in: calendarInterval).isEmpty)
    #expect(await store.predicates == [Set(["work", "personal"]), Set(["personal"]), Set<String>()])
    await relaunched.showAllCalendars()
    #expect(try await relaunched.events(in: calendarInterval).count == 2)
}

@Test func eventKitNilColorFallsBackWithoutTrapping() {
    let fallback = EventKitCalendarStore.rgbComponents(for: nil)
    #expect(fallback.red == 0.5)
    #expect(fallback.green == 0.5)
    #expect(fallback.blue == 0.5)
}

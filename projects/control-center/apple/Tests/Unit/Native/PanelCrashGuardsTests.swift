import CoreGraphics
import Foundation
import PanelKit
import XCTest

@testable import Panel

@MainActor final class PanelCrashGuardsTests: XCTestCase {
    func testTapeRingHandlesZeroAndTinyRectsWithoutTrapping() {
        let ring = TapeRing(width: 14, innerRadius: 28)
        for rect in [
            CGRect.zero,
            CGRect(x: 0, y: 0, width: 10, height: 10),
            CGRect(x: 0, y: 0, width: 28, height: 28),
            CGRect(x: 0, y: 0, width: 40, height: 40),
            CGRect(x: 0, y: 0, width: 1366, height: 1024),
        ] {
            let path = ring.path(in: rect)
            XCTAssertFalse(path.boundingRect.origin.x.isNaN)
            XCTAssertFalse(path.boundingRect.origin.y.isNaN)
        }
    }

    func testPanelTimeZoneConcurrentReadsAndWritesDoNotRace() async {
        let original = UserDefaults.standard.string(forKey: PanelTimeZone.storageKey)
        defer { PanelTimeZone.apply(original) }
        let zones = ["America/Los_Angeles", "America/New_York", "Europe/London", "Asia/Tokyo"]
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<8 {
                group.addTask {
                    for step in 0..<100 {
                        if index.isMultiple(of: 2) {
                            PanelTimeZone.apply(zones[(index + step) % zones.count])
                        } else {
                            let current = PanelTimeZone.current
                            XCTAssertFalse(current.identifier.isEmpty)
                        }
                    }
                }
            }
        }
    }

    func testGuestWifiCodeRendersViaSoftwareContextAndHandlesEmptyPayload() {
        XCTAssertNil(GuestWifiCode.render(payload: ""))
        let image = GuestWifiCode.render(payload: "WIFI:T:WPA;S:Guest;P:secret;;")
        XCTAssertNotNil(image)
        XCTAssertGreaterThan(image?.width ?? 0, 0)
    }

    func testLiveClimateBoundedIntClampsNonFiniteAndExtremeDoubles() {
        XCTAssertNil(LiveClimateProvider.boundedInt(.nan))
        XCTAssertNil(LiveClimateProvider.boundedInt(.infinity))
        XCTAssertNil(LiveClimateProvider.boundedInt(-.infinity))
        XCTAssertEqual(LiveClimateProvider.boundedInt(1e20), 1_000_000)
        XCTAssertEqual(LiveClimateProvider.boundedInt(-1e20), -1_000_000)
        XCTAssertEqual(LiveClimateProvider.boundedInt(72.6), 73)
    }

    func testAlarmPerimeterHandlesZeroSizeAndZeroRadiusWithoutNaN() {
        let zero = AlarmPerimeter(size: .zero, cornerRadius: 0)
        XCTAssertTrue(zero.tickDistances(count: 60, cornerFanTicks: 4).isEmpty)
        let sample = zero.sample(at: 10)
        XCTAssertFalse(sample.point.x.isNaN)
        XCTAssertFalse(sample.point.y.isNaN)

        let sharp = AlarmPerimeter(size: CGSize(width: 200, height: 100), cornerRadius: 0)
        let corner = sharp.sample(at: 100)
        XCTAssertFalse(corner.point.x.isNaN)
        XCTAssertFalse(corner.point.y.isNaN)
    }

    func testNotificationCenterReconcileHostSkipsUnchangedDiskWritesAndCapsHistory() {
        final class CountingCache: NotificationHistoryCaching, @unchecked Sendable {
            var writes = 0
            var saved: NotificationHistorySnapshot?
            func load() throws -> NotificationHistorySnapshot? { saved }
            func save(_ snapshot: NotificationHistorySnapshot) throws {
                writes += 1
                saved = snapshot
            }
        }
        let cache = CountingCache()
        let center = Panel.NotificationCenter(cache: cache)
        center.reconcileHost([])
        XCTAssertEqual(cache.writes, 0)
        center.reconcileHost([HostNotice(key: "nas", title: "NAS", body: "Unavailable")])
        let writesAfterAdd = cache.writes
        XCTAssertGreaterThan(writesAfterAdd, 0)
        center.reconcileHost([HostNotice(key: "nas", title: "NAS", body: "Unavailable")])
        XCTAssertEqual(cache.writes, writesAfterAdd)

        for index in 0..<250 {
            center.post(
                sourceModule: "lights", title: "Event \(index)", body: "", deepLink: "module/lights")
        }
        XCTAssertLessThanOrEqual(center.history.count, 201)
    }

    func testLivePhotosProviderPreservesLoadedFramesOnCancellationAndDeduplicatesIDs() async throws {
        actor DuplicatePhotosTransport: PanelTransport {
            var delay = false
            func setDelay(_ value: Bool) { delay = value }
            func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
                if delay {
                    try await Task.sleep(for: .seconds(5))
                }
                let json = """
                    {"groups":[{"groupId":"g1","mode":"photo","capturedAt":1000,"filter":null,"frames":[
                      {"id":"dup","path":"/media/booth-photos/a.jpg","capturedAt":1000,"frameIdx":0,"mimeType":"image/jpeg","filter":null},
                      {"id":"dup","path":"/media/booth-photos/a.jpg","capturedAt":1000,"frameIdx":1,"mimeType":"image/jpeg","filter":null}
                    ]}],"totalCount":2,"totalBytes":10}
                    """
                return (
                    Data(json.utf8),
                    HTTPURLResponse(
                        url: request.url!, statusCode: 200, httpVersion: nil,
                        headerFields: ["Content-Type": "application/json"])!
                )
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let transport = DuplicatePhotosTransport()
        let client = PanelAPIClient(
            configuration: PanelConfiguration(baseURL: URL(string: "https://panel.example")!),
            transport: transport)
        let provider = LivePhotosProvider(api: PhotosAPI(client: client), cache: PhotoCache(directory: directory))
        await provider.refresh()
        XCTAssertEqual(provider.availability, .live)
        XCTAssertEqual(provider.frames.count, 1)
        provider.openBooth()

        await transport.setDelay(true)
        let task = Task { await provider.refresh() }
        try await Task.sleep(for: .milliseconds(20))
        task.cancel()
        await task.value
        XCTAssertEqual(provider.availability, .live)
        XCTAssertEqual(provider.frames.count, 1)
    }
}

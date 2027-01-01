import PanelKit
import SwiftUI
import XCTest

@testable import Panel

@MainActor final class WallTests: XCTestCase {
    func testStackUsesHouseTimeAndDefaultsTo24Hours() throws {
        let date = try XCTUnwrap(
            PanelTimeZone.calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 13, minute: 7)))
        XCTAssertEqual(StackTime.digits(date), [1, 3, 0, 7])
        XCTAssertEqual(StackTime.digits(date, twelve: true), [0, 1, 0, 7])
    }

    func testRoomIdentityAndMasterExclusion() throws {
        let store = MockHomeDataSource()
        var rooms = store.rooms.reversed().map { room in
            var room = room
            room.metadata = .init(
                id: "media_player." + room.name.lowercased().replacingOccurrences(of: " ", with: "_"), title: nil,
                artist: nil)
            return room
        }
        XCTAssertEqual(WallSpeaker.music.map(\.name), ["Desk", "Bathroom", "Bedroom", "Kitchen"])
        XCTAssertEqual(WallSpeaker.music.compactMap { $0.room(in: rooms)?.rawVolume }, [32, 14, 18, 20])
        let mix = WallSpeaker.balance(rooms).adjusted(to: 41)
        XCTAssertEqual(
            Set(mix.keys),
            ["media_player.desk", "media_player.bathroom", "media_player.bedroom", "media_player.kitchen"])
        rooms.removeAll { $0.id == "media_player.bathroom" }
        XCTAssertNil(WallSpeaker.bathroom.room(in: rooms))
        XCTAssertEqual(WallSpeaker.bedroom.room(in: rooms)?.id, "media_player.bedroom")
        XCTAssertEqual(WallSpeaker.tv.room(in: rooms)?.id, "media_player.living_room")
        let bathroom = try XCTUnwrap(WallSpeaker.bathroom.room(in: store.rooms))
        store.send(.rawVolume(bathroom.id, 42))
        store.send(.mute(bathroom.id))
        XCTAssertEqual(WallSpeaker.bathroom.room(in: store.rooms)?.rawVolume, 42)
        XCTAssertTrue(WallSpeaker.bathroom.room(in: store.rooms)?.muted == true)
        XCTAssertEqual(WallSpeaker.bedroom.room(in: store.rooms)?.rawVolume, 18)
        XCTAssertEqual(WallSpeaker.bedroom.room(in: store.rooms)?.muted, false)
        XCTAssertEqual(store.lamps.brightness, 65)
    }

    func testRoomReadoutFollowsPowerBeforeAcknowledgement() throws {
        var state = LampState()
        let lamp = try JSONDecoder().decode(
            PanelLamp.self,
            from: Data(#"{"id":"mirror","available":true,"on":true,"brightness":42,"color":{"kelvin":4000}}"#.utf8))
        state.readings[lamp.id] = lamp
        let bedroom = WallRoom(lamps: state, room: .bedroom)
        XCTAssertEqual(bedroom.level, 42)
        XCTAssertEqual(bedroom.kelvin, 4000)
        XCTAssertEqual(bedroom.tone, "4000 K")
        XCTAssertEqual(WallRoom(lamps: state, room: .livingRoom).active.count, 0)
        state.on[2] = false
        let off = WallRoom(lamps: state, room: .bedroom)
        XCTAssertEqual(off.tone, "Off")
        XCTAssertEqual(off.level, 0)
        XCTAssertNil(off.kelvin)
    }

    func testForecastUsesHouseDateAcrossYearBoundary() throws {
        let date = try XCTUnwrap(
            PanelTimeZone.calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59)))
        XCTAssertEqual(WallGlance.key(date, offset: 0), "2026-12-31")
        XCTAssertEqual(WallGlance.key(date, offset: 1), "2027-01-01")
    }

    func testReturnFromAlarmResetsDetail() {
        let navigation = PanelNavigation()
        navigation.openNativeAlarms()
        navigation.returnHome()
        XCTAssertTrue(navigation.showingHome)
        XCTAssertFalse(navigation.detail)
    }
}

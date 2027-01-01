import PanelKit
import SwiftUI
import XCTest

@testable import Panel

@MainActor final class WallTests: XCTestCase {
    func testTemperatureStepsRespectTheModeAndLimits() throws {
        let store = MockHomeDataSource()
        XCTAssertNil(store.climate.temperatureStep(2))
        var invalid = store.climate
        invalid.target = .max
        XCTAssertNil(invalid.temperatureStep(1))
        store.send(try XCTUnwrap(store.climate.temperatureStep(1)))
        XCTAssertEqual(store.climate.target, 71)
        store.send(.mode(.heat))
        store.send(try XCTUnwrap(store.climate.temperatureStep(-1)))
        XCTAssertEqual(store.climate.target, 70)
        store.send(.target(67))
        XCTAssertNil(store.climate.temperatureStep(-1))
        store.send(.target(77))
        XCTAssertNil(store.climate.temperatureStep(1))
        store.send(.mode(.heatCool))
        store.send(try XCTUnwrap(store.climate.temperatureStep(-1)))
        XCTAssertEqual(store.climate.low, 67)
        XCTAssertEqual(store.climate.high, 73)
        XCTAssertNil(store.climate.temperatureStep(-1))
        store.send(.mode(.off))
        XCTAssertNil(store.climate.temperatureStep(1))
        XCTAssertNil(store.climate.temperatureStep(-1))
    }

    func testRelativeDragStartsFromCurrentLevelAndReversesAtLimits() {
        var track = RelativeLevel(65)
        XCTAssertEqual(track.sample(0, length: 200), 65)
        XCTAssertEqual(track.sample(20, length: 200), 75)
        XCTAssertEqual(track.sample(110, length: 200), 100)
        XCTAssertEqual(track.sample(100, length: 200), 95)
        XCTAssertEqual(track.sample(-120, length: 200), 0)
        XCTAssertEqual(track.sample(-100, length: 200), 10)
        var dial = RelativeLevel(2700, range: 2000...6500, step: 50)
        XCTAssertEqual(dial.sample(20, length: 200), 3150)
        XCTAssertEqual(dial.sample(-100, length: 200), 2000)
    }

    func testRelativeMasterVolumePreservesTVAndDeviceOrder() throws {
        let store = MockHomeDataSource()
        let mix = WallSpeaker.balance(store.rooms)
        var track = RelativeLevel(SonosVolumeBalance.average(Array(mix.levels.values)))
        let value = track.sample(20, length: 200)
        XCTAssertEqual(value, 31)
        let tv = WallSpeaker.tv.room(in: store.rooms)?.rawVolume
        store.send(.roomVolumes(mix.adjusted(to: value)))
        XCTAssertEqual(WallSpeaker.tv.room(in: store.rooms)?.rawVolume, tv)
        XCTAssertEqual(WallSpeaker.balance(store.rooms).levels, mix.adjusted(to: value))
    }

    func testActiveSceneRequiresAllLampsToMatch() throws {
        var lamps = MockHomeDataSource().lamps
        lamps.on = Array(repeating: true, count: LampState.ids.count)
        for id in LampState.ids {
            let data = Data(#"{"id":"\#(id)","available":true,"on":true,"brightness":85,"color":{"kelvin":3900}}"#.utf8)
            lamps.readings[id] = try JSONDecoder().decode(PanelLamp.self, from: data)
        }
        XCTAssertEqual(WallScenes.activeName(in: lamps), "Read")
        lamps.on[0] = false
        XCTAssertNil(WallScenes.activeName(in: lamps))
    }

    func testRestoreTargetsOnlyPreviouslyLitDevices() throws {
        let store = MockHomeDataSource()
        var state = store.lamps
        state.on = [false, false, true, false, false, false, true, false]
        state.ceiling = true
        state.cabinet = false
        XCTAssertNil(LightMemory(state))
        for id in ["mirror", "desk"] {
            let data = Data(#"{"id":"\#(id)","available":true,"on":true,"brightness":42,"color":{"kelvin":4000}}"#.utf8)
            state.readings[id] = try JSONDecoder().decode(PanelLamp.self, from: data)
        }
        let memory = try XCTUnwrap(LightMemory(state))
        XCTAssertFalse(memory.canResume(state))
        var off = state
        off.on = Array(repeating: false, count: 8)
        off.ceiling = false
        store.send(.setAllLights(false))
        XCTAssertTrue(memory.canResume(off))
        var offline = off
        offline.readings.removeValue(forKey: "desk")
        XCTAssertFalse(memory.canResume(offline))
        XCTAssertEqual(memory.commands.count, 3)
        for command in memory.commands { store.send(command) }
        XCTAssertEqual(store.lamps.on, state.on)
        XCTAssertTrue(store.lamps.ceiling)
        XCTAssertFalse(store.lamps.cabinet)
    }

    func testClockHorizonUsesAvailableHoursOnly() throws {
        let date = try XCTUnwrap(
            PanelTimeZone.calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12, minute: 59)))
        let next = WallClock.sample(780, on: date)
        XCTAssertEqual(StackTime.digits(date), [1, 2, 5, 9])
        XCTAssertEqual(StackTime.digits(next), [0, 1, 0, 0])
        XCTAssertEqual(WallClock.minute(next), 780)
        var weather = WeatherState()
        weather.hours = [HourForecast(id: 0, time: "1pm", temperature: 62, feels: 60, symbol: "sun.max", instant: next)]
        weather.sunrise = WallClock.sample(420, on: date)
        weather.sunset = WallClock.sample(1010, on: date)
        XCTAssertEqual(WallClock.forecast(next, weather: weather), 62)
        XCTAssertNil(WallClock.forecast(date, weather: weather))
        XCTAssertEqual(WallHills.daylight(next, weather: weather), 1)
        XCTAssertEqual(WallHills.daylight(WallClock.sample(1100, on: date), weather: weather), 0)
    }
    func testStackMinuteRollChangesOnlyAffectedDigits() throws {
        let date = try XCTUnwrap(
            PanelTimeZone.calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 15, minute: 41)))
        func changedSlots(after minutes: Int) -> [Int] {
            let start = date.addingTimeInterval(TimeInterval(minutes * 60))
            let before = StackTime.digits(start)
            let after = StackTime.digits(start.addingTimeInterval(60))
            return before.indices.filter { before[$0] != after[$0] }
        }
        XCTAssertEqual(changedSlots(after: 0), [3])  // 03:41 to 03:42
        XCTAssertEqual(changedSlots(after: 8), [2, 3])  // 03:49 to 03:50
        XCTAssertEqual(changedSlots(after: 18), [1, 2, 3])  // 03:59 to 04:00
    }

    func testStackUsesTwelveHourHouseTime() throws {
        for (hour, digits) in [(0, [1, 2]), (12, [1, 2]), (13, [0, 1]), (23, [1, 1])] {
            let date = try XCTUnwrap(
                PanelTimeZone.calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: hour, minute: 7))
            )
            XCTAssertEqual(StackTime.digits(date), digits + [0, 7])
        }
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

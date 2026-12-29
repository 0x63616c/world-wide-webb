import Foundation
import Testing

@testable import PanelKit

@Suite struct SolarClockTests {
    let sunrise = Date(timeIntervalSince1970: 1_800_000_000)
    @Test func changesAtExactSolarBoundaries() {
        let sunset = sunrise.addingTimeInterval(36_000)
        let tomorrow = sunrise.addingTimeInterval(86_400)
        #expect(
            SolarClock.isNight(
                at: sunrise.addingTimeInterval(-1), sunrise: sunrise, sunset: sunset, nextSunrise: tomorrow) == true)
        #expect(SolarClock.isNight(at: sunrise, sunrise: sunrise, sunset: sunset, nextSunrise: tomorrow) == false)
        #expect(
            SolarClock.isNight(
                at: sunset.addingTimeInterval(-1), sunrise: sunrise, sunset: sunset, nextSunrise: tomorrow) == false)
        #expect(SolarClock.isNight(at: sunset, sunrise: sunrise, sunset: sunset, nextSunrise: tomorrow) == true)
        #expect(SolarClock.isNight(at: tomorrow, sunrise: sunrise, sunset: sunset, nextSunrise: tomorrow) == false)
    }
    @Test func rejectsMissingOrReversedSchedule() {
        #expect(SolarClock.isNight(at: sunrise, sunrise: nil, sunset: nil, nextSunrise: nil) == nil)
        #expect(
            SolarClock.isNight(
                at: sunrise, sunrise: sunrise, sunset: sunrise.addingTimeInterval(-1),
                nextSunrise: sunrise.addingTimeInterval(1)) == nil)
    }
    @Test func startupUsesLocalTimeUntilWeatherArrives() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = calendar.date(from: DateComponents(year: 2026, month: 11, day: 6, hour: 12))!
        let night = calendar.date(from: DateComponents(year: 2026, month: 11, day: 6, hour: 23))!
        #expect(
            !SolarClock.appearanceIsNight(
                at: day, sunrise: nil, sunset: nil, nextSunrise: nil, weatherSymbol: nil, calendar: calendar))
        #expect(
            SolarClock.appearanceIsNight(
                at: night, sunrise: nil, sunset: nil, nextSunrise: nil, weatherSymbol: nil, calendar: calendar))
        #expect(
            SolarClock.appearanceIsNight(
                at: day, sunrise: nil, sunset: nil, nextSunrise: nil, weatherSymbol: "moon", calendar: calendar))
        #expect(
            !SolarClock.appearanceIsNight(
                at: sunrise, sunrise: sunrise, sunset: sunrise.addingTimeInterval(36_000),
                nextSunrise: sunrise.addingTimeInterval(86_400), weatherSymbol: "moon", calendar: calendar))
    }
    @Test func acceptsBothProviderTimestampFormats() {
        #expect(SolarClock.timestamp("2026-11-02T16:59:00-08:00") == SolarClock.timestamp("2026-11-03T00:59:00.000Z"))
        #expect(SolarClock.timestamp("2026-12-29T23:31:35.946789Z") != nil)
        #expect(SolarClock.timestamp("2026-12-29T23:31:35Z") != nil)
        #expect(SolarClock.timestamp("invalid") == nil)
    }
    @Test func timestampParsingIsThreadSafeUnderConcurrentLoad() async {
        let samples = [
            "2026-11-02T16:59:00-08:00",
            "2026-11-03T00:59:00.000Z",
            "2026-12-29T23:31:35.946789Z",
            "2026-12-29T23:31:35Z",
            "invalid",
        ]
        await withTaskGroup(of: Int.self) { group in
            for _ in 0..<16 {
                group.addTask {
                    var valid = 0
                    for iteration in 0..<250 {
                        let sample = samples[iteration % samples.count]
                        if SolarClock.timestamp(sample) != nil { valid += 1 }
                    }
                    return valid
                }
            }
            var total = 0
            for await count in group { total += count }
            #expect(total == 16 * 200)
        }
    }
}

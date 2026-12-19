import Foundation
import Testing
@testable import GaugeCore

private let referenceNow = Date(timeIntervalSince1970: 1_766_100_000)

@Test func formatsHoursAndMinutes() {
    let target = referenceNow.addingTimeInterval(2 * 3600 + 20 * 60)
    #expect(ResetFormatter.relative(target, now: referenceNow) == "in 2h 20m")
}

@Test func formatsDaysAndHours() {
    let target = referenceNow.addingTimeInterval(6 * 86_400 + 22 * 3600)
    #expect(ResetFormatter.relative(target, now: referenceNow) == "in 6d 22h")
}

@Test func formatsSubHour() {
    let target = referenceNow.addingTimeInterval(41 * 60)
    #expect(ResetFormatter.relative(target, now: referenceNow) == "in 41m")
}

@Test func rendersNowForPastDate() {
    #expect(ResetFormatter.relative(referenceNow.addingTimeInterval(-10_000), now: referenceNow) == "now")
}

@Test func rendersNowAtExactResetTime() {
    #expect(ResetFormatter.relative(referenceNow, now: referenceNow) == "now")
}

@Test func rendersNowForSubMinuteFutureDate() {
    #expect(ResetFormatter.relative(referenceNow.addingTimeInterval(30), now: referenceNow) == "now")
}

@Test func formatsExactHoursAndExactDaysWithoutZeroRemainder() {
    #expect(ResetFormatter.relative(referenceNow.addingTimeInterval(3 * 3600), now: referenceNow) == "in 3h")
    #expect(ResetFormatter.relative(referenceNow.addingTimeInterval(2 * 86_400), now: referenceNow) == "in 2d")
}

@Test func returnsNilForNilDate() {
    #expect(ResetFormatter.relative(nil, now: referenceNow) == nil)
    #expect(ResetFormatter.absolute(nil) == nil)
}

@Test func absoluteFormatsTimeWhenWithinTwentyFourHours() throws {
    let timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone

    let now = try #require(calendar.date(from: DateComponents(year: 2025, month: 12, day: 18, hour: 22, minute: 50)))
    let reset = try #require(calendar.date(from: DateComponents(year: 2025, month: 12, day: 19, hour: 1, minute: 10)))

    let formatted = ResetFormatter.absolute(
        reset,
        now: now,
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: timeZone
    )
    #expect(formatted == "1:10 AM")
}

@Test func absoluteFormatsMonthAndDayWhenFurtherAway() throws {
    let timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone

    let now = try #require(calendar.date(from: DateComponents(year: 2025, month: 12, day: 19, hour: 14, minute: 0)))
    let reset = try #require(calendar.date(from: DateComponents(year: 2025, month: 12, day: 25, hour: 12, minute: 0)))

    let formatted = ResetFormatter.absolute(
        reset,
        now: now,
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: timeZone
    )
    #expect(formatted == "Dec 25")
}

@Test func absolutePublicSignatureReturnsFormattedString() {
    #expect(ResetFormatter.absolute(Date.now.addingTimeInterval(3600)) != nil)
}

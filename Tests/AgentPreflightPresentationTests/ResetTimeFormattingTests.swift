import Foundation
import Testing

@testable import AgentPreflightPresentation

@Suite("Reset time formatting")
struct ResetTimeFormattingTests {
  private let formatter = PresentationFormatter(
    locale: Locale(identifier: "en_GB"), timeZone: TimeZone(secondsFromGMT: 0)!
  )

  @Test("a same-day reset shows local time and hours plus minutes")
  func sameDayResetShowsTimeAndPreciseDuration() throws {
    let now = try date("2026-09-21T10:00:00Z")
    #expect(
      formatter.resetText(now.addingTimeInterval(8_100), now: now)
        == "Resets today 12:15 · in 2h 15m")
  }

  @Test("tomorrow is based on the calendar date rather than a 24-hour duration")
  func midnightResetIsTomorrow() throws {
    let now = try date("2026-09-21T23:55:00Z")
    #expect(
      formatter.resetText(now.addingTimeInterval(600), now: now)
        == "Resets tomorrow 00:05 · in 10m")
  }

  @Test("distant resets include the date and the remainder after whole days")
  func distantResetIncludesDate() throws {
    let now = try date("2026-09-21T10:00:00Z")
    let text = formatter.resetText(now.addingTimeInterval(180_900), now: now)
    #expect(text.hasPrefix("Resets 23 Sep"))
    #expect(text.hasSuffix("12:15 · in 2d 2h 15m"))
  }

  @Test("the countdown rounds up to minutes without dropping an hour remainder")
  func countdownRoundsUpToMinutes() throws {
    let now = try date("2026-09-21T10:00:00Z")
    #expect(
      formatter.resetText(now.addingTimeInterval(3_601), now: now)
        == "Resets today 11:00 · in 1h 1m")
  }

  @Test("local reset time follows a daylight-saving transition")
  func resetTimeFollowsDaylightSaving() throws {
    let formatter = PresentationFormatter(
      locale: Locale(identifier: "en_GB"),
      timeZone: try #require(TimeZone(identifier: "Europe/Warsaw"))
    )
    let now = try date("2026-10-24T22:30:00Z")
    let reset = try date("2026-10-25T02:30:00Z")
    #expect(formatter.resetText(reset, now: now) == "Resets today 03:30 · in 4h")
  }

  @Test("a reset in another year includes the year")
  func nextYearResetIsUnambiguous() throws {
    let now = try date("2026-12-30T10:00:00Z")
    let reset = try date("2027-01-02T10:00:00Z")
    #expect(formatter.resetText(reset, now: now) == "Resets 2 Jan 2027 10:00 · in 3d")
  }

  @Test("missing and passed resets keep their unknown state")
  func unknownResetDoesNotInventCapacity() throws {
    let now = try date("2026-09-21T10:00:00Z")
    #expect(formatter.resetText(nil, now: now) == "Reset unavailable")
    #expect(formatter.resetText(now, now: now) == "Refresh required")
  }

  private func date(_ value: String) throws -> Date {
    try #require(ISO8601DateFormatter().date(from: value))
  }
}

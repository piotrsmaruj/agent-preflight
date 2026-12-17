import AgentPreflightApplication
import AgentPreflightDomain
import Foundation
import Testing

@testable import AgentPreflightPresentation

@Suite("Pace marker formatting")
struct PaceMarkerFormattingTests {
  private let formatter = PresentationFormatter(
    locale: Locale(identifier: "en_GB"), timeZone: TimeZone(secondsFromGMT: 0)!
  )
  private let now = Date(timeIntervalSince1970: 2_000_000_000)
  private let fiveHours: TimeInterval = 18_000
  private let week: TimeInterval = 604_800

  @Test("in used mode the marker sits at the share of the window that has passed")
  func usedModeMarkerSitsAtElapsedShare() throws {
    let row = try row(duration: fiveHours, resetsIn: 4_500, mode: .used)

    #expect(row.paceMarkerValue == 75)
    #expect(row.paceText == "Now: 3h 45m of 5h · Even pace: 75% used")
  }

  @Test("in remaining mode the marker mirrors the elapsed share like the bar does")
  func remainingModeMarkerMirrorsElapsedShare() throws {
    let row = try row(duration: fiveHours, resetsIn: 4_500, mode: .remaining)

    #expect(row.paceMarkerValue == 25)
    #expect(row.paceText == "Now: 3h 45m of 5h · Even pace: 25% remaining")
  }

  @Test("a window lasting days counts the current day")
  func windowLastingDaysCountsCurrentDay() throws {
    let row = try row(duration: week, resetsIn: 352_800, mode: .used)

    #expect(row.paceText == "Now: day 3 of 7 · Even pace: 42% used")
  }

  @Test("the first minute of a window reads as zero minutes")
  func firstMinuteOfWindowReadsAsZeroMinutes() throws {
    let row = try row(duration: fiveHours, resetsIn: fiveHours - 30, mode: .used)

    #expect(row.paceText == "Now: 0m of 5h · Even pace: 0% used")
  }

  @Test("a window without a known length shows no marker")
  func windowWithoutKnownLengthShowsNoMarker() throws {
    let row = try row(duration: nil, resetsIn: 4_500, mode: .used)

    #expect(row.paceMarkerValue == nil)
    #expect(row.paceText == nil)
  }

  @Test("a window whose reset has passed shows no marker")
  func windowWhoseResetHasPassedShowsNoMarker() throws {
    let row = try row(duration: fiveHours, resetsIn: 0, mode: .used)

    #expect(row.paceMarkerValue == nil)
    #expect(row.paceText == nil)
  }

  @Test("VoiceOver reads the pace after the quota state")
  func voiceOverReadsPaceAfterQuotaState() throws {
    let row = try row(duration: fiveHours, resetsIn: 4_500, mode: .used)

    #expect(row.accessibilityLabel.hasSuffix(", Plenty, Now: 3h 45m of 5h · Even pace: 75% used"))
  }

  private func row(
    duration: TimeInterval?, resetsIn: TimeInterval, mode: QuotaDisplayMode
  ) throws -> QuotaRowModel {
    formatter.row(
      provider: .claudeCode,
      window: QuotaWindow(
        kind: .short,
        remaining: try RemainingPercentage(remaining: 80),
        resetsAt: now.addingTimeInterval(resetsIn),
        duration: duration
      ),
      now: now,
      displayMode: mode
    )
  }
}

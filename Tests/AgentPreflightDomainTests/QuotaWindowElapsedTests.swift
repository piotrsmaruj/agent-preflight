import Foundation
import Testing

@testable import AgentPreflightDomain

@Suite("Quota window elapsed time")
struct QuotaWindowElapsedTests {
  private let reset = Date(timeIntervalSince1970: 2_000_000_000)
  private let week: TimeInterval = 604_800

  @Test("the elapsed fraction is the share of the window that has already passed")
  func elapsedFractionIsShareOfWindowThatHasPassed() throws {
    let window = try weeklyWindow(resetsAt: reset, duration: week)

    #expect(window.elapsedFraction(at: reset.addingTimeInterval(-453_600)) == 0.25)
  }

  @Test("a window without a usable duration has no elapsed fraction")
  func windowWithoutUsableDurationHasNoElapsedFraction() throws {
    let now = reset.addingTimeInterval(-3_600)

    #expect(try weeklyWindow(resetsAt: reset, duration: nil).elapsedFraction(at: now) == nil)
    #expect(try weeklyWindow(resetsAt: reset, duration: 0).elapsedFraction(at: now) == nil)
  }

  @Test("a window without a known reset has no elapsed fraction")
  func windowWithoutKnownResetHasNoElapsedFraction() throws {
    let window = try weeklyWindow(resetsAt: nil, duration: week)

    #expect(window.elapsedFraction(at: reset) == nil)
  }

  @Test("a window whose reset has passed has no elapsed fraction")
  func windowWhoseResetHasPassedHasNoElapsedFraction() throws {
    let window = try weeklyWindow(resetsAt: reset, duration: week)

    #expect(window.elapsedFraction(at: reset) == nil)
  }

  @Test("a reset further away than the window lasts counts as its start")
  func resetFurtherAwayThanWindowCountsAsStart() throws {
    let window = try weeklyWindow(resetsAt: reset, duration: week)

    #expect(window.elapsedFraction(at: reset.addingTimeInterval(-700_000)) == 0)
  }

  @Test("a duration survives a Codable round trip")
  func durationSurvivesCodableRoundTrip() throws {
    let window = try weeklyWindow(resetsAt: reset, duration: week)

    let decoded = try JSONDecoder().decode(
      QuotaWindow.self,
      from: try JSONEncoder().encode(window)
    )

    #expect(decoded == window)
    #expect(decoded.duration == week)
  }

  @Test("a window persisted before durations existed decodes without one")
  func windowPersistedBeforeDurationsExistedDecodesWithoutOne() throws {
    let legacyWindow = Data(#"{"kind":"short","remaining":{"value":40}}"#.utf8)

    let decoded = try JSONDecoder().decode(QuotaWindow.self, from: legacyWindow)

    #expect(decoded.duration == nil)
  }

  private func weeklyWindow(resetsAt: Date?, duration: TimeInterval?) throws -> QuotaWindow {
    QuotaWindow(
      kind: .weekly,
      remaining: try RemainingPercentage(remaining: 50),
      resetsAt: resetsAt,
      duration: duration
    )
  }
}

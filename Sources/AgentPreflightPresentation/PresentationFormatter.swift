import AgentPreflightApplication
import AgentPreflightDomain
import Foundation

/// Turns domain quota values into the exact strings the panel shows.
///
/// Locale and time zone are injectable so dates follow the user while tests stay deterministic.
/// A window keeps its percentage while its reset is in the future or unknown; only a reset
/// that has already passed makes the remaining quota unknowable, because the provider has
/// not yet confirmed the new window.
public struct PresentationFormatter: Sendable {
  private static let secondsPerDay: TimeInterval = 86_400
  private let locale: Locale
  private let timeZone: TimeZone

  public init(locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) {
    self.locale = locale
    self.timeZone = timeZone
  }

  public func providerTitle(_ provider: ProviderIdentifier) -> String {
    provider == .codex ? "Codex" : "Claude Code"
  }

  public func taskSizeTitle(_ size: TaskSize) -> String {
    switch size {
    case .small: "Small"
    case .medium: "Medium"
    case .large: "Large"
    }
  }

  public func taskSizeLabel(_ size: TaskSize) -> String {
    switch size {
    case .small: "S"
    case .medium: "M"
    case .large: "L"
    }
  }

  public func taskSizeExample(_ size: TaskSize) -> String {
    switch size {
    case .small: "Small fix"
    case .medium: "Feature + tests"
    case .large: "Larger refactor"
    }
  }

  public func capacityText(_ assessment: ProviderAssessment?) -> String? {
    guard let assessment else { return nil }
    guard let size = assessment.largestEligibleTaskSize else {
      return "No task size meets thresholds"
    }
    return "Largest eligible task: \(taskSizeLabel(size))"
  }

  /// Renders one window; `weeklyTitle` lets a card that also shows a model-scoped week say which
  /// weekly window this row is, without the formatter knowing the rest of the card. `displayMode`
  /// chooses which half of the window the reader sees, and never changes the textual state, which
  /// always warns about the quota that is left.
  public func row(
    provider: ProviderIdentifier,
    window: QuotaWindow,
    now: Date,
    weeklyTitle: String = "Weekly",
    displayMode: QuotaDisplayMode = .remaining,
    isLimiting: Bool = false
  ) -> QuotaRowModel {
    let remainingPercent = Int(window.remaining.value.rounded())
    let isExpired = isExpired(window.resetsAt, now: now)
    let windowTitle = title(window, weeklyTitle: weeklyTitle)
    let percentageText = percentageText(
      remainingPercent: remainingPercent,
      displayMode: displayMode,
      isExpired: isExpired
    )
    let reset = resetText(window.resetsAt, now: now)
    let state = stateText(percent: remainingPercent, reset: window.resetsAt, now: now)
    let pace = pace(window, now: now, displayMode: displayMode)
    return QuotaRowModel(
      kind: window.kind,
      title: windowTitle,
      percentageValue: isExpired ? nil : percentageValue(window.remaining.value, mode: displayMode),
      percentageText: percentageText,
      resetText: reset,
      stateText: state,
      accessibilityLabel:
        "\(providerTitle(provider)), \(windowTitle), \(percentageText), \(reset), \(state)"
        + (pace.map { ", \($0.text)" } ?? "")
        + (isLimiting ? ", Limiting window for the selected task size" : ""),
      isLimiting: isLimiting,
      paceMarkerValue: pace?.markerValue,
      paceText: pace?.text
    )
  }

  /// Where the bar would end had the quota been used at an even pace since the window started,
  /// on the scale of the selected display mode, and the same position in words. Nil when the
  /// window cannot be placed in time.
  private func pace(
    _ window: QuotaWindow, now: Date, displayMode: QuotaDisplayMode
  ) -> (markerValue: Double, text: String)? {
    guard let fraction = window.elapsedFraction(at: now),
      let elapsed = window.elapsedTime(at: now),
      let duration = window.duration
    else { return nil }
    let evenPaceUsed = fraction * 100
    let evenPaceUsedPercent = Int(evenPaceUsed.rounded())
    let evenPaceText =
      displayMode == .remaining
      ? "\(100 - evenPaceUsedPercent)% remaining" : "\(evenPaceUsedPercent)% used"
    return (
      percentageValue(100 - evenPaceUsed, mode: displayMode),
      "Now: \(elapsedText(elapsed, of: duration)) · Even pace: \(evenPaceText)"
    )
  }

  /// A window lasting days counts the current day, as in "day 3 of 7"; a shorter one counts the
  /// whole minutes that have passed.
  private func elapsedText(_ elapsed: TimeInterval, of duration: TimeInterval) -> String {
    guard duration >= Self.secondsPerDay else {
      return "\(compactDuration(minutes: Int(elapsed / 60))) of \(durationText(duration))"
    }
    let totalDays = Int((duration / Self.secondsPerDay).rounded())
    let currentDay = min(totalDays, Int(elapsed / Self.secondsPerDay) + 1)
    return "day \(currentDay) of \(totalDays)"
  }

  public func resetText(_ reset: Date?, now: Date) -> String {
    guard let reset else { return "Reset unavailable" }
    let seconds = reset.timeIntervalSince(now)
    guard seconds > 0 else { return "Refresh required" }
    let time = localizedDate(reset, template: "jm")
    return "Resets \(resetDay(reset, now: now)) \(time) · in \(durationText(seconds))"
  }

  private func resetDay(_ reset: Date, now: Date) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    if calendar.isDate(reset, inSameDayAs: now) { return "today" }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
      calendar.isDate(reset, inSameDayAs: tomorrow)
    {
      return "tomorrow"
    }
    let sameYear = calendar.component(.year, from: reset) == calendar.component(.year, from: now)
    return localizedDate(reset, template: sameYear ? "MMM d" : "MMM d yyyy")
  }

  private func localizedDate(_ date: Date, template: String) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    formatter.timeZone = timeZone
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.setLocalizedDateFormatFromTemplate(template)
    return formatter.string(from: date)
  }

  /// Rounds up to whole minutes, so a countdown never reads as already over.
  private func durationText(_ seconds: TimeInterval) -> String {
    compactDuration(minutes: max(1, Int(ceil(seconds / 60))))
  }

  private func compactDuration(minutes: Int) -> String {
    let components = [(minutes / 1_440, "d"), (minutes % 1_440 / 60, "h"), (minutes % 60, "m")]
    let text = components.filter { $0.0 > 0 }.map { "\($0.0)\($0.1)" }.joined(separator: " ")
    return text.isEmpty ? "0m" : text
  }

  public func refreshAvailabilityText(_ availableAt: Date, now: Date) -> String? {
    let seconds = availableAt.timeIntervalSince(now)
    guard seconds > 0 else { return nil }
    if seconds < 60 { return "Refresh available in \(Int(ceil(seconds)))s" }
    return "Refresh available in \(Int(ceil(seconds / 60)))m"
  }

  public func ageText(_ fetchedAt: Date, now: Date) -> String {
    let seconds = max(0, now.timeIntervalSince(fetchedAt))
    if seconds < 60 { return "Updated just now" }
    if seconds < 3_600 { return "Updated \(Int(seconds / 60))m ago" }
    return "Updated \(Int(seconds / 3_600))h ago"
  }

  public func failureLabel(_ failure: ConstraintFailure) -> String {
    "\(providerTitle(failure.provider)) \(windowLabel(failure))"
  }

  /// The used percentage is derived from the already rounded remaining one, so the two display
  /// modes always add up to 100 instead of disagreeing on a window sitting on a half percent.
  private func percentageText(
    remainingPercent: Int,
    displayMode: QuotaDisplayMode,
    isExpired: Bool
  ) -> String {
    switch (displayMode, isExpired) {
    case (.remaining, true): "Remaining unknown"
    case (.used, true): "Usage unknown"
    case (.remaining, false): "\(remainingPercent)% remaining"
    case (.used, false): "\(100 - remainingPercent)% used"
    }
  }

  private func percentageValue(_ remaining: Double, mode: QuotaDisplayMode) -> Double {
    mode == .remaining ? remaining : 100 - remaining
  }

  private func title(_ window: QuotaWindow, weeklyTitle: String) -> String {
    switch window.kind {
    case .short: "Short window"
    case .weekly: weeklyTitle
    case .modelWeekly: "Weekly · \(window.scopeLabel ?? "model")"
    }
  }

  private func windowLabel(_ failure: ConstraintFailure) -> String {
    switch failure.window {
    case .short: "short"
    case .weekly: "weekly"
    case .modelWeekly: "weekly (\(failure.scopeLabel ?? "model"))"
    }
  }

  private func stateText(percent: Int, reset: Date?, now: Date) -> String {
    guard !isExpired(reset, now: now) else { return "Unknown" }
    switch percent {
    case 60...100: return "Plenty"
    case 30..<60: return "Available"
    case 1..<30: return "Low"
    default: return "Exhausted"
    }
  }

  private func isExpired(_ reset: Date?, now: Date) -> Bool {
    guard let reset else { return false }
    return reset <= now
  }
}

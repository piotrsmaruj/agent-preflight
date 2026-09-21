import AgentPreflightDomain
import Foundation

/// Explains the engine's actual limiting constraints, without recalculating its decision in UI.
public struct RecommendationFormatter: Sendable {
  private let formatter: PresentationFormatter

  public init(formatter: PresentationFormatter = .init()) { self.formatter = formatter }

  public func model(
    for value: Recommendation, taskSize: TaskSize, policy: TaskSizePolicy, now: Date
  ) -> RecommendationModel {
    switch value.decision {
    case .provider(let provider):
      return recommended(value, provider: provider, taskSize: taskSize)
    case .neutral:
      return neutral(value, taskSize: taskSize, policy: policy)
    case .noSafeChoice:
      return insufficient(value, taskSize: taskSize, now: now)
    case .unavailable:
      if let assessment = value.assessments.first {
        return singleProvider(value, assessment: assessment, taskSize: taskSize)
      }
      return RecommendationModel(
        title: "Recommendation unavailable",
        summary: "Refresh to assess a provider or compare both.",
        detail: "Each assessment needs fresh short-window and weekly data with known reset times. "
          + "Comparing providers requires usable data from both.",
        tone: .unavailable
      )
    }
  }

  private func singleProvider(
    _ value: Recommendation, assessment: ProviderAssessment, taskSize: TaskSize
  ) -> RecommendationModel {
    let provider = formatter.providerTitle(assessment.provider)
    let missing = ProviderIdentifier.allCases.filter { $0 != assessment.provider }
      .map { formatter.providerTitle($0) }.joined(separator: ", ")
    let meetsThresholds = assessment.margin >= 1
    return RecommendationModel(
      title:
        "\(provider) \(meetsThresholds ? "meets" : "is below") \(sizeLabel(taskSize)) thresholds",
      summary: "Comparison unavailable: \(missing) needs fresh, complete data.",
      detail: "Comparison unavailable: \(missing) needs fresh, complete quota data.\n"
        + limitingConstraints(value),
      tone: meetsThresholds ? .informational : .warning
    )
  }

  private func recommended(
    _ value: Recommendation, provider: ProviderIdentifier, taskSize: TaskSize
  ) -> RecommendationModel {
    let reason =
      value.reason == .onlySafe(provider)
      ? "Only this provider meets the \(sizeLabel(taskSize)) reserves."
      : "Larger minimum quota margin for \(sizeLabel(taskSize))."
    return RecommendationModel(
      title: "Safer choice: \(formatter.providerTitle(provider))",
      summary: value.reason == .onlySafe(provider)
        ? "Only \(formatter.providerTitle(provider)) meets the \(sizeLabel(taskSize)) thresholds."
        : "More quota headroom for task \(sizeLabel(taskSize)).",
      detail: "\(reason)\n\(limitingConstraints(value))",
      tone: .positive
    )
  }

  private func neutral(
    _ value: Recommendation, taskSize: TaskSize, policy: TaskSizePolicy
  ) -> RecommendationModel {
    let margins = value.assessments.map(\.margin)
    let explanation =
      margins.first == margins.last
      ? "Equal minimum quota margins."
      : "Margin difference below \(String(format: "%.2f", policy.neutralTolerance))."
    return RecommendationModel(
      title: "Both look safe",
      summary: "Both meet the \(sizeLabel(taskSize)) thresholds with similar headroom.",
      detail:
        "Both meet the \(sizeLabel(taskSize)) reserves. \(explanation)\n\(limitingConstraints(value))",
      tone: .neutral
    )
  }

  private func insufficient(
    _ value: Recommendation, taskSize: TaskSize, now: Date
  ) -> RecommendationModel {
    let failures = value.failures.map {
      "\(formatter.failureLabel($0)): \(percentage($0.remaining)) left / \(percentage($0.required)) required"
    }.joined(separator: "; ")
    let reset =
      value.nearestRelevantReset.map {
        formatter.resetText($0, now: now).lowercased()
      } ?? "reset time unavailable"
    return RecommendationModel(
      title: "No safe choice",
      summary:
        "Neither provider meets the \(sizeLabel(taskSize)) thresholds. Check the eligible sizes below.",
      detail: "Below \(sizeLabel(taskSize)) reserve: \(failures); \(reset).",
      tone: .warning
    )
  }

  private func limitingConstraints(_ value: Recommendation) -> String {
    value.assessments.map {
      let window = windowLabel($0.limitingWindow)
      return "\(formatter.providerTitle($0.provider)) \(window): "
        + "\(percentage($0.limitingWindow.remaining.value)) left / \(percentage($0.requiredRemaining)) required."
    }.joined(separator: "\n")
  }

  private func windowLabel(_ window: QuotaWindow) -> String {
    switch window.kind {
    case .short: "short"
    case .weekly: "weekly"
    case .modelWeekly: "weekly (\(window.scopeLabel ?? "model"))"
    }
  }

  private func percentage(_ value: Double) -> String {
    "\(String(format: "%g", locale: Locale(identifier: "en_US_POSIX"), value))%"
  }

  private func sizeLabel(_ size: TaskSize) -> String {
    formatter.taskSizeLabel(size)
  }
}

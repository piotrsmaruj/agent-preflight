import Foundation

/// Picks the provider that keeps the largest reserve above the task-size policy.
///
/// A provider is safe when every quota window still holds at least the reserve the policy
/// requires for the task size. Between two safe providers the winner is the one with the
/// larger minimum ratio of remaining quota to required reserve; margins closer together
/// than the policy tolerance are reported as neutral.
public struct RecommendationEngine: Sendable {
  private let policy: TaskSizePolicy

  public init(policy: TaskSizePolicy = .default) {
    self.policy = policy
  }

  public func recommend(
    taskSize: TaskSize,
    snapshots: [ProviderIdentifier: QuotaSnapshot],
    staleProviders: Set<ProviderIdentifier>,
    now: Date
  ) -> Recommendation {
    let available = ProviderIdentifier.allCases.compactMap { provider -> Assessment? in
      guard !staleProviders.contains(provider) else { return nil }
      return assess(provider, snapshots: snapshots, taskSize: taskSize, now: now)
    }
    guard available.count == ProviderIdentifier.allCases.count else {
      return unavailable(assessments: available)
    }
    return decide(available[0], available[1])
  }

  private func assess(
    _ provider: ProviderIdentifier,
    snapshots: [ProviderIdentifier: QuotaSnapshot],
    taskSize: TaskSize,
    now: Date
  ) -> Assessment? {
    guard let snapshot = snapshots[provider],
      let short = snapshot.window(.short, validAt: now),
      let allModelsWeekly = snapshot.window(.weekly, validAt: now),
      let weekly = bindingWeekly(in: snapshot, allModels: allModelsWeekly, now: now),
      let shortReset = short.resetsAt,
      let weeklyReset = weekly.resetsAt
    else { return nil }
    let required = policy.requirement(for: taskSize)
    let failures = [
      failure(provider, window: short, required: required.short, resetsAt: shortReset),
      failure(provider, window: weekly, required: required.weekly, resetsAt: weeklyReset),
    ].compactMap { $0 }
    let shortIsLimiting =
      short.remaining.value / required.short <= weekly.remaining.value / required.weekly
    let summary = ProviderAssessment(
      provider: provider,
      limitingWindow: shortIsLimiting ? short : weekly,
      requiredRemaining: shortIsLimiting ? required.short : required.weekly,
      largestEligibleTaskSize: largestEligibleTaskSize(short: short, weekly: weekly)
    )
    return Assessment(summary: summary, failures: failures)
  }

  /// Checks each size independently: custom reserves need not increase from S through L.
  private func largestEligibleTaskSize(short: QuotaWindow, weekly: QuotaWindow) -> TaskSize? {
    TaskSize.allCases.reversed().first { size in
      let required = policy.requirement(for: size)
      return short.remaining.value >= required.short && weekly.remaining.value >= required.weekly
    }
  }

  /// Returns the weekly window the task must fit into: the more constraining of the all-models
  /// week and a model-scoped week, or nil when a reported scoped week is unknown or expired.
  ///
  /// A present but unusable scoped week is as disqualifying as a missing required window, because
  /// the provider may already meter the task against a limit the app cannot see.
  private func bindingWeekly(
    in snapshot: QuotaSnapshot,
    allModels: QuotaWindow,
    now: Date
  ) -> QuotaWindow? {
    guard snapshot.windows[.modelWeekly] != nil else { return allModels }
    guard let scoped = snapshot.window(.modelWeekly, validAt: now) else { return nil }
    return scoped.remaining.value < allModels.remaining.value ? scoped : allModels
  }

  private func failure(
    _ provider: ProviderIdentifier,
    window: QuotaWindow,
    required: Double,
    resetsAt: Date
  ) -> ConstraintFailure? {
    guard window.remaining.value < required else { return nil }
    return ConstraintFailure(
      provider: provider,
      window: window.kind,
      remaining: window.remaining.value,
      required: required,
      resetsAt: resetsAt,
      scopeLabel: window.scopeLabel
    )
  }

  private func decide(_ first: Assessment, _ second: Assessment) -> Recommendation {
    let outcome = select(first, second)
    let failures = outcome.decision == .noSafeChoice ? first.failures + second.failures : []
    return Recommendation(
      decision: outcome.decision,
      reason: outcome.reason,
      failures: failures,
      nearestRelevantReset: failures.map(\.resetsAt).min(),
      assessments: [first.summary, second.summary]
    )
  }

  private func select(_ first: Assessment, _ second: Assessment)
    -> (decision: RecommendationDecision, reason: RecommendationReason)
  {
    if first.isSafe != second.isSafe {
      let winner = first.isSafe ? first.provider : second.provider
      return (.provider(winner), .onlySafe(winner))
    }
    guard first.isSafe else { return (.noSafeChoice, .insufficientQuota) }
    if first.margin == second.margin || abs(first.margin - second.margin) < policy.neutralTolerance
    {
      return (.neutral, .marginsWithinTolerance)
    }
    let winner = first.margin > second.margin ? first.provider : second.provider
    return (.provider(winner), .largerMargin(winner))
  }

  private func unavailable(assessments: [Assessment]) -> Recommendation {
    let failures = assessments.flatMap(\.failures)
    return Recommendation(
      decision: .unavailable,
      reason: .incompleteOrStaleData,
      failures: failures,
      nearestRelevantReset: failures.map(\.resetsAt).min(),
      assessments: assessments.map(\.summary)
    )
  }

  private struct Assessment {
    let summary: ProviderAssessment
    let failures: [ConstraintFailure]

    var provider: ProviderIdentifier { summary.provider }
    var margin: Double { summary.margin }
    var isSafe: Bool { failures.isEmpty }
  }
}

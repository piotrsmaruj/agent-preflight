import Foundation

public enum RecommendationDecision: Equatable, Sendable {
  case provider(ProviderIdentifier)
  case neutral
  case noSafeChoice
  /// A comparison is unavailable; `assessments` may still describe one usable provider.
  case unavailable
}

public enum RecommendationReason: Equatable, Sendable {
  case onlySafe(ProviderIdentifier)
  case largerMargin(ProviderIdentifier)
  case marginsWithinTolerance
  case insufficientQuota
  case incompleteOrStaleData
}

public struct ConstraintFailure: Equatable, Sendable {
  public let provider: ProviderIdentifier
  public let window: QuotaWindowKind
  public let remaining: Double
  public let required: Double
  public let resetsAt: Date
  public let scopeLabel: String?
}

/// The constraint with the smallest remaining-to-required ratio for one provider.
public struct ProviderAssessment: Equatable, Sendable {
  public let provider: ProviderIdentifier
  public let limitingWindow: QuotaWindow
  public let requiredRemaining: Double
  /// Largest configured size whose thresholds this provider currently meets; nil if none fits.
  public let largestEligibleTaskSize: TaskSize?

  public var margin: Double { limitingWindow.remaining.value / requiredRemaining }
}

public struct Recommendation: Equatable, Sendable {
  public let decision: RecommendationDecision
  public let reason: RecommendationReason
  public let failures: [ConstraintFailure]
  public let nearestRelevantReset: Date?
  public let assessments: [ProviderAssessment]

  public init(
    decision: RecommendationDecision,
    reason: RecommendationReason,
    failures: [ConstraintFailure],
    nearestRelevantReset: Date?,
    assessments: [ProviderAssessment] = []
  ) {
    self.decision = decision
    self.reason = reason
    self.failures = failures
    self.nearestRelevantReset = nearestRelevantReset
    self.assessments = assessments
  }
}

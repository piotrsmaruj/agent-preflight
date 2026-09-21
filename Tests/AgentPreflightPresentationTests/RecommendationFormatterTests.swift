import Foundation
import Testing

@testable import AgentPreflightDomain
@testable import AgentPreflightPresentation

@Suite("Recommendation explanations")
struct RecommendationFormatterTests {
  private let now = Date(timeIntervalSince1970: 1_788_505_200)

  @Test("the concise summary explains the choice without quota arithmetic")
  func summaryExplainsChoiceWithoutArithmetic() throws {
    let model = render(try recommendation(codex: (35, 10), claude: (34.99, 90)))
    #expect(model.summary.contains("Only Codex"))
    #expect(model.summary.contains("M thresholds"))
    #expect(!model.summary.contains("%"))
    #expect(model.detail.contains("34.99%"))
  }

  @Test("a single-provider shortfall is a warning with comparison limits visible")
  func singleProviderShortfallIsNotAPositiveRecommendation() throws {
    let value = RecommendationEngine().recommend(
      taskSize: .medium,
      snapshots: [.claudeCode: try snapshot(.claudeCode, remaining: (34.99, 100))],
      staleProviders: [], now: now
    )
    let model = render(value)
    #expect(model.title == "Claude Code is below M thresholds")
    #expect(model.tone == .warning)
    #expect(model.summary.contains("Comparison unavailable"))
    #expect(model.summary.contains("Codex"))
    #expect(model.detail.contains("34.99% left / 35% required"))
  }

  @Test("the explanation follows the limiting ratio rather than the lowest raw percentage")
  func explanationUsesLimitingRatio() throws {
    let value = try recommendation(codex: (80, 12), claude: (70, 20))
    let model = render(value)
    #expect(model.title == "Safer choice: Claude Code")
    #expect(model.detail.contains("Codex weekly: 12% left / 10% required"))
    #expect(model.detail.contains("Claude Code short: 70% left / 35% required"))
  }

  @Test("a scoped weekly bottleneck retains its model name and reserve")
  func explanationNamesScopedWindow() throws {
    let value = try recommendation(codex: (80, 80), claude: (90, 80), scopedRemaining: 12)
    let model = render(value)
    #expect(model.title == "Safer choice: Codex")
    #expect(model.detail.contains("Claude Code weekly (Fable): 12% left / 10% required"))
  }

  @Test("the only safe choice explains the other provider's fractional shortfall")
  func onlySafeExplanationPreservesFractionalShortfall() throws {
    let model = render(try recommendation(codex: (35, 10), claude: (34.99, 90)))
    #expect(model.title == "Safer choice: Codex")
    #expect(model.detail.contains("Codex short: 35% left / 35% required"))
    #expect(model.detail.contains("Claude Code short: 34.99% left / 35% required"))
  }

  @Test("no safe choice shows the remaining and required values of every failed constraint")
  func failuresIncludeTheirActualReserves() throws {
    let model = render(try recommendation(codex: (1, 100), claude: (100, 2)))
    #expect(model.tone == .warning)
    #expect(model.detail.contains("Codex short: 1% left / 35% required"))
    #expect(model.detail.contains("Claude Code weekly: 2% left / 10% required"))
  }

  @Test("an exact tie at zero tolerance is explained as equal margins")
  func zeroToleranceTieHasAnHonestExplanation() throws {
    let policy = try TaskSizePolicy(
      small: TaskSizePolicy.default.small, medium: TaskSizePolicy.default.medium,
      large: TaskSizePolicy.default.large, neutralTolerance: 0
    )
    let value = try recommendation(codex: (80, 80), claude: (80, 80), policy: policy)
    let model = render(value, policy: policy)
    #expect(model.tone == .neutral)
    #expect(model.detail.contains("Equal minimum quota margins"))
    #expect(!model.detail.contains("below 0.00"))
  }

  private func render(_ value: Recommendation, policy: TaskSizePolicy = .default)
    -> RecommendationModel
  {
    RecommendationFormatter().model(for: value, taskSize: .medium, policy: policy, now: now)
  }

  private func recommendation(
    codex: (Double, Double), claude: (Double, Double),
    scopedRemaining: Double? = nil, policy: TaskSizePolicy = .default
  ) throws -> Recommendation {
    RecommendationEngine(policy: policy).recommend(
      taskSize: .medium,
      snapshots: [
        .codex: try snapshot(.codex, remaining: codex),
        .claudeCode: try snapshot(.claudeCode, remaining: claude, scopedRemaining: scopedRemaining),
      ],
      staleProviders: [], now: now
    )
  }

  private func snapshot(
    _ provider: ProviderIdentifier, remaining: (Double, Double), scopedRemaining: Double? = nil
  ) throws -> QuotaSnapshot {
    var windows = [
      QuotaWindow(
        kind: .short, remaining: try .init(remaining: remaining.0),
        resetsAt: now.addingTimeInterval(3_600)),
      QuotaWindow(
        kind: .weekly, remaining: try .init(remaining: remaining.1),
        resetsAt: now.addingTimeInterval(86_400)),
    ]
    if let scopedRemaining {
      windows.append(
        QuotaWindow(
          kind: .modelWeekly, remaining: try .init(remaining: scopedRemaining),
          resetsAt: now.addingTimeInterval(86_400), scopeLabel: "Fable"
        ))
    }
    return try QuotaSnapshot(provider: provider, windows: windows, fetchedAt: now)
  }
}

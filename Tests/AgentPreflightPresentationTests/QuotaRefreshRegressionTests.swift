import Foundation
import Testing

@testable import AgentPreflightApplication
@testable import AgentPreflightDomain
@testable import AgentPreflightPresentation

@Suite("Quota refresh regressions")
@MainActor
struct QuotaRefreshRegressionTests {
  private let referenceDate = Date(timeIntervalSince1970: 1_800_000_000)

  @Test("exactly equal margins stay neutral when tolerance is zero")
  func equalMarginsWithZeroTolerance() throws {
    let policy = try TaskSizePolicy(
      small: TaskSizePolicy.default.small,
      medium: TaskSizePolicy.default.medium,
      large: TaskSizePolicy.default.large,
      neutralTolerance: 0
    )
    let snapshots = try Dictionary(
      uniqueKeysWithValues: ProviderIdentifier.allCases.map {
        ($0, try snapshot(for: $0))
      })
    let result = RecommendationEngine(policy: policy).recommend(
      taskSize: .medium, snapshots: snapshots, staleProviders: [], now: referenceDate
    )
    #expect(result.decision == .neutral)
  }

  @Test("clock tick expires stale data while the panel remains open")
  func openPanelExpiresStaleData() async throws {
    let clock = MutableRefreshClock(referenceDate)
    let providers = try ProviderIdentifier.allCases.map {
      FixedQuotaProvider(snapshot: try snapshot(for: $0))
    }
    let useCase = RefreshQuotaUseCase(
      providers: providers, cache: EmptyQuotaCache(), clock: clock,
      diagnostics: DiscardingDiagnostics(), configuration: .live
    )
    let model = AppViewModel(refreshUseCase: useCase, clock: clock)
    await model.panelOpened()
    #expect(model.recommendation.title == "Both look safe")
    clock.advance(by: 901)
    model.clockTicked()
    #expect(model.recommendation.title == "Recommendation unavailable")
    #expect(model.providerCards.allSatisfy { $0.freshnessText == "Stale" })
    #expect(model.providerCards.allSatisfy { $0.capacityText == nil })
    #expect(model.providerCards.flatMap(\.rows).allSatisfy { !$0.isLimiting })
  }

  @Test("recommendation explains the limiting remaining and required percentages")
  func explanationIncludesLimitingPercentages() async throws {
    let clock = MutableRefreshClock(referenceDate)
    let providers = try ProviderIdentifier.allCases.map {
      FixedQuotaProvider(snapshot: try snapshot(for: $0))
    }
    let useCase = RefreshQuotaUseCase(
      providers: providers, cache: EmptyQuotaCache(), clock: clock,
      diagnostics: DiscardingDiagnostics(), configuration: .live
    )
    let model = AppViewModel(refreshUseCase: useCase, clock: clock)
    await model.panelOpened()
    #expect(model.recommendation.detail.contains("80%"))
    #expect(model.recommendation.detail.contains("35%"))
    #expect(model.recommendation.detail.contains("short"))
  }

  @Test("a completed provider is visible while the other provider is still waiting")
  func completedProviderIsVisibleBeforeOtherFinishes() async throws {
    let slowProvider = GatedQuotaProvider(snapshot: try snapshot(for: .claudeCode))
    let useCase = RefreshQuotaUseCase(
      providers: [FixedQuotaProvider(snapshot: try snapshot(for: .codex)), slowProvider],
      cache: EmptyQuotaCache(), clock: MutableRefreshClock(referenceDate),
      diagnostics: DiscardingDiagnostics(), configuration: .live
    )
    let model = AppViewModel(refreshUseCase: useCase, clock: MutableRefreshClock(referenceDate))
    let refresh = Task { await model.panelOpened() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(1))
    while model.providerCards.first?.rows.isEmpty == true, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.providerCards.first { $0.provider == .codex }?.rows.count == 2)
    #expect(model.isRefreshing)
    #expect(model.providerCards.first { $0.provider == .codex }?.isRefreshing == false)
    #expect(model.providerCards.first { $0.provider == .claudeCode }?.isRefreshing == true)
    await slowProvider.release()
    await refresh.value
    #expect(model.providerCards.allSatisfy { $0.rows.count == 2 })
  }

  @Test("one card can refresh again while the other remains blocked")
  func completedCardCanRefreshWhileOtherRemainsBlocked() async throws {
    let clock = MutableRefreshClock(referenceDate)
    let codex = CountingQuotaProvider(snapshot: try snapshot(for: .codex))
    let claude = GatedQuotaProvider(snapshot: try snapshot(for: .claudeCode))
    let useCase = RefreshQuotaUseCase(
      providers: [codex, claude], cache: EmptyQuotaCache(), clock: clock,
      diagnostics: DiscardingDiagnostics(), configuration: .live
    )
    let model = AppViewModel(refreshUseCase: useCase, clock: clock)
    let opening = Task { await model.panelOpened() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(1))
    while model.providerCards.first?.rows.isEmpty == true, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.providerCards.first?.canRefresh == false)
    clock.advance(by: 31)
    model.clockTicked()
    #expect(model.providerCards.first?.canRefresh == true)
    #expect(model.canRefreshAnyProvider)
    await model.refresh(provider: .codex)
    #expect(await codex.callCount == 2)
    #expect(model.refreshingProviders == [.claudeCode])
    await claude.release()
    await opening.value
    #expect(!model.isRefreshing)
  }

  @Test("clock ticks respect the injected freshness policy without fetching again")
  func clockTickRespectsConfiguredFreshness() async throws {
    let clock = MutableRefreshClock(referenceDate)
    let providers = try ProviderIdentifier.allCases.map {
      CountingQuotaProvider(snapshot: try snapshot(for: $0))
    }
    let configuration = RefreshConfiguration(providerTimeout: 5, cooldown: 30, staleAfter: 10)
    let useCase = RefreshQuotaUseCase(
      providers: providers, cache: EmptyQuotaCache(), clock: clock,
      diagnostics: DiscardingDiagnostics(), configuration: configuration
    )
    let model = AppViewModel(refreshUseCase: useCase, clock: clock, configuration: configuration)
    await model.panelOpened()
    clock.advance(by: 10)
    model.clockTicked()
    #expect(model.recommendation.tone == .neutral)
    clock.advance(by: 1)
    model.clockTicked()
    #expect(model.recommendation.tone == .unavailable)
    for provider in providers { #expect(await provider.callCount == 1) }
  }

  @Test("reopening during cooldown immediately re-evaluates a passed reset")
  func reopeningDuringCooldownReevaluatesPassedReset() async throws {
    let clock = MutableRefreshClock(referenceDate)
    let providers = try ProviderIdentifier.allCases.map {
      CountingQuotaProvider(snapshot: try snapshot(for: $0, shortResetAfter: 5))
    }
    let useCase = RefreshQuotaUseCase(
      providers: providers, cache: EmptyQuotaCache(), clock: clock,
      diagnostics: DiscardingDiagnostics(), configuration: .live
    )
    let model = AppViewModel(refreshUseCase: useCase, clock: clock)
    await model.panelOpened()
    #expect(model.recommendation.tone == .neutral)
    clock.advance(by: 6)
    await model.panelOpened()
    #expect(model.recommendation.tone == .unavailable)
    #expect(model.providerCards.first?.rows.first?.percentageValue == nil)
    for provider in providers { #expect(await provider.callCount == 1) }
  }

  private func snapshot(
    for provider: ProviderIdentifier, shortResetAfter: TimeInterval = 3_600
  ) throws -> QuotaSnapshot {
    try QuotaSnapshot(
      provider: provider,
      windows: [
        QuotaWindow(
          kind: .short, remaining: .init(remaining: 80),
          resetsAt: referenceDate.addingTimeInterval(shortResetAfter)),
        QuotaWindow(
          kind: .weekly, remaining: .init(remaining: 80),
          resetsAt: referenceDate.addingTimeInterval(86400)),
      ],
      fetchedAt: referenceDate
    )
  }
}

private final class MutableRefreshClock: Clock, @unchecked Sendable {
  private let lock = NSLock()
  private var date: Date
  init(_ date: Date) { self.date = date }
  func now() -> Date { lock.withLock { date } }
  func advance(by seconds: TimeInterval) {
    lock.withLock { date = date.addingTimeInterval(seconds) }
  }
}

private struct FixedQuotaProvider: QuotaProvider {
  let snapshot: QuotaSnapshot
  var identifier: ProviderIdentifier { snapshot.provider }
  func fetchSnapshot() async throws -> QuotaSnapshot { snapshot }
}

private actor EmptyQuotaCache: QuotaCache {
  func load() async throws -> [ProviderIdentifier: QuotaSnapshot] { [:] }
  func save(_ snapshots: [ProviderIdentifier: QuotaSnapshot]) async throws {}
}

private struct DiscardingDiagnostics: DiagnosticsSink {
  func record(_ event: DiagnosticEvent) async {}
}

private actor GatedQuotaProvider: QuotaProvider {
  nonisolated let identifier = ProviderIdentifier.claudeCode
  private let snapshot: QuotaSnapshot
  private var continuation: CheckedContinuation<Void, Never>?
  private var isReleased = false

  init(snapshot: QuotaSnapshot) { self.snapshot = snapshot }

  func fetchSnapshot() async throws -> QuotaSnapshot {
    if !isReleased {
      await withCheckedContinuation { continuation = $0 }
    }
    return snapshot
  }

  func release() {
    isReleased = true
    continuation?.resume()
    continuation = nil
  }
}

private actor CountingQuotaProvider: QuotaProvider {
  nonisolated let identifier: ProviderIdentifier
  private let snapshot: QuotaSnapshot
  private(set) var callCount = 0

  init(snapshot: QuotaSnapshot) {
    self.snapshot = snapshot
    identifier = snapshot.provider
  }

  func fetchSnapshot() async throws -> QuotaSnapshot {
    callCount += 1
    return snapshot
  }
}

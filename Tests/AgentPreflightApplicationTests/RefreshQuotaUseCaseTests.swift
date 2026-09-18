import Foundation
import Testing

@testable import AgentPreflightApplication
@testable import AgentPreflightDomain

@Suite("Refresh quota use case")
struct RefreshQuotaUseCaseTests {
  @Test("providers refresh concurrently and succeed independently")
  func providersRefreshConcurrentlyAndSucceedIndependently() async throws {
    let clock = MutableClock(now: Date(timeIntervalSince1970: 1_788_505_200))
    let probe = ConcurrencyProbe()
    let codex = ProviderStub(
      identifier: .codex,
      result: .success(try snapshot(.codex, at: clock.now())),
      probe: probe
    )
    let claude = ProviderStub(
      identifier: .claudeCode,
      result: .failure(.unauthorized),
      probe: probe
    )
    let useCase = RefreshQuotaUseCase(
      providers: [codex, claude],
      cache: MemoryCache(),
      clock: clock,
      diagnostics: DiagnosticsSpy(),
      configuration: .live
    )

    let result = await useCase.refresh()

    #expect(result.statuses[.codex]?.freshness == .current)
    #expect(result.statuses[.claudeCode]?.failure == .unauthorized)
    let maximumConcurrentCalls = await probe.maximumConcurrentCalls
    #expect(maximumConcurrentCalls == 2)
  }

  @Test("a second refresh inside the cooldown does not call providers again")
  func secondRefreshWithinCooldownDoesNotCallProvidersAgain() async throws {
    let clock = MutableClock(now: Date(timeIntervalSince1970: 1_788_505_200))
    let provider = ProviderStub(
      identifier: .codex,
      result: .success(try snapshot(.codex, at: clock.now()))
    )
    let useCase = RefreshQuotaUseCase(
      providers: [provider],
      cache: MemoryCache(),
      clock: clock,
      diagnostics: DiagnosticsSpy(),
      configuration: .live
    )

    _ = await useCase.refresh()
    _ = await useCase.refresh()
    let callsInsideCooldown = await provider.callCount
    #expect(callsInsideCooldown == 1)

    clock.advance(by: 31)
    _ = await useCase.refresh()
    let callsAfterCooldown = await provider.callCount
    #expect(callsAfterCooldown == 2)
  }

  @Test("a failed refresh keeps the last snapshot but marks it stale")
  func failedRefreshKeepsLastSnapshotButMarksItStale() async throws {
    let clock = MutableClock(now: Date(timeIntervalSince1970: 1_788_505_200))
    let cached = try snapshot(.claudeCode, at: clock.now().addingTimeInterval(-60))
    let cache = MemoryCache(initial: [.claudeCode: cached])
    let provider = ProviderStub(identifier: .claudeCode, result: .failure(.networkUnavailable))
    let useCase = RefreshQuotaUseCase(
      providers: [provider],
      cache: cache,
      clock: clock,
      diagnostics: DiagnosticsSpy(),
      configuration: .live
    )

    _ = await useCase.current()
    let result = await useCase.refresh()

    #expect(result.statuses[.claudeCode]?.snapshot == cached)
    #expect(result.statuses[.claudeCode]?.freshness == .stale)
    #expect(!result.eligibleSnapshots.keys.contains(.claudeCode))
  }

  @Test("a snapshot older than fifteen minutes is stale")
  func snapshotOlderThanFifteenMinutesIsStale() async throws {
    let clock = MutableClock(now: Date(timeIntervalSince1970: 1_788_505_200))
    let cached = try snapshot(.codex, at: clock.now().addingTimeInterval(-901))
    let useCase = RefreshQuotaUseCase(
      providers: [],
      cache: MemoryCache(initial: [.codex: cached]),
      clock: clock,
      diagnostics: DiagnosticsSpy(),
      configuration: .live
    )

    let result = await useCase.current()

    #expect(result.statuses[.codex]?.freshness == .stale)
  }

  @Test("cache failures emit only typed diagnostics")
  func cacheFailuresEmitOnlyTypedDiagnostics() async throws {
    let diagnostics = DiagnosticsSpy()
    let useCase = RefreshQuotaUseCase(
      providers: [
        ProviderStub(
          identifier: .codex,
          result: .success(try snapshot(.codex, at: Date(timeIntervalSince1970: 1_788_505_200)))
        )
      ],
      cache: FailingCache(),
      clock: MutableClock(now: Date(timeIntervalSince1970: 1_788_505_200)),
      diagnostics: diagnostics,
      configuration: .live
    )

    _ = await useCase.current()
    _ = await useCase.refresh()

    let events = await diagnostics.events
    #expect(events == [.cacheReadFailed, .cacheWriteFailed])
  }

  private func snapshot(_ provider: ProviderIdentifier, at fetchedAt: Date) throws -> QuotaSnapshot
  {
    try QuotaSnapshot(
      provider: provider,
      windows: [
        QuotaWindow(
          kind: .short,
          remaining: .init(remaining: 70),
          resetsAt: fetchedAt.addingTimeInterval(3_600)
        ),
        QuotaWindow(
          kind: .weekly,
          remaining: .init(remaining: 60),
          resetsAt: fetchedAt.addingTimeInterval(86_400)
        ),
      ],
      fetchedAt: fetchedAt
    )
  }
}

private final class MutableClock: Clock, @unchecked Sendable {
  private let lock = NSLock()
  private var current: Date

  init(now: Date) { self.current = now }

  func now() -> Date { lock.withLock { current } }

  func advance(by interval: TimeInterval) { lock.withLock { current.addTimeInterval(interval) } }
}

private actor ProviderStub: QuotaProvider {
  nonisolated let identifier: ProviderIdentifier
  private let result: Result<QuotaSnapshot, ProviderFailure>
  private let probe: ConcurrencyProbe?
  private(set) var callCount = 0

  init(
    identifier: ProviderIdentifier,
    result: Result<QuotaSnapshot, ProviderFailure>,
    probe: ConcurrencyProbe? = nil
  ) {
    self.identifier = identifier
    self.result = result
    self.probe = probe
  }

  func fetchSnapshot() async throws -> QuotaSnapshot {
    callCount += 1
    if let probe { await probe.enter() }
    do { try await Task.sleep(for: .milliseconds(20)) } catch {
      if let probe { await probe.leave() }
      throw error
    }
    if let probe { await probe.leave() }
    return try result.get()
  }
}

private actor MemoryCache: QuotaCache {
  private var snapshots: [ProviderIdentifier: QuotaSnapshot]

  init(initial: [ProviderIdentifier: QuotaSnapshot] = [:]) { snapshots = initial }

  func load() async throws -> [ProviderIdentifier: QuotaSnapshot] { snapshots }

  func save(_ snapshots: [ProviderIdentifier: QuotaSnapshot]) async throws {
    self.snapshots = snapshots
  }
}

private actor FailingCache: QuotaCache {
  private enum Failure: Error { case unavailable }

  func load() async throws -> [ProviderIdentifier: QuotaSnapshot] { throw Failure.unavailable }

  func save(_ snapshots: [ProviderIdentifier: QuotaSnapshot]) async throws {
    throw Failure.unavailable
  }
}

private actor ConcurrencyProbe {
  private var concurrentCalls = 0
  private(set) var maximumConcurrentCalls = 0

  func enter() {
    concurrentCalls += 1
    maximumConcurrentCalls = max(maximumConcurrentCalls, concurrentCalls)
  }

  func leave() { concurrentCalls -= 1 }
}

private actor DiagnosticsSpy: DiagnosticsSink {
  private(set) var events: [DiagnosticEvent] = []

  func record(_ event: DiagnosticEvent) async { events.append(event) }
}

extension RefreshQuotaUseCaseTests {
  @Test("refreshing one provider leaves the other's cooldown untouched")
  func singleProviderRefreshHasIndependentCooldown() async throws {
    let clock = MutableClock(now: Date(timeIntervalSince1970: 1_788_505_200))
    let codex = ProviderStub(
      identifier: .codex, result: .success(try snapshot(.codex, at: clock.now())))
    let claude = ProviderStub(
      identifier: .claudeCode, result: .success(try snapshot(.claudeCode, at: clock.now())))
    let useCase = RefreshQuotaUseCase(
      providers: [codex, claude], cache: MemoryCache(), clock: clock,
      diagnostics: DiagnosticsSpy(), configuration: .live
    )
    let first = await useCase.refresh(provider: .codex)
    #expect(await claude.callCount == 0)
    clock.advance(by: 10)
    let second = await useCase.refresh(provider: .claudeCode)
    #expect(second.snapshot?.provider == .claudeCode)
    #expect(first.nextRefreshAt == clock.now().addingTimeInterval(20))
    #expect(second.nextRefreshAt == clock.now().addingTimeInterval(30))
    _ = await useCase.refresh(provider: .codex)
    #expect(await codex.callCount == 1)
    clock.advance(by: 20)
    _ = await useCase.refresh(provider: .codex)
    _ = await useCase.refresh(provider: .claudeCode)
    #expect(await codex.callCount == 2)
    #expect(await claude.callCount == 1)
  }

  @Test("concurrent callers share one pending provider request and its result")
  func concurrentCallersSharePendingRequest() async throws {
    let clock = MutableClock(now: Date(timeIntervalSince1970: 1_788_505_200))
    let provider = ProviderStub(
      identifier: .codex, result: .success(try snapshot(.codex, at: clock.now())))
    let useCase = RefreshQuotaUseCase(
      providers: [provider], cache: MemoryCache(), clock: clock,
      diagnostics: DiagnosticsSpy(), configuration: .live
    )
    let statuses = await withTaskGroup(of: ProviderStatus.self) { group in
      for _ in 0..<10 { group.addTask { await useCase.refresh(provider: .codex) } }
      var results: [ProviderStatus] = []
      for await result in group { results.append(result) }
      return results
    }
    #expect(statuses.allSatisfy { $0.snapshot?.provider == .codex })
    #expect(await provider.callCount == 1)
  }

  @Test("rate limiting delays only the affected provider until the advertised retry time")
  func retryTimeIsRespectedPerProvider() async throws {
    let clock = MutableClock(now: Date(timeIntervalSince1970: 1_788_505_200))
    let retryAt = clock.now().addingTimeInterval(120)
    let claude = ProviderStub(
      identifier: .claudeCode, result: .failure(.rateLimited(retryAfter: retryAt)))
    let codex = ProviderStub(
      identifier: .codex, result: .success(try snapshot(.codex, at: clock.now())))
    let useCase = RefreshQuotaUseCase(
      providers: [codex, claude], cache: MemoryCache(), clock: clock,
      diagnostics: DiagnosticsSpy(), configuration: .live
    )
    let limited = await useCase.refresh(provider: .claudeCode)
    #expect(limited.nextRefreshAt == retryAt)
    clock.advance(by: 31)
    _ = await useCase.refresh(provider: .claudeCode)
    let healthy = await useCase.refresh(provider: .codex)
    #expect(healthy.snapshot?.provider == .codex)
    #expect(await claude.callCount == 1)
    clock.advance(by: 89)
    _ = await useCase.refresh(provider: .claudeCode)
    #expect(await claude.callCount == 2)
  }

  @Test("concurrent successful refreshes preserve both snapshots in cache")
  func concurrentRefreshesPreserveBothCachedSnapshots() async throws {
    let clock = MutableClock(now: Date(timeIntervalSince1970: 1_788_505_200))
    let cache = MemoryCache()
    let providers = try ProviderIdentifier.allCases.map {
      ProviderStub(identifier: $0, result: .success(try snapshot($0, at: clock.now())))
    }
    let useCase = RefreshQuotaUseCase(
      providers: providers, cache: cache, clock: clock,
      diagnostics: DiagnosticsSpy(), configuration: .live
    )
    _ = await useCase.refresh()
    let persisted = try await cache.load()
    #expect(Set(persisted.keys) == [.codex, .claudeCode])
  }
}

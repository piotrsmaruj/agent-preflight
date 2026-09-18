import AgentPreflightDomain
import Foundation

public protocol RefreshQuotaUseCaseProtocol: Sendable {
  func current() async -> RefreshResult
  func refresh(provider: ProviderIdentifier) async -> ProviderStatus
}

extension RefreshQuotaUseCaseProtocol {
  /// Refreshes both sources concurrently. Interactive clients consume each provider separately.
  public func refresh() async -> RefreshResult {
    await withTaskGroup(of: Void.self) { group in
      for provider in ProviderIdentifier.allCases {
        group.addTask { _ = await self.refresh(provider: provider) }
      }
    }
    return await current()
  }
}

/// Each provider owns its cooldown and in-flight request; a pending Keychain prompt cannot hold
/// another provider's result. Cache loading and writes are shared and serialized across requests.
public actor RefreshQuotaUseCase: RefreshQuotaUseCaseProtocol {
  private let providers: [any QuotaProvider]
  private let cache: any QuotaCache
  private let clock: any Clock
  private let diagnostics: any DiagnosticsSink
  private let configuration: RefreshConfiguration
  private var snapshots: [ProviderIdentifier: QuotaSnapshot] = [:]
  private var failures: [ProviderIdentifier: ProviderFailure] = [:]
  private var lastAttemptAt: [ProviderIdentifier: Date] = [:]
  private var refreshedProviders = Set<ProviderIdentifier>()
  private var inFlight: [ProviderIdentifier: Task<ProviderStatus, Never>] = [:]
  private var cacheLoad: Task<[ProviderIdentifier: QuotaSnapshot], Never>?
  private var cacheWrite: Task<Void, Never>?
  private var didLoadCache = false

  public init(
    providers: [any QuotaProvider],
    cache: any QuotaCache,
    clock: any Clock,
    diagnostics: any DiagnosticsSink,
    configuration: RefreshConfiguration
  ) {
    self.providers = providers
    self.cache = cache
    self.clock = clock
    self.diagnostics = diagnostics
    self.configuration = configuration
  }

  public func current() async -> RefreshResult {
    await loadCacheIfNeeded()
    let now = clock.now()
    let statuses = Dictionary(
      uniqueKeysWithValues: ProviderIdentifier.allCases.map {
        ($0, makeStatus(for: $0, at: now))
      })
    return RefreshResult(statuses: statuses, completedAt: now)
  }

  public func refresh(provider identifier: ProviderIdentifier) async -> ProviderStatus {
    await loadCacheIfNeeded()
    if let pending = inFlight[identifier] { return await pending.value }
    let now = clock.now()
    let status = makeStatus(for: identifier, at: now)
    guard status.canRefresh(at: now),
      let provider = providers.first(where: { $0.identifier == identifier })
    else { return status }
    lastAttemptAt[identifier] = now
    let task = Task { await fetch(provider) }
    inFlight[identifier] = task
    let result = await task.value
    inFlight[identifier] = nil
    return result
  }

  private func fetch(_ provider: any QuotaProvider) async -> ProviderStatus {
    do {
      let snapshot = try await provider.fetchSnapshot()
      guard snapshot.provider == provider.identifier else { throw ProviderFailure.protocolFailure }
      snapshots[provider.identifier] = snapshot
      failures[provider.identifier] = nil
      refreshedProviders.insert(provider.identifier)
      await persistSnapshots()
    } catch {
      let failure = error as? ProviderFailure ?? .protocolFailure
      failures[provider.identifier] = failure
      await diagnostics.record(.providerFailed(provider.identifier, failure))
    }
    return makeStatus(for: provider.identifier, at: clock.now())
  }

  private func loadCacheIfNeeded() async {
    guard !didLoadCache else { return }
    if cacheLoad == nil {
      cacheLoad = Task { [cache, diagnostics] in
        do { return try await cache.load() } catch {
          await diagnostics.record(.cacheReadFailed)
          return [:]
        }
      }
    }
    let loaded = await cacheLoad?.value ?? [:]
    guard !didLoadCache else { return }
    snapshots = loaded
    didLoadCache = true
    cacheLoad = nil
  }

  private func persistSnapshots() async {
    let previous = cacheWrite
    let write = Task { [cache, diagnostics, snapshots] in
      await previous?.value
      do { try await cache.save(snapshots) } catch {
        await diagnostics.record(.cacheWriteFailed)
      }
    }
    cacheWrite = write
    await write.value
  }

  private func makeStatus(for provider: ProviderIdentifier, at now: Date) -> ProviderStatus {
    ProviderStatus(
      provider: provider,
      snapshot: snapshots[provider],
      freshness: refreshedProviders.contains(provider) ? .current : .cached,
      failure: failures[provider],
      nextRefreshAt: nextRefreshDate(for: provider)
    ).evaluated(at: now, staleAfter: configuration.staleAfter)
  }

  private func nextRefreshDate(for provider: ProviderIdentifier) -> Date? {
    let cooldown = lastAttemptAt[provider]?.addingTimeInterval(configuration.cooldown)
    guard case .rateLimited(let retryAfter) = failures[provider], let retryAfter else {
      return cooldown
    }
    return max(cooldown ?? retryAfter, retryAfter)
  }
}

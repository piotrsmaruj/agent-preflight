import AgentPreflightApplication
import AgentPreflightDomain
import Combine
import Foundation

/// Panel state: provider cards, the recommendation for the selected task size, and refresh status.
///
/// Every published value is derived from the latest `RefreshResult` plus the current time, so
/// changing the task size, the display mode, the reserve policy, or ticking the clock re-renders
/// without touching a provider.
@MainActor
public final class AppViewModel: ObservableObject {
  @Published public var selectedTaskSize: TaskSize { didSet { render() } }
  @Published public var quotaDisplayMode: QuotaDisplayMode { didSet { render() } }
  @Published public var taskSizePolicy: TaskSizePolicy { didSet { render() } }
  @Published public private(set) var providerCards: [ProviderCardModel]
  @Published public private(set) var recommendation: RecommendationModel
  @Published public private(set) var refreshingProviders = Set<ProviderIdentifier>()
  @Published public private(set) var canRefreshAnyProvider = true
  public var isRefreshing: Bool { !refreshingProviders.isEmpty }
  @Published public private(set) var isPanelVisible = false
  @Published public private(set) var lastRefreshText = "Not refreshed"

  private let refreshUseCase: any RefreshQuotaUseCaseProtocol
  private let clock: any Clock
  private let formatter: PresentationFormatter
  private let configuration: RefreshConfiguration
  private var latestResult: RefreshResult?

  public init(
    refreshUseCase: any RefreshQuotaUseCaseProtocol,
    clock: any Clock,
    formatter: PresentationFormatter = .init(),
    configuration: RefreshConfiguration = .live,
    selectedTaskSize: TaskSize = .medium,
    quotaDisplayMode: QuotaDisplayMode = .remaining,
    taskSizePolicy: TaskSizePolicy = .default
  ) {
    self.refreshUseCase = refreshUseCase
    self.clock = clock
    self.formatter = formatter
    self.configuration = configuration
    self.selectedTaskSize = selectedTaskSize
    self.quotaDisplayMode = quotaDisplayMode
    self.taskSizePolicy = taskSizePolicy
    self.providerCards = ProviderIdentifier.allCases.map { provider in
      ProviderCardModel(
        provider: provider,
        title: formatter.providerTitle(provider),
        freshnessText: "Loading",
        rows: [],
        recoveryText: nil
      )
    }
    self.recommendation = RecommendationModel(
      title: "Recommendation unavailable",
      detail: "Waiting for fresh quota data.",
      tone: .unavailable
    )
  }

  /// The menu bar panel outlives its closings, so its visibility — not the view's lifetime — is
  /// what refreshes quota on every opening and tells the view when to keep the clock ticking.
  public func panelVisibilityChanged(isVisible: Bool) async {
    isPanelVisible = isVisible
    guard isVisible else { return }
    await panelOpened()
  }

  public func panelOpened() async {
    await loadInitialResult()
    render()
    await refresh()
  }

  /// Publishes each completed card immediately. Selecting one card never refetches its peer.
  public func refresh(provider: ProviderIdentifier? = nil) async {
    await loadInitialResult()
    let candidates = (provider.map { [$0] } ?? ProviderIdentifier.allCases).filter(canRefresh)
    guard !candidates.isEmpty else { return }
    refreshingProviders.formUnion(candidates)
    render()
    let useCase = refreshUseCase
    await withTaskGroup(of: ProviderStatus.self) { group in
      for candidate in candidates {
        group.addTask { await useCase.refresh(provider: candidate) }
      }
      for await status in group { receive(status) }
    }
  }

  private func loadInitialResult() async {
    guard latestResult == nil else { return }
    let cached = await refreshUseCase.current()
    if latestResult == nil { latestResult = cached }
    render()
  }

  private func receive(_ status: ProviderStatus) {
    var statuses = latestResult?.statuses ?? [:]
    statuses[status.provider] = status
    latestResult = RefreshResult(statuses: statuses, completedAt: clock.now())
    refreshingProviders.remove(status.provider)
    render()
  }

  private func canRefresh(_ provider: ProviderIdentifier) -> Bool {
    !refreshingProviders.contains(provider)
      && (latestResult?.statuses[provider]?.canRefresh(at: clock.now()) ?? true)
  }

  public func clockTicked() { render() }

  private func render() {
    guard let latestResult else { return }
    let now = clock.now()
    let result = latestResult.evaluated(at: now, staleAfter: configuration.staleAfter)
    canRefreshAnyProvider = ProviderIdentifier.allCases.contains(where: canRefresh)
    providerCards = ProviderIdentifier.allCases.map { provider in
      makeCard(status: result.statuses[provider], provider: provider, now: now)
    }
    let oldestFetch = result.statuses.values.compactMap { $0.snapshot?.fetchedAt }.min()
    lastRefreshText = oldestFetch.map { formatter.ageText($0, now: now) } ?? "Not refreshed"
    let decision = RecommendationEngine(policy: taskSizePolicy).recommend(
      taskSize: selectedTaskSize,
      snapshots: result.eligibleSnapshots,
      staleProviders: result.staleProviders,
      now: now
    )
    recommendation = RecommendationFormatter(formatter: formatter).model(
      for: decision, taskSize: selectedTaskSize, policy: taskSizePolicy, now: now
    )
  }

  private func makeCard(
    status: ProviderStatus?,
    provider: ProviderIdentifier,
    now: Date
  ) -> ProviderCardModel {
    let windows = status?.snapshot.map { Array($0.windows.values) } ?? []
    return ProviderCardModel(
      provider: provider,
      title: formatter.providerTitle(provider),
      freshnessText: cardFreshnessText(status: status, windows: windows),
      rows: makeRows(windows, provider: provider, now: now),
      recoveryText: status?.failure.map { ErrorCopy.recovery(for: provider, failure: $0) },
      isRefreshing: refreshingProviders.contains(provider),
      canRefresh: canRefresh(provider),
      refreshAvailabilityText: status?.nextRefreshAt.flatMap {
        formatter.refreshAvailabilityText($0, now: now)
      }
    )
  }

  private func makeRows(
    _ windows: [QuotaWindow], provider: ProviderIdentifier, now: Date
  ) -> [QuotaRowModel] {
    let weeklyTitle = weeklyRowTitle(for: windows)
    return windows.sorted { sortIndex($0.kind) < sortIndex($1.kind) }.map {
      formatter.row(
        provider: provider, window: $0, now: now,
        weeklyTitle: weeklyTitle, displayMode: quotaDisplayMode
      )
    }
  }

  /// Names the all-models week only on a card that also shows a model-scoped week, so a provider
  /// with a single weekly window keeps the shorter, unambiguous title.
  private func weeklyRowTitle(for windows: [QuotaWindow]) -> String {
    windows.contains { $0.kind == .modelWeekly } ? "Weekly · all models" : "Weekly"
  }

  private func cardFreshnessText(status: ProviderStatus?, windows: [QuotaWindow]) -> String {
    let base = freshnessText(status?.freshness ?? .unavailable)
    let isComplete = QuotaWindowKind.requiredForRecommendation.allSatisfy {
      status?.snapshot?.windows[$0] != nil
    }
    return windows.isEmpty || isComplete ? base : "\(base) · Incomplete"
  }

  private func freshnessText(_ freshness: SnapshotFreshness) -> String {
    switch freshness {
    case .current: "Current"
    case .cached: "Cached"
    case .stale: "Stale"
    case .unavailable: "Unavailable"
    }
  }

  private func sortIndex(_ kind: QuotaWindowKind) -> Int {
    switch kind {
    case .short: 0
    case .weekly: 1
    case .modelWeekly: 2
    }
  }
}

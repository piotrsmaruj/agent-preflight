import AgentPreflightDomain

/// One quota window rendered for display, with every string already formatted.
///
/// `percentageValue` and `percentageText` carry whichever half of the window the selected display
/// mode shows, so the bar and the number always describe the same quantity. `stateText` stays
/// anchored to the quota that is left, which is what the reader has to act on either way.
///
/// `paceMarkerValue` sits on the same 0–100 scale as `percentageValue` and marks where the bar
/// would end if the quota were used at an even pace; `paceText` says the same in words.
public struct QuotaRowModel: Identifiable, Equatable, Sendable {
  public var id: QuotaWindowKind { kind }
  public let kind: QuotaWindowKind
  public let title: String
  public let percentageValue: Double?
  public let percentageText: String
  public let resetText: String
  public let stateText: String
  public let accessibilityLabel: String
  public let isLimiting: Bool
  public let paceMarkerValue: Double?
  public let paceText: String?

  public init(
    kind: QuotaWindowKind,
    title: String,
    percentageValue: Double?,
    percentageText: String,
    resetText: String,
    stateText: String,
    accessibilityLabel: String,
    isLimiting: Bool = false,
    paceMarkerValue: Double? = nil,
    paceText: String? = nil
  ) {
    self.kind = kind
    self.title = title
    self.percentageValue = percentageValue
    self.percentageText = percentageText
    self.resetText = resetText
    self.stateText = stateText
    self.accessibilityLabel = accessibilityLabel
    self.isLimiting = isLimiting
    self.paceMarkerValue = paceMarkerValue
    self.paceText = paceText
  }
}

/// One provider panel: its quota rows plus, when a fetch failed, the recovery step to take.
public struct ProviderCardModel: Identifiable, Equatable, Sendable {
  public var id: ProviderIdentifier { provider }
  public let provider: ProviderIdentifier
  public let title: String
  public let freshnessText: String
  public let rows: [QuotaRowModel]
  public let recoveryText: String?
  public let isRefreshing: Bool
  public let canRefresh: Bool
  public let refreshAvailabilityText: String?
  public let capacityText: String?

  public init(
    provider: ProviderIdentifier,
    title: String,
    freshnessText: String,
    rows: [QuotaRowModel],
    recoveryText: String?,
    isRefreshing: Bool = false,
    canRefresh: Bool = true,
    refreshAvailabilityText: String? = nil,
    capacityText: String? = nil
  ) {
    self.provider = provider
    self.title = title
    self.freshnessText = freshnessText
    self.rows = rows
    self.recoveryText = recoveryText
    self.isRefreshing = isRefreshing
    self.canRefresh = canRefresh
    self.refreshAvailabilityText = refreshAvailabilityText
    self.capacityText = capacityText
  }
}

public enum RecommendationTone: Equatable, Sendable {
  case positive
  case neutral
  case informational
  case warning
  case unavailable
}

public struct RecommendationModel: Equatable, Sendable {
  public let title: String
  public let summary: String
  public let detail: String
  public let tone: RecommendationTone

  public init(title: String, summary: String = "", detail: String, tone: RecommendationTone) {
    self.title = title
    self.summary = summary
    self.detail = detail
    self.tone = tone
  }
}

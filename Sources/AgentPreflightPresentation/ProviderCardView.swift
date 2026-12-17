import SwiftUI

/// One provider panel rendered from an immutable model; it reads no infrastructure of its own.
public struct ProviderCardView: View {
  private let model: ProviderCardModel
  private let onRefresh: () -> Void

  public init(model: ProviderCardModel, onRefresh: @escaping () -> Void) {
    self.model = model
    self.onRefresh = onRefresh
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text(model.title).font(.subheadline.weight(.semibold))
        Spacer()
        Text(model.isRefreshing ? "Refreshing…" : model.freshnessText)
          .font(.caption)
          .foregroundStyle(.secondary)
        if model.isRefreshing { ProgressView().controlSize(.mini) }
        Button(action: onRefresh) { Image(systemName: "arrow.clockwise") }
          .buttonStyle(.borderless)
          .disabled(!model.canRefresh)
          .accessibilityLabel("Refresh \(model.title) quota")
      }
      if let capacity = model.capacityText {
        Text(capacity)
          .font(.caption.weight(.medium))
          .help("Uses your configured thresholds. It does not predict task cost or completion.")
      }
      if model.rows.isEmpty {
        Label(
          model.isRefreshing ? "Fetching quota…" : "Quota windows unavailable",
          systemImage: "questionmark.circle"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
      } else {
        ForEach(model.rows) { QuotaRowView(model: $0) }
      }
      if !model.isRefreshing, let availability = model.refreshAvailabilityText {
        Text(availability).font(.caption2).foregroundStyle(.secondary)
      }
      if let recovery = model.recoveryText {
        Label(recovery, systemImage: "exclamationmark.triangle")
          .font(.caption)
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(11)
    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
  }
}

/// A single quota window. The whole row is one accessibility element so VoiceOver reads the
/// provider, window, remaining percent, reset, and text state as one sentence.
private struct QuotaRowView: View {
  let model: QuotaRowModel

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(model.title).font(.caption)
        if model.isLimiting {
          Text("Limiting")
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .help("This window sets the quota margin for the selected task size.")
        }
        Spacer()
        Text(model.percentageText)
          .font(.subheadline.weight(.semibold))
          .monospacedDigit()
      }
      if let percentageValue = model.percentageValue {
        QuotaBarView(
          value: percentageValue,
          paceMarkerValue: model.paceMarkerValue,
          paceText: model.paceText,
          tint: tint
        )
      }
      Text(model.resetText)
        .font(.caption2)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      Text(model.stateText)
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(model.accessibilityLabel)
  }

  private var tint: Color {
    switch model.stateText {
    case "Plenty": .green
    case "Available": .blue
    case "Low": .orange
    default: .red
    }
  }
}

/// The quota bar with, when the window's length is known, a tick where the bar would end had the
/// quota been used at an even pace. Hovering the bar names that position.
private struct QuotaBarView: View {
  private static let markerWidth: CGFloat = 2
  private static let markerOverhang: CGFloat = 4

  let value: Double
  let paceMarkerValue: Double?
  let paceText: String?
  let tint: Color

  var body: some View {
    ProgressView(value: value, total: 100)
      .tint(tint)
      .overlay(alignment: .leading) {
        if let paceMarkerValue {
          GeometryReader { proxy in
            Capsule()
              .fill(.primary)
              .frame(
                width: Self.markerWidth,
                height: proxy.size.height + Self.markerOverhang
              )
              .offset(
                x: markerOffset(paceMarkerValue, width: proxy.size.width),
                y: -Self.markerOverhang / 2
              )
          }
        }
      }
      .help(paceText ?? "")
  }

  /// Centres the tick on its position while keeping it inside the bar at either end.
  private func markerOffset(_ markerValue: Double, width: CGFloat) -> CGFloat {
    let centre = width * markerValue / 100 - Self.markerWidth / 2
    return min(max(0, centre), width - Self.markerWidth)
  }
}

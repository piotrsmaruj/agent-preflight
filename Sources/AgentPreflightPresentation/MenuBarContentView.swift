import AgentPreflightDomain
import SwiftUI

/// The popover: limits first, then the task size, then the recommendation derived from them.
public struct MenuBarContentView: View {
  private static let clockTickSeconds = 1

  @ObservedObject private var model: AppViewModel

  public init(model: AppViewModel) { self.model = model }

  public var body: some View {
    VStack(spacing: 12) {
      header
      ForEach(model.providerCards) { card in
        ProviderCardView(model: card) {
          Task { await model.refresh(provider: card.provider) }
        }
      }
      Picker("Task size", selection: $model.selectedTaskSize) {
        Text("S").tag(TaskSize.small)
        Text("M").tag(TaskSize.medium)
        Text("L").tag(TaskSize.large)
      }
      .pickerStyle(.segmented)
      .accessibilityLabel("Planned task size")
      RecommendationCardView(model: model.recommendation)
      footer
    }
    .padding(14)
    .frame(width: 360)
    .onPanelVisibilityChange { isVisible in
      Task { await model.panelVisibilityChanged(isVisible: isVisible) }
    }
    .task(id: model.isPanelVisible) {
      guard model.isPanelVisible else { return }
      await tickClockUntilCancelled()
    }
  }

  private var header: some View {
    HStack {
      VStack(alignment: .leading, spacing: 2) {
        Text("Agent Preflight").font(.headline)
        Text(model.isRefreshing ? "Refreshing limits…" : "Subscription quota")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer()
      Button {
        Task { await model.refresh() }
      } label: {
        Image(systemName: "arrow.clockwise")
      }
      .buttonStyle(.borderless)
      .disabled(!model.canRefreshAnyProvider)
      .accessibilityLabel("Refresh quota")
    }
  }

  private var footer: some View {
    HStack {
      Text(model.lastRefreshText).foregroundStyle(.secondary)
      Spacer()
      SettingsLink { Label("Settings", systemImage: "gearshape") }
    }
    .font(.caption)
  }

  /// Re-renders relative times without refetching while the panel is visible. Closing the panel
  /// changes the task's id, which cancels the sleep and ends the loop; the next opening starts it
  /// again.
  private func tickClockUntilCancelled() async {
    while !Task.isCancelled {
      do {
        try await Task.sleep(for: .seconds(Self.clockTickSeconds))
      } catch {
        return
      }
      model.clockTicked()
    }
  }
}

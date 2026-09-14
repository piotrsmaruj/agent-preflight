import AppKit
import SwiftUI

extension View {
  /// Calls `action` with `true` each time the window hosting this view is shown and with `false`
  /// each time it is hidden.
  ///
  /// A `MenuBarExtra` panel keeps its SwiftUI hierarchy alive after it closes, so `onAppear` fires
  /// only for the first presentation after launch and `onDisappear` never does. The panel window's
  /// occlusion state, by contrast, turns visible on every opening and hidden on every closing, and —
  /// unlike key status — it does not flip while the panel stays open behind a system prompt such as
  /// a Keychain dialog.
  public func onPanelVisibilityChange(
    perform action: @escaping @MainActor (_ isVisible: Bool) -> Void
  ) -> some View {
    background(PanelVisibilityObserver(onVisibilityChange: action))
  }
}

private struct PanelVisibilityObserver: NSViewRepresentable {
  let onVisibilityChange: @MainActor (Bool) -> Void

  func makeNSView(context: Context) -> WindowVisibilityObservingView {
    let view = WindowVisibilityObservingView()
    view.onVisibilityChange = onVisibilityChange
    return view
  }

  func updateNSView(_ view: WindowVisibilityObservingView, context: Context) {
    view.onVisibilityChange = onVisibilityChange
  }
}

/// Turns the hosting window's occlusion notifications into one report per visibility change.
final class WindowVisibilityObservingView: NSView {
  var onVisibilityChange: @MainActor (Bool) -> Void = { _ in }

  private let isWindowVisible: @MainActor (NSWindow) -> Bool
  private var wasWindowVisible = false

  init(
    isWindowVisible: @escaping @MainActor (NSWindow) -> Bool = {
      $0.occlusionState.contains(.visible)
    }
  ) {
    self.isWindowVisible = isWindowVisible
    super.init(frame: .zero)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  /// Leaving a visible window counts as a closing, so whatever an opening started is not left
  /// running for a window this view no longer belongs to.
  override func viewWillMove(toWindow newWindow: NSWindow?) {
    super.viewWillMove(toWindow: newWindow)
    guard let window else { return }
    NotificationCenter.default.removeObserver(
      self,
      name: NSWindow.didChangeOcclusionStateNotification,
      object: window
    )
    report(isVisible: false)
  }

  /// A window that is already on screen when the view arrives counts as just opened, so the first
  /// presentation is reported even if its occlusion notification preceded the view.
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard let window else { return }
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(windowOcclusionStateDidChange),
      name: NSWindow.didChangeOcclusionStateNotification,
      object: window
    )
    report(isVisible: isWindowVisible(window))
  }

  @objc private func windowOcclusionStateDidChange(_ notification: Notification) {
    guard let window else { return }
    report(isVisible: isWindowVisible(window))
  }

  private func report(isVisible: Bool) {
    guard isVisible != wasWindowVisible else { return }
    wasWindowVisible = isVisible
    onVisibilityChange(isVisible)
  }
}

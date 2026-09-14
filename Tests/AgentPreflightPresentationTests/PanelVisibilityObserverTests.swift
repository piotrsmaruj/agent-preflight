import AppKit
import Testing

@testable import AgentPreflightPresentation

@Suite("Panel visibility observer")
@MainActor
struct PanelVisibilityObserverTests {
  @Test("every opening and closing of the hosting window is reported once")
  func everyOpeningAndClosingIsReportedOnce() {
    let harness = ObserverHarness()

    harness.setVisible(true)
    harness.setVisible(false)
    harness.setVisible(true)

    #expect(harness.reports == [true, false, true])
  }

  @Test("a repeated occlusion report without a visibility change is not reported")
  func repeatedReportWithoutChangeIsNotReported() {
    let harness = ObserverHarness()

    harness.setVisible(true)
    harness.setVisible(true)
    harness.setVisible(false)
    harness.setVisible(false)

    #expect(harness.reports == [true, false])
  }

  @Test("a window that is already visible when the view arrives counts as opened")
  func alreadyVisibleWindowCountsAsOpened() {
    let harness = ObserverHarness(initiallyVisible: true)

    #expect(harness.reports == [true])
  }

  @Test("a hidden window the view arrives in is not reported")
  func hiddenWindowIsNotReported() {
    let harness = ObserverHarness()

    #expect(harness.reports.isEmpty)
  }

  @Test("occlusion changes of another window are ignored")
  func otherWindowIsIgnored() {
    let harness = ObserverHarness()

    harness.visibility.isVisible = true
    NotificationCenter.default.post(
      name: NSWindow.didChangeOcclusionStateNotification,
      object: makeWindow()
    )

    #expect(harness.reports.isEmpty)
  }

  @Test("leaving a visible window reports a closing and stops observing it")
  func leavingVisibleWindowReportsClosingAndStopsObserving() {
    let harness = ObserverHarness()

    harness.setVisible(true)
    harness.view.removeFromSuperview()
    harness.setVisible(false)
    harness.setVisible(true)

    #expect(harness.reports == [true, false])
  }
}

@MainActor
private final class VisibilityStub {
  var isVisible: Bool

  init(isVisible: Bool) { self.isVisible = isVisible }
}

@MainActor
private final class ReportRecorder {
  private(set) var reports: [Bool] = []

  func record(_ isVisible: Bool) { reports.append(isVisible) }
}

/// The recorder is captured strongly because tearing the window down reports a closing after the
/// harness itself may already be gone.
@MainActor
private final class ObserverHarness {
  let window = makeWindow()
  let visibility: VisibilityStub
  let view: WindowVisibilityObservingView
  private let recorder = ReportRecorder()

  var reports: [Bool] { recorder.reports }

  init(initiallyVisible: Bool = false) {
    let visibility = VisibilityStub(isVisible: initiallyVisible)
    self.visibility = visibility
    view = WindowVisibilityObservingView(isWindowVisible: { _ in visibility.isVisible })
    let recorder = recorder
    view.onVisibilityChange = { recorder.record($0) }
    window.contentView?.addSubview(view)
  }

  func setVisible(_ isVisible: Bool) {
    visibility.isVisible = isVisible
    NotificationCenter.default.post(
      name: NSWindow.didChangeOcclusionStateNotification,
      object: window
    )
  }
}

@MainActor
private func makeWindow() -> NSWindow {
  NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
    styleMask: [.borderless],
    backing: .buffered,
    defer: true
  )
}

import AgentPreflightDomain

/// The last task size selected in the panel, independent of the editable reserve policy.
public protocol TaskSizeSelectionStore: Sendable {
  func selectedTaskSize() async -> TaskSize
  func setSelectedTaskSize(_ size: TaskSize) async
}

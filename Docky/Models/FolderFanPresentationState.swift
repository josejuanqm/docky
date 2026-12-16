/// Invalidates queued UI work when the requested popup closes or its anchor
/// is dismantled. A later request may reuse a closed, still-mounted presenter.
struct FolderFanPresentationState {
    private var generation = 0
    private var isValid = true
    mutating func request() -> Int { generation += 1; return generation }
    mutating func cancel() { generation += 1 }
    mutating func invalidate() { isValid = false; generation += 1 }
    func accepts(_ token: Int, isPresented: Bool) -> Bool {
        isValid && token == generation && isPresented
    }
}

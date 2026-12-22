/// Whether usage is running ahead of or behind an even pace through the window.
enum PaceHint {
    /// Within this many percentage points of `UsageWindow.paceDelta` either way counts as on pace.
    static let tolerance: Double = 5
}

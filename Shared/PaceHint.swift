/// Whether usage is running ahead of or behind an even pace through the window.
enum PaceHint {
    /// Within this many percentage points of `UsageWindow.paceDelta` either way counts as on pace.
    static let tolerance: Double = 5

    /// "12 points ahead of even pace", "12 points under even pace" or "On even pace".
    static func headline(delta: Double) -> String {
        let points = SafeNumber.int(SafeNumber.percent(abs(delta)).rounded())
        if delta > tolerance { return "\(points) points ahead of even pace" }
        if delta < -tolerance { return "\(points) points under even pace" }
        return "On even pace"
    }
}

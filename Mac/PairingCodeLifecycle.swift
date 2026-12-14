/// Counts only codes that lived for their full five-minute lifetime.
struct PairingCodeLifecycle {
    private(set) var expiredCodes = 0

    /// Returns whether the section should request another code.
    mutating func codeExpired() -> Bool {
        expiredCodes += 1
        return expiredCodes < 3
    }
}

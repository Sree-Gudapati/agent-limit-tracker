public enum QuotaSummary {
    public static func title(for states: [String: ProviderState]) -> String {
        let values = states.values.compactMap { state -> Int? in
            guard case .ok(let usage) = state else { return nil }
            return usage.tightestBucket?.remainingPercent
        }
        guard let lowest = values.min() else { return "—" }
        return "\(lowest)%"
    }
}

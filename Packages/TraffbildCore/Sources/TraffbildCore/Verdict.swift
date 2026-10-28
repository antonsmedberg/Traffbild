// Plain verdicts (SPEC v4): every test result is one of three words in the main view;
// the p-values live in the details.

public enum Verdict: Sendable, Hashable, CaseIterable {
    /// p < 0.01
    case sure
    /// p < 0.05
    case likely
    /// Anything else.
    case nothingSure

    public init(p: Double) {
        self = p < 0.01 ? .sure : p < 0.05 ? .likely : .nothingSure
    }

    public var word: String {
        switch self {
        case .sure: "Säker"
        case .likely: "Trolig"
        case .nothingSure: "Inget säkert"
        }
    }
}

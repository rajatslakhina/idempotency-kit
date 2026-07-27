/// One entry in the guard's audit trail.
///
/// `sequence` is a monotonic counter, never a timestamp, so two runs of the same
/// scenario produce byte-identical trails and a diff means a real behaviour change.
public struct IdempotencyEvent: Sendable, Hashable, CustomStringConvertible {
    public enum Kind: Sendable, Hashable {
        case reserved(key: String)
        case executed(key: String)
        case replayed(key: String)
        case rejectedInFlight(key: String)
        case conflict(key: String)
        case failed(key: String, mode: FailureMode)
        case blockedIndeterminate(key: String)
        case resolved(key: String, applied: Bool)
        case purged(count: Int)
    }

    public let sequence: Int
    public let kind: Kind

    public init(sequence: Int, kind: Kind) {
        self.sequence = sequence
        self.kind = kind
    }

    /// Rendered by reflection rather than by a switch over every case: a hand-written
    /// switch here would be nine branches of pure formatting, which trips the
    /// cyclomatic-complexity rule for no benefit and would rot as cases are added.
    public var description: String {
        "#\(sequence) \(String(describing: kind))"
    }
}

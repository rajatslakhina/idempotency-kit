/// The ways a request is refused.
///
/// Every case is a refusal to guess. None of them mean "something broke" — they mean
/// the guard cannot answer safely, and answering unsafely is the bug it prevents.
public enum IdempotencyError: Error, Sendable, Hashable, CustomStringConvertible {
    /// A key with no content cannot identify anything.
    case emptyKey
    /// The same key is already executing. A concurrent duplicate, not a retry.
    case requestInFlight(IdempotencyKey)
    /// The key was used before for a different payload. Replaying the old result
    /// would answer a question that was never asked.
    case keyReuseConflict(IdempotencyKey)
    /// The last attempt may or may not have applied. Retrying could duplicate it.
    case indeterminateOutcome(IdempotencyKey)
    /// Nothing is recorded under this key, so there is nothing to resolve.
    case unknownKey(IdempotencyKey)

    public var description: String {
        switch self {
        case .emptyKey:
            return "idempotency key is empty"
        case .requestInFlight(let key):
            return "request already in flight for key \(key)"
        case .keyReuseConflict(let key):
            return "key \(key) was already used for a different payload"
        case .indeterminateOutcome(let key):
            return "key \(key) has an indeterminate outcome and must be resolved before retrying"
        case .unknownKey(let key):
            return "no record found for key \(key)"
        }
    }
}

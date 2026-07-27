/// How widely a derived key is shared across the attempts of one logical request.
///
/// The two cases exist because "retry" means two different things in an LLM pipeline.
/// A network retry of a side-effecting call must reuse the key, or the effect happens
/// twice. A *sampling* retry — re-asking the model because the last answer failed to
/// parse — must not, or the guard replays the bad answer forever.
public enum AttemptScope: Sendable, Hashable {
    /// One key for the whole logical request. Network retries deduplicate.
    case logical
    /// A distinct key per attempt. Each sampling retry is its own operation.
    case perAttempt(Int)

    /// Attempt numbers start at 1; anything lower is clamped rather than rejected,
    /// because an off-by-one in a caller's loop should not fail a write.
    var suffix: String {
        switch self {
        case .logical:
            return ""
        case .perAttempt(let attempt):
            return "-a\(max(1, attempt))"
        }
    }
}

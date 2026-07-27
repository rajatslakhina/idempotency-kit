/// The identity a side effect is deduplicated under.
///
/// Either supplied by the caller (a request id that already exists at the edge) or
/// derived from the payload itself when no such id is available.
public struct IdempotencyKey: Sendable, Hashable, CustomStringConvertible {
    public let raw: String

    public init(_ raw: String) {
        self.raw = raw
    }

    /// Derives a key from what the request *is*, rather than from when it was sent.
    ///
    /// Deterministic across processes: the same payload yields the same key after a
    /// crash and restart, which is when deduplication matters most.
    public static func derived(from payload: EffectPayload, scope: AttemptScope = .logical) -> IdempotencyKey {
        IdempotencyKey("k-\(payload.fingerprint.value)\(scope.suffix)")
    }

    public var description: String { raw }
}

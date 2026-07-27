/// One key's durable history: what it settled as, for which payload, and when.
///
/// `recordedAt` is a logical tick supplied by the caller, never a wall-clock reading,
/// so a retention test asserts an exact boundary instead of sleeping through one.
public struct EffectRecord: Sendable, Hashable {
    public let key: IdempotencyKey
    public let fingerprint: KeyFingerprint
    public let state: EffectState
    public let recordedAt: Int

    public init(key: IdempotencyKey, fingerprint: KeyFingerprint, state: EffectState, recordedAt: Int) {
        self.key = key
        self.fingerprint = fingerprint
        self.state = state
        self.recordedAt = recordedAt
    }
}

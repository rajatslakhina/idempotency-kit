/// A stable digest of the payload a key was issued for.
///
/// Stored alongside every record so that a second request arriving under an
/// already-used key can be told apart from a genuine retry of the same request.
public struct KeyFingerprint: Sendable, Hashable, CustomStringConvertible {
    public let value: String

    /// Digests the canonical form of a payload.
    public init(hashing text: String) {
        self.value = FNV1a.hex(FNV1a.hash64(text))
    }

    /// Wraps an already-computed digest, for records rehydrated from storage.
    public init(rawValue: String) {
        self.value = rawValue
    }

    public var description: String { value }
}

/// The description of a side effect, in a form that hashes the same way every time.
///
/// `fields` is an unordered dictionary, so it is serialised with its keys sorted
/// before hashing. Two payloads that differ only in the order their fields were
/// written must produce the same key, or a retry would look like a new request.
public struct EffectPayload: Sendable, Hashable {
    public let action: String
    public let fields: [String: String]

    public init(action: String, fields: [String: String] = [:]) {
        self.action = action
        self.fields = fields
    }

    /// A canonical string: the action, then `key=value` pairs in sorted key order.
    public var canonicalForm: String {
        let pairs = fields
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ";")
        return "\(action)|\(pairs)"
    }

    /// The digest of ``canonicalForm``.
    public var fingerprint: KeyFingerprint {
        KeyFingerprint(hashing: canonicalForm)
    }
}

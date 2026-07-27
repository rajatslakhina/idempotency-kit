/// What a side effect produced, kept so a later duplicate can be answered from the
/// record instead of by running the effect again.
public struct EffectResult: Sendable, Hashable {
    public let body: String
    public let metadata: [String: String]

    public init(body: String, metadata: [String: String] = [:]) {
        self.body = body
        self.metadata = metadata
    }
}

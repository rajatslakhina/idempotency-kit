/// The thing that actually performs the side effect.
///
/// In an LLM pipeline this wraps whatever a tool call reaches — a payment API, a
/// mailer, a row insert — or a whole `ProviderGatewayKit` round trip. The guard
/// never learns what is behind it, which is why the same guard protects all of them.
///
/// Throw ``EffectFailure`` to classify a failure. Any other error is read as
/// ``FailureMode/indeterminate``.
public protocol EffectExecuting: Sendable {
    func perform(_ payload: EffectPayload) async throws -> EffectResult
}

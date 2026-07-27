/// The settled state of a key.
///
/// There is deliberately no `inFlight` case here. In-flight is held by the guard
/// actor itself, not by the store: the store is reached with an `await`, so a
/// reservation written there could be raced past. Admission is decided in one
/// uninterrupted actor turn, which is the only way the rejection is exact.
public enum EffectState: Sendable, Hashable {
    case completed(EffectResult)
    case failed(reason: String, mode: FailureMode)
}

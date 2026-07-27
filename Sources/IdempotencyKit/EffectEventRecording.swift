/// Where the audit trail goes. Optional: a guard with no recorder still works.
public protocol EffectEventRecording: Sendable {
    func record(_ event: IdempotencyEvent) async
}

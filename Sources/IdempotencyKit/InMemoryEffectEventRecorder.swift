/// Collects the audit trail in memory, in emission order.
public actor InMemoryEffectEventRecorder: EffectEventRecording {
    private var events: [IdempotencyEvent] = []

    public init() {}

    public func record(_ event: IdempotencyEvent) {
        events.append(event)
    }

    public func recorded() -> [IdempotencyEvent] {
        events
    }
}

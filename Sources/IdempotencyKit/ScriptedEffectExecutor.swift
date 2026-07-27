/// An executor that follows a script, and counts how many times it was actually run.
///
/// The call count is the point. "The duplicate was replayed" is a claim; "the executor
/// ran once for two requests" is evidence, and it is what the tests and demo assert.
public actor ScriptedEffectExecutor: EffectExecuting {
    public enum Step: Sendable {
        case succeed(EffectResult)
        case fail(EffectFailure)
    }

    private let steps: [Step]
    private var index = 0
    private var callCount = 0

    public init(steps: [Step]) {
        self.steps = steps
    }

    public func perform(_ payload: EffectPayload) async throws -> EffectResult {
        callCount += 1
        guard index < steps.count else {
            return EffectResult(body: "ok:\(payload.action)")
        }
        let step = steps[index]
        index += 1
        switch step {
        case .succeed(let result):
            return result
        case .fail(let failure):
            throw failure
        }
    }

    /// How many times ``perform(_:)`` was entered.
    public func calls() -> Int {
        callCount
    }
}

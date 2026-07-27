import IdempotencyKit

// MARK: - Demo-only helpers

/// Holds an executor inside `perform` until the demo releases it, so the concurrent
/// duplicate is a real race rather than a narrated one — and with no sleeps, so the
/// printed output is the same on every machine.
actor Gate {
    private var entered = false
    private var released = false
    private var enteredWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func signalEntered() {
        entered = true
        enteredWaiter?.resume()
        enteredWaiter = nil
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { continuation in
            enteredWaiter = continuation
        }
    }

    func release() {
        released = true
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    func waitUntilReleased() async {
        if released { return }
        await withCheckedContinuation { continuation in
            releaseWaiter = continuation
        }
    }
}

struct GatedExecutor: EffectExecuting {
    let gate: Gate
    let result: EffectResult

    func perform(_ payload: EffectPayload) async throws -> EffectResult {
        await gate.signalEntered()
        await gate.waitUntilReleased()
        return result
    }
}

func banner(_ title: String) {
    print("")
    print("=== \(title) ===")
}

// MARK: - Demo

@main
enum IdempotencyDemo {
    static func main() async throws {
        print("IdempotencyKit demo — at-most-once side effects under at-least-once delivery")

        try await retrySafeWrite()
        try await keyReuseConflict()
        try await concurrentDuplicate()
        try await indeterminateOutcome()
        try await derivationAndRetention()
    }

    // 1 — the whole point, in one scenario.
    static func retrySafeWrite() async throws {
        banner("1. A retried charge runs once")

        let payload = EffectPayload(action: "charge", fields: ["amount": "4200", "currency": "usd"])
        let executor = ScriptedEffectExecutor(steps: [
            .succeed(EffectResult(body: "receipt-8817", metadata: ["provider": "acme"]))
        ])
        let sentry = IdempotencyGuard()
        let key = IdempotencyKey.derived(from: payload)

        print("key derived from the payload : \(key)")
        let first = try await sentry.execute(key: key, payload: payload, using: executor)
        let second = try await sentry.execute(key: key, payload: payload, using: executor)
        let third = try await sentry.execute(key: key, payload: payload, using: executor)

        print("attempt 1 -> \(first.wasReplayed ? "replayed" : "executed") \(first.result.body)")
        print("attempt 2 -> \(second.wasReplayed ? "replayed" : "executed") \(second.result.body)")
        print("attempt 3 -> \(third.wasReplayed ? "replayed" : "executed") \(third.result.body)")

        let calls = await executor.calls()
        print("executor ran \(calls) time(s) for 3 requests")
    }

    // 2 — the same key must not answer a different question.
    static func keyReuseConflict() async throws {
        banner("2. The same key with a different payload is refused")

        let sentry = IdempotencyGuard()
        let key = IdempotencyKey("checkout-77")
        let original = EffectPayload(action: "charge", fields: ["amount": "4200"])
        let altered = EffectPayload(action: "charge", fields: ["amount": "9900"])

        let first = try await sentry.execute(key: key, payload: original, using: ScriptedEffectExecutor(steps: [
            .succeed(EffectResult(body: "receipt-4200"))
        ]))
        print("first  (amount 4200) -> \(first.result.body)")

        do {
            _ = try await sentry.execute(key: key, payload: altered, using: ScriptedEffectExecutor(steps: []))
            print("second (amount 9900) -> unexpectedly accepted")
        } catch let error as IdempotencyError {
            print("second (amount 9900) -> refused: \(error)")
        }
        print("note: replaying receipt-4200 here would have answered a question nobody asked")
    }

    // 3 — a duplicate that arrives while the first is still in flight.
    static func concurrentDuplicate() async throws {
        banner("3. A concurrent duplicate is refused, not queued")

        let gate = Gate()
        let sentry = IdempotencyGuard()
        let payload = EffectPayload(action: "send_invoice", fields: ["invoice": "inv-31"])
        let key = IdempotencyKey("invoice-31")
        let executor = GatedExecutor(gate: gate, result: EffectResult(body: "sent"))

        let running = Task {
            try await sentry.execute(key: key, payload: payload, using: executor)
        }
        await gate.waitUntilEntered()

        let inFlight = await sentry.inFlightCount()
        print("first request is inside the executor; in-flight keys: \(inFlight)")

        do {
            _ = try await sentry.execute(key: key, payload: payload, using: executor)
            print("duplicate -> unexpectedly accepted")
        } catch let error as IdempotencyError {
            print("duplicate -> refused: \(error)")
        }

        await gate.release()
        let outcome = try await running.value
        let settled = await sentry.inFlightCount()
        print("first request completed -> \(outcome.result.body); in-flight keys: \(settled)")
    }

    // 4 — the failure mode that separates a safe guard from a plausible one.
    static func indeterminateOutcome() async throws {
        banner("4. An indeterminate failure freezes the key until it is reconciled")

        let recorder = InMemoryEffectEventRecorder()
        let sentry = IdempotencyGuard(recorder: recorder)
        let payload = EffectPayload(action: "charge", fields: ["amount": "1500"])
        let timedOut = IdempotencyKey("charge-timeout")
        let refused = IdempotencyKey("charge-refused")

        // A timeout after the request was sent: the charge may well have landed.
        do {
            _ = try await sentry.execute(
                key: timedOut,
                payload: payload,
                using: ScriptedEffectExecutor(steps: [.fail(.indeterminate("gateway timeout after send"))])
            )
        } catch let failure as EffectFailure {
            print("charge-timeout attempt 1 -> failed (\(failure.mode)): \(failure.reason)")
        }

        let blocked = ScriptedEffectExecutor(steps: [.succeed(EffectResult(body: "receipt-dupe"))])
        do {
            _ = try await sentry.execute(key: timedOut, payload: payload, using: blocked)
        } catch let error as IdempotencyError {
            print("charge-timeout attempt 2 -> \(error)")
        }
        let blockedCalls = await blocked.calls()
        print("charge-timeout executor ran \(blockedCalls) time(s) — the double charge did not happen")

        try await cleanFailureIsRetryable(sentry: sentry, key: refused, payload: payload)

        // Reconciliation resolves the frozen key: the bank says it did go through.
        try await sentry.resolve(key: timedOut, as: .applied(EffectResult(body: "receipt-7788")), now: 1)
        let afterResolution = try await sentry.execute(
            key: timedOut,
            payload: payload,
            using: ScriptedEffectExecutor(steps: [])
        )
        let verb = afterResolution.wasReplayed ? "replayed" : "executed"
        print("charge-timeout after resolve(.applied) -> \(verb) \(afterResolution.result.body)")

        let stats = await sentry.statistics()
        print("stats: executed \(stats.executed), replayed \(stats.replayed), failures \(stats.failures), "
            + "blocked \(stats.indeterminateBlocks), resolutions \(stats.resolutions)")

        let events = await recorder.recorded()
        print("audit trail (\(events.count) events):")
        for event in events {
            print("  \(event)")
        }
    }

    /// A connection refused before anything left the process: provably nothing ran,
    /// so the very same key is free to be tried again.
    static func cleanFailureIsRetryable(
        sentry: IdempotencyGuard,
        key: IdempotencyKey,
        payload: EffectPayload
    ) async throws {
        do {
            _ = try await sentry.execute(
                key: key,
                payload: payload,
                using: ScriptedEffectExecutor(steps: [.fail(.notApplied("connection refused"))])
            )
        } catch let failure as EffectFailure {
            print("charge-refused attempt 1 -> failed (\(failure.mode)): \(failure.reason)")
        }
        let retried = try await sentry.execute(
            key: key,
            payload: payload,
            using: ScriptedEffectExecutor(steps: [.succeed(EffectResult(body: "receipt-9001"))])
        )
        print("charge-refused attempt 2 -> \(retried.wasReplayed ? "replayed" : "executed") \(retried.result.body)")
    }

    // 5 — key derivation and forgetting.
    static func derivationAndRetention() async throws {
        banner("5. Derivation is order-independent; retention has an exact edge")

        let written = EffectPayload(action: "charge", fields: ["amount": "700", "currency": "usd"])
        let reordered = EffectPayload(action: "charge", fields: ["currency": "usd", "amount": "700"])
        let sameKey = IdempotencyKey.derived(from: written) == IdempotencyKey.derived(from: reordered)
        print("canonical form            : \(written.canonicalForm)")
        print("same key either way       : \(sameKey)")
        print("logical scope             : \(IdempotencyKey.derived(from: written))")
        print("sampling retry, attempt 2 : \(IdempotencyKey.derived(from: written, scope: .perAttempt(2)))")

        let sentry = IdempotencyGuard(retention: RetentionWindow(10))
        let key = IdempotencyKey("charge-retained")
        let executor = ScriptedEffectExecutor(steps: [
            .succeed(EffectResult(body: "receipt-A")),
            .succeed(EffectResult(body: "receipt-B"))
        ])

        let atZero = try await sentry.execute(key: key, payload: written, now: 0, using: executor)
        let atTen = try await sentry.execute(key: key, payload: written, now: 10, using: executor)
        let atEleven = try await sentry.execute(key: key, payload: written, now: 11, using: executor)

        print("tick 0  -> \(atZero.wasReplayed ? "replayed" : "executed") \(atZero.result.body)")
        print("tick 10 -> \(atTen.wasReplayed ? "replayed" : "executed") \(atTen.result.body) (window not yet passed)")
        print("tick 11 -> \(atEleven.wasReplayed ? "replayed" : "executed") \(atEleven.result.body) (record forgotten)")

        let stats = await sentry.statistics()
        print("stats: executed \(stats.executed), replayed \(stats.replayed), purged \(stats.purged)")
    }
}

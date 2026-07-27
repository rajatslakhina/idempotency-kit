import XCTest
@testable import IdempotencyKit

// MARK: - Test doubles

/// Lets a test observe the exact moment an executor is inside `perform`, and hold it
/// there, without a single sleep. Concurrency assertions that depend on timing are
/// assertions that pass by luck; these depend on a signal instead.
private actor Gate {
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

private struct GatedExecutor: EffectExecuting {
    let gate: Gate
    let result: EffectResult

    func perform(_ payload: EffectPayload) async throws -> EffectResult {
        await gate.signalEntered()
        await gate.waitUntilReleased()
        return result
    }
}

private struct PlainError: Error {}

/// Throws something that is not an `EffectFailure`, to prove the unclassified path.
private struct UnclassifiedExecutor: EffectExecuting {
    func perform(_ payload: EffectPayload) async throws -> EffectResult {
        throw PlainError()
    }
}

// MARK: - Fixtures

private let chargePayload = EffectPayload(action: "charge", fields: ["amount": "1200", "currency": "usd"])
private let chargeResult = EffectResult(body: "receipt-1", metadata: ["provider": "acme"])

private func succeeding(_ result: EffectResult = chargeResult) -> ScriptedEffectExecutor {
    ScriptedEffectExecutor(steps: [.succeed(result)])
}

// MARK: - Hashing and key derivation

final class KeyDerivationTests: XCTestCase {
    func testFingerprintIsStableAcrossFieldInsertionOrder() {
        let first = EffectPayload(action: "charge", fields: ["a": "1", "b": "2"])
        let second = EffectPayload(action: "charge", fields: ["b": "2", "a": "1"])
        XCTAssertEqual(first.canonicalForm, "charge|a=1;b=2")
        XCTAssertEqual(first.fingerprint, second.fingerprint)
    }

    func testFingerprintDiffersWhenAFieldChanges() {
        let first = EffectPayload(action: "charge", fields: ["amount": "1200"])
        let second = EffectPayload(action: "charge", fields: ["amount": "1300"])
        XCTAssertNotEqual(first.fingerprint, second.fingerprint)
    }

    func testCanonicalFormOfPayloadWithoutFields() {
        XCTAssertEqual(EffectPayload(action: "ping").canonicalForm, "ping|")
    }

    func testFingerprintOfEmptyStringIsTheOffsetBasis() {
        // FNV-1a of the empty input is the offset basis itself, unchanged.
        XCTAssertEqual(FNV1a.hash64(""), 0xcbf2_9ce4_8422_2325)
        XCTAssertEqual(KeyFingerprint(hashing: "").value, "cbf29ce484222325")
    }

    func testHashIsDeterministicAndOrderSensitive() {
        XCTAssertEqual(FNV1a.hash64("abc"), FNV1a.hash64("abc"))
        XCTAssertNotEqual(FNV1a.hash64("abc"), FNV1a.hash64("cba"))
        XCTAssertEqual(FNV1a.hex(255), "ff")
    }

    func testFingerprintRawValueRoundTripAndDescription() {
        let fingerprint = KeyFingerprint(rawValue: "deadbeef")
        XCTAssertEqual(fingerprint.value, "deadbeef")
        XCTAssertEqual(fingerprint.description, "deadbeef")
        XCTAssertEqual(fingerprint, KeyFingerprint(rawValue: "deadbeef"))
        XCTAssertEqual(Set([fingerprint]).count, 1)
    }

    func testDerivedKeyIsStableForTheSamePayload() {
        let first = IdempotencyKey.derived(from: chargePayload)
        let second = IdempotencyKey.derived(from: chargePayload)
        XCTAssertEqual(first, second)
        XCTAssertTrue(first.raw.hasPrefix("k-"))
        XCTAssertEqual(first.description, first.raw)
    }

    func testPerAttemptScopeProducesADistinctKeyPerAttempt() {
        let logical = IdempotencyKey.derived(from: chargePayload)
        let first = IdempotencyKey.derived(from: chargePayload, scope: .perAttempt(1))
        let second = IdempotencyKey.derived(from: chargePayload, scope: .perAttempt(2))
        XCTAssertNotEqual(first, second)
        XCTAssertNotEqual(logical, first)
        XCTAssertEqual(first.raw, "\(logical.raw)-a1")
    }

    func testAttemptNumbersBelowOneAreClamped() {
        XCTAssertEqual(AttemptScope.logical.suffix, "")
        XCTAssertEqual(AttemptScope.perAttempt(0).suffix, "-a1")
        XCTAssertEqual(AttemptScope.perAttempt(-7).suffix, "-a1")
        XCTAssertEqual(AttemptScope.perAttempt(3), AttemptScope.perAttempt(3))
        XCTAssertEqual(Set([AttemptScope.logical]).count, 1)
    }
}

// MARK: - Value types

final class ValueTypeTests: XCTestCase {
    func testEffectOutcomeExposesItsResultAndWhetherItWasReplayed() {
        let executed = EffectOutcome.executed(chargeResult)
        let replayed = EffectOutcome.replayed(chargeResult)
        XCTAssertEqual(executed.result, chargeResult)
        XCTAssertEqual(replayed.result, chargeResult)
        XCTAssertFalse(executed.wasReplayed)
        XCTAssertTrue(replayed.wasReplayed)
        XCTAssertNotEqual(executed, replayed)
        XCTAssertEqual(Set([executed, replayed]).count, 2)
    }

    func testEffectResolutionReportsWhetherTheEffectApplied() {
        XCTAssertTrue(EffectResolution.applied(chargeResult).isApplied)
        XCTAssertFalse(EffectResolution.notApplied.isApplied)
        XCTAssertEqual(Set([EffectResolution.notApplied]).count, 1)
    }

    func testFailureModeDescriptions() {
        XCTAssertEqual(FailureMode.notApplied.description, "notApplied")
        XCTAssertEqual(FailureMode.indeterminate.description, "indeterminate")
        XCTAssertEqual(Set([FailureMode.notApplied, FailureMode.indeterminate]).count, 2)
    }

    func testEffectFailureConveniences() {
        XCTAssertEqual(EffectFailure.notApplied("refused").mode, .notApplied)
        XCTAssertEqual(EffectFailure.indeterminate("timeout").reason, "timeout")
        XCTAssertEqual(EffectFailure.indeterminate("timeout").mode, .indeterminate)
        XCTAssertEqual(Set([EffectFailure.notApplied("refused")]).count, 1)
    }

    func testEffectStateAndRecordEquality() {
        let completed = EffectState.completed(chargeResult)
        let failed = EffectState.failed(reason: "boom", mode: .notApplied)
        XCTAssertNotEqual(completed, failed)
        XCTAssertEqual(Set([completed, failed]).count, 2)

        let key = IdempotencyKey("k")
        let record = EffectRecord(
            key: key,
            fingerprint: chargePayload.fingerprint,
            state: completed,
            recordedAt: 4
        )
        XCTAssertEqual(record.recordedAt, 4)
        XCTAssertEqual(record, EffectRecord(
            key: key,
            fingerprint: chargePayload.fingerprint,
            state: completed,
            recordedAt: 4
        ))
        XCTAssertEqual(Set([record]).count, 1)
    }

    func testEffectResultCarriesMetadata() {
        XCTAssertEqual(chargeResult.metadata["provider"], "acme")
        XCTAssertTrue(EffectResult(body: "x").metadata.isEmpty)
        XCTAssertEqual(Set([chargeResult]).count, 1)
    }

    func testRetentionWindowClampsAndReportsUnlimited() {
        XCTAssertEqual(RetentionWindow(0).ticks, 1)
        XCTAssertEqual(RetentionWindow(-5).ticks, 1)
        XCTAssertEqual(RetentionWindow(30).ticks, 30)
        XCTAssertFalse(RetentionWindow(30).isUnlimited)
        XCTAssertTrue(RetentionWindow.unlimited.isUnlimited)
        XCTAssertEqual(Set([RetentionWindow(30)]).count, 1)
    }

    func testStatsStartAtZero() {
        let stats = IdempotencyStats()
        XCTAssertEqual(stats.executed, 0)
        XCTAssertEqual(stats.replayed, 0)
        XCTAssertEqual(stats.failures, 0)
        XCTAssertEqual(stats.conflicts, 0)
        XCTAssertEqual(stats.inFlightRejections, 0)
        XCTAssertEqual(stats.indeterminateBlocks, 0)
        XCTAssertEqual(stats.resolutions, 0)
        XCTAssertEqual(stats.purged, 0)
        XCTAssertEqual(Set([stats]).count, 1)
    }

    func testEventDescriptionCarriesSequenceAndKind() {
        let event = IdempotencyEvent(sequence: 4, kind: .executed(key: "k-1"))
        XCTAssertEqual(event.description, #"#4 executed(key: "k-1")"#)
        XCTAssertEqual(event, IdempotencyEvent(sequence: 4, kind: .executed(key: "k-1")))
        XCTAssertEqual(Set([event]).count, 1)

        // `FailureMode` is CustomStringConvertible, so reflection renders it by its
        // own description rather than as a qualified case name.
        let failed = IdempotencyEvent(sequence: 5, kind: .failed(key: "k-1", mode: .indeterminate))
        XCTAssertEqual(failed.description, #"#5 failed(key: "k-1", mode: indeterminate)"#)
    }

    func testErrorDescriptionsNameTheKey() {
        let key = IdempotencyKey("k-9")
        XCTAssertEqual(IdempotencyError.emptyKey.description, "idempotency key is empty")
        XCTAssertEqual(
            IdempotencyError.requestInFlight(key).description,
            "request already in flight for key k-9"
        )
        XCTAssertEqual(
            IdempotencyError.keyReuseConflict(key).description,
            "key k-9 was already used for a different payload"
        )
        XCTAssertEqual(
            IdempotencyError.indeterminateOutcome(key).description,
            "key k-9 has an indeterminate outcome and must be resolved before retrying"
        )
        XCTAssertEqual(IdempotencyError.unknownKey(key).description, "no record found for key k-9")
        XCTAssertEqual(Set([IdempotencyError.emptyKey]).count, 1)
    }
}

// MARK: - Store and helpers

final class InMemoryEffectStoreTests: XCTestCase {
    func testSaveLoadRemoveAndCount() async {
        let store = InMemoryEffectStore()
        let key = IdempotencyKey("k-1")
        let stored = await store.load(key)
        XCTAssertNil(stored)

        let record = EffectRecord(
            key: key,
            fingerprint: chargePayload.fingerprint,
            state: .completed(chargeResult),
            recordedAt: 1
        )
        await store.save(record)
        let loaded = await store.load(key)
        XCTAssertEqual(loaded, record)
        let count = await store.count()
        XCTAssertEqual(count, 1)

        await store.remove(key)
        let afterRemoval = await store.count()
        XCTAssertEqual(afterRemoval, 0)
    }

    func testPurgeDropsOnlyRecordsOlderThanTheCutoff() async {
        let store = InMemoryEffectStore()
        for (index, tick) in [1, 5, 9].enumerated() {
            await store.save(EffectRecord(
                key: IdempotencyKey("k-\(index)"),
                fingerprint: chargePayload.fingerprint,
                state: .completed(chargeResult),
                recordedAt: tick
            ))
        }
        let dropped = await store.purge(recordedBefore: 6)
        XCTAssertEqual(dropped, 2)
        let remaining = await store.count()
        XCTAssertEqual(remaining, 1)

        let noneDropped = await store.purge(recordedBefore: 0)
        XCTAssertEqual(noneDropped, 0)
    }
}

final class ScriptedEffectExecutorTests: XCTestCase {
    func testFollowsItsScriptThenFallsBackToASyntheticSuccess() async throws {
        let executor = ScriptedEffectExecutor(steps: [
            .succeed(chargeResult),
            .fail(.notApplied("refused"))
        ])
        let first = try await executor.perform(chargePayload)
        XCTAssertEqual(first, chargeResult)

        do {
            _ = try await executor.perform(chargePayload)
            XCTFail("expected the scripted failure")
        } catch let failure as EffectFailure {
            XCTAssertEqual(failure.reason, "refused")
        }

        // Script exhausted: a synthetic success keyed to the action, so a demo can
        // keep running without the script having to enumerate every call.
        let third = try await executor.perform(chargePayload)
        XCTAssertEqual(third.body, "ok:charge")

        let calls = await executor.calls()
        XCTAssertEqual(calls, 3)
    }
}

final class EventRecorderTests: XCTestCase {
    func testRecordsEventsInOrder() async {
        let recorder = InMemoryEffectEventRecorder()
        await recorder.record(IdempotencyEvent(sequence: 1, kind: .purged(count: 2)))
        await recorder.record(IdempotencyEvent(sequence: 2, kind: .replayed(key: "k")))
        let events = await recorder.recorded()
        XCTAssertEqual(events.map(\.sequence), [1, 2])
    }
}

// MARK: - The guard

final class IdempotencyGuardTests: XCTestCase {
    func testFirstCallExecutesAndSecondCallReplaysWithoutRunningTheExecutor() async throws {
        let sentry = IdempotencyGuard()
        let executor = succeeding()
        let key = IdempotencyKey.derived(from: chargePayload)

        let first = try await sentry.execute(key: key, payload: chargePayload, using: executor)
        let second = try await sentry.execute(key: key, payload: chargePayload, using: executor)

        XCTAssertEqual(first, .executed(chargeResult))
        XCTAssertEqual(second, .replayed(chargeResult))

        // The claim is "the effect happened once". This is the evidence.
        let calls = await executor.calls()
        XCTAssertEqual(calls, 1)

        let stats = await sentry.statistics()
        XCTAssertEqual(stats.executed, 1)
        XCTAssertEqual(stats.replayed, 1)

        let records = await sentry.recordCount()
        XCTAssertEqual(records, 1)
    }

    func testAnEmptyKeyIsRefused() async {
        let sentry = IdempotencyGuard()
        do {
            _ = try await sentry.execute(key: IdempotencyKey(""), payload: chargePayload, using: succeeding())
            XCTFail("expected an empty-key refusal")
        } catch let error as IdempotencyError {
            XCTAssertEqual(error, .emptyKey)
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testReusingAKeyForADifferentPayloadIsRefused() async throws {
        let sentry = IdempotencyGuard()
        let key = IdempotencyKey("checkout-77")
        _ = try await sentry.execute(key: key, payload: chargePayload, using: succeeding())

        let different = EffectPayload(action: "charge", fields: ["amount": "9900", "currency": "usd"])
        do {
            _ = try await sentry.execute(key: key, payload: different, using: succeeding())
            XCTFail("expected a key-reuse refusal")
        } catch let error as IdempotencyError {
            XCTAssertEqual(error, .keyReuseConflict(key))
        }

        let stats = await sentry.statistics()
        XCTAssertEqual(stats.conflicts, 1)
        XCTAssertEqual(stats.replayed, 0)
    }

    func testAConcurrentDuplicateIsRejectedWhileTheFirstIsStillRunning() async throws {
        let gate = Gate()
        let sentry = IdempotencyGuard()
        let key = IdempotencyKey("charge-42")
        let executor = GatedExecutor(gate: gate, result: chargeResult)

        let running = Task {
            try await sentry.execute(key: key, payload: chargePayload, using: executor)
        }
        await gate.waitUntilEntered()

        let inFlight = await sentry.inFlightCount()
        XCTAssertEqual(inFlight, 1)

        do {
            _ = try await sentry.execute(key: key, payload: chargePayload, using: executor)
            XCTFail("expected an in-flight refusal")
        } catch let error as IdempotencyError {
            XCTAssertEqual(error, .requestInFlight(key))
        }

        await gate.release()
        let outcome = try await running.value
        XCTAssertEqual(outcome, .executed(chargeResult))

        let settled = await sentry.inFlightCount()
        XCTAssertEqual(settled, 0)

        let stats = await sentry.statistics()
        XCTAssertEqual(stats.inFlightRejections, 1)
        XCTAssertEqual(stats.executed, 1)
    }

    func testAFailureThatProvablyDidNotApplyReleasesTheKey() async throws {
        let sentry = IdempotencyGuard()
        let key = IdempotencyKey("charge-51")
        let failing = ScriptedEffectExecutor(steps: [.fail(.notApplied("connection refused"))])

        do {
            _ = try await sentry.execute(key: key, payload: chargePayload, using: failing)
            XCTFail("expected the executor failure to surface")
        } catch let failure as EffectFailure {
            XCTAssertEqual(failure.mode, .notApplied)
        }

        // Nothing happened, so the same key may genuinely be tried again.
        let retry = try await sentry.execute(key: key, payload: chargePayload, using: succeeding())
        XCTAssertEqual(retry, .executed(chargeResult))

        let stats = await sentry.statistics()
        XCTAssertEqual(stats.failures, 1)
        XCTAssertEqual(stats.executed, 1)
    }

    func testAnIndeterminateFailureFreezesTheKeyUntilItIsResolved() async throws {
        let sentry = IdempotencyGuard()
        let key = IdempotencyKey("charge-52")
        let failing = ScriptedEffectExecutor(steps: [.fail(.indeterminate("gateway timeout"))])

        do {
            _ = try await sentry.execute(key: key, payload: chargePayload, using: failing)
            XCTFail("expected the executor failure to surface")
        } catch let failure as EffectFailure {
            XCTAssertEqual(failure.mode, .indeterminate)
        }

        let neverRun = succeeding()
        do {
            _ = try await sentry.execute(key: key, payload: chargePayload, using: neverRun)
            XCTFail("expected the retry to be blocked")
        } catch let error as IdempotencyError {
            XCTAssertEqual(error, .indeterminateOutcome(key))
        }
        let calls = await neverRun.calls()
        XCTAssertEqual(calls, 0)

        let stats = await sentry.statistics()
        XCTAssertEqual(stats.indeterminateBlocks, 1)
    }

    func testAnUnclassifiedErrorIsTreatedAsIndeterminate() async {
        let sentry = IdempotencyGuard()
        let key = IdempotencyKey("charge-53")

        do {
            _ = try await sentry.execute(key: key, payload: chargePayload, using: UnclassifiedExecutor())
            XCTFail("expected the wrapped failure to surface")
        } catch let failure as EffectFailure {
            XCTAssertEqual(failure.mode, .indeterminate)
            XCTAssertEqual(failure.reason, "PlainError()")
        } catch {
            XCTFail("unexpected error: \(error)")
        }

        do {
            _ = try await sentry.execute(key: key, payload: chargePayload, using: succeeding())
            XCTFail("expected the retry to be blocked")
        } catch let error as IdempotencyError {
            XCTAssertEqual(error, .indeterminateOutcome(key))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testResolvingAsNotAppliedReleasesTheKeyForARealRetry() async throws {
        let sentry = IdempotencyGuard()
        let key = IdempotencyKey("charge-54")
        let failing = ScriptedEffectExecutor(steps: [.fail(.indeterminate("gateway timeout"))])
        _ = try? await sentry.execute(key: key, payload: chargePayload, using: failing)

        try await sentry.resolve(key: key, as: .notApplied)
        let retry = try await sentry.execute(key: key, payload: chargePayload, using: succeeding())
        XCTAssertEqual(retry, .executed(chargeResult))

        let stats = await sentry.statistics()
        XCTAssertEqual(stats.resolutions, 1)
    }

    func testResolvingAsAppliedMakesFurtherAttemptsReplayTheReconciledResult() async throws {
        let sentry = IdempotencyGuard()
        let key = IdempotencyKey("charge-55")
        let failing = ScriptedEffectExecutor(steps: [.fail(.indeterminate("gateway timeout"))])
        _ = try? await sentry.execute(key: key, payload: chargePayload, using: failing)

        let reconciled = EffectResult(body: "receipt-recovered")
        try await sentry.resolve(key: key, as: .applied(reconciled), now: 3)

        let neverRun = succeeding()
        let outcome = try await sentry.execute(key: key, payload: chargePayload, using: neverRun)
        XCTAssertEqual(outcome, .replayed(reconciled))
        let calls = await neverRun.calls()
        XCTAssertEqual(calls, 0)
    }

    func testResolvingAnUnknownKeyIsRefused() async {
        let sentry = IdempotencyGuard()
        do {
            try await sentry.resolve(key: IdempotencyKey("nothing-here"), as: .notApplied)
            XCTFail("expected an unknown-key refusal")
        } catch let error as IdempotencyError {
            XCTAssertEqual(error, .unknownKey(IdempotencyKey("nothing-here")))
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testRetentionForgetsAKeyOnlyOnceTheWindowHasFullyPassed() async throws {
        let sentry = IdempotencyGuard(retention: RetentionWindow(10))
        let key = IdempotencyKey("charge-56")
        let executor = ScriptedEffectExecutor(steps: [
            .succeed(chargeResult),
            .succeed(EffectResult(body: "receipt-2"))
        ])

        _ = try await sentry.execute(key: key, payload: chargePayload, now: 0, using: executor)

        // Tick 10 is the boundary: the record is exactly at the edge and survives.
        let atBoundary = try await sentry.execute(key: key, payload: chargePayload, now: 10, using: executor)
        XCTAssertEqual(atBoundary, .replayed(chargeResult))

        // One tick past it, the record is gone and the effect is allowed to run again.
        let pastBoundary = try await sentry.execute(key: key, payload: chargePayload, now: 11, using: executor)
        XCTAssertEqual(pastBoundary, .executed(EffectResult(body: "receipt-2")))

        let stats = await sentry.statistics()
        XCTAssertEqual(stats.purged, 1)
        XCTAssertEqual(stats.executed, 2)
    }

    func testAnUnlimitedWindowNeverPurges() async throws {
        let sentry = IdempotencyGuard()
        let key = IdempotencyKey("charge-57")
        _ = try await sentry.execute(key: key, payload: chargePayload, now: 0, using: succeeding())

        let purged = await sentry.purgeExpired(now: Int.max - 1)
        XCTAssertEqual(purged, 0)

        let outcome = try await sentry.execute(key: key, payload: chargePayload, now: 9_999, using: succeeding())
        XCTAssertEqual(outcome, .replayed(chargeResult))
    }

    func testPurgingWithNothingExpiredReportsZero() async throws {
        let sentry = IdempotencyGuard(retention: RetentionWindow(10))
        _ = try await sentry.execute(
            key: IdempotencyKey("charge-58"),
            payload: chargePayload,
            now: 5,
            using: succeeding()
        )
        let purged = await sentry.purgeExpired(now: 6)
        XCTAssertEqual(purged, 0)
    }

    func testTheAuditTrailRecordsEveryDecisionInOrder() async throws {
        let recorder = InMemoryEffectEventRecorder()
        let sentry = IdempotencyGuard(recorder: recorder)
        let key = IdempotencyKey("charge-59")

        _ = try await sentry.execute(key: key, payload: chargePayload, using: succeeding())
        _ = try await sentry.execute(key: key, payload: chargePayload, using: succeeding())

        let events = await recorder.recorded()
        XCTAssertEqual(events.map(\.sequence), [1, 2, 3])
        XCTAssertEqual(events[0].kind, .reserved(key: key.raw))
        XCTAssertEqual(events[1].kind, .executed(key: key.raw))
        XCTAssertEqual(events[2].kind, .replayed(key: key.raw))
    }

    func testASamplingRetryUsesADistinctKeyAndSoIsNotReplayed() async throws {
        let sentry = IdempotencyGuard()
        let executor = ScriptedEffectExecutor(steps: [
            .succeed(EffectResult(body: "not json")),
            .succeed(EffectResult(body: #"{"ok":true}"#))
        ])

        let first = try await sentry.execute(
            key: .derived(from: chargePayload, scope: .perAttempt(1)),
            payload: chargePayload,
            using: executor
        )
        let second = try await sentry.execute(
            key: .derived(from: chargePayload, scope: .perAttempt(2)),
            payload: chargePayload,
            using: executor
        )

        XCTAssertEqual(first.result.body, "not json")
        XCTAssertEqual(second.result.body, #"{"ok":true}"#)
        XCTAssertFalse(second.wasReplayed)
        let calls = await executor.calls()
        XCTAssertEqual(calls, 2)
    }
}

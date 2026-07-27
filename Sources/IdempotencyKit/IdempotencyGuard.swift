/// Makes a side effect safe to retry.
///
/// The contract is narrow on purpose: for one key, the executor runs **at most once**.
/// A duplicate is answered from the record; a concurrent duplicate is refused; a
/// duplicate whose payload disagrees with the record is refused; and a duplicate whose
/// predecessor may or may not have applied is refused until someone says which.
///
/// What this does *not* own is as deliberate. It never retries — `RetryPolicyKit`
/// decides when to try again, and this decides whether trying again is safe. It never
/// caches reads — `ResponseCacheKit` does that, and a cache that misses is harmless
/// while a guard that misses charges the card twice.
public actor IdempotencyGuard {
    private let store: any EffectStore
    private let retention: RetentionWindow
    private let recorder: (any EffectEventRecording)?

    /// Keys currently executing. Held here rather than in the store because the store
    /// is behind an `await`: a reservation written there would leave a window in which
    /// a second caller reads "not present" before the first writes. Checking and
    /// claiming in one uninterrupted actor turn is what makes the rejection exact.
    private var inFlight: Set<IdempotencyKey> = []

    private var stats = IdempotencyStats()
    private var sequence = 0

    public init(
        store: any EffectStore = InMemoryEffectStore(),
        retention: RetentionWindow = .unlimited,
        recorder: (any EffectEventRecording)? = nil
    ) {
        self.store = store
        self.retention = retention
        self.recorder = recorder
    }

    /// Runs `executor` for `key`, or returns what running it produced the first time.
    ///
    /// - Parameter now: a logical tick, used only for retention. Never read from a clock.
    public func execute(
        key: IdempotencyKey,
        payload: EffectPayload,
        now: Int = 0,
        using executor: any EffectExecuting
    ) async throws -> EffectOutcome {
        guard !key.raw.isEmpty else {
            throw IdempotencyError.emptyKey
        }
        guard !inFlight.contains(key) else {
            stats.inFlightRejections += 1
            await emit(.rejectedInFlight(key: key.raw))
            throw IdempotencyError.requestInFlight(key)
        }
        inFlight.insert(key)
        defer { inFlight.remove(key) }

        if let settled = try await replayIfSettled(key: key, payload: payload, now: now) {
            return settled
        }
        await emit(.reserved(key: key.raw))
        return try await perform(key: key, payload: payload, now: now, using: executor)
    }

    /// Settles a key frozen by an indeterminate failure, once its real outcome is known.
    public func resolve(key: IdempotencyKey, as resolution: EffectResolution, now: Int = 0) async throws {
        guard let record = await store.load(key) else {
            throw IdempotencyError.unknownKey(key)
        }
        switch resolution {
        case .applied(let result):
            let settled = EffectRecord(
                key: key,
                fingerprint: record.fingerprint,
                state: .completed(result),
                recordedAt: now
            )
            await store.save(settled)
        case .notApplied:
            await store.remove(key)
        }
        stats.resolutions += 1
        await emit(.resolved(key: key.raw, applied: resolution.isApplied))
    }

    /// Drops records older than the retention window, returning how many were dropped.
    @discardableResult
    public func purgeExpired(now: Int) async -> Int {
        guard !retention.isUnlimited else {
            return 0
        }
        let removed = await store.purge(recordedBefore: now - retention.ticks)
        guard removed > 0 else {
            return 0
        }
        stats.purged += removed
        await emit(.purged(count: removed))
        return removed
    }

    public func statistics() -> IdempotencyStats {
        stats
    }

    public func inFlightCount() -> Int {
        inFlight.count
    }

    public func recordCount() async -> Int {
        await store.count()
    }

    // MARK: - Private

    /// Returns a replayed outcome when the key is already settled, `nil` when the
    /// executor should run, and throws when the guard cannot answer safely.
    private func replayIfSettled(key: IdempotencyKey, payload: EffectPayload, now: Int) async throws -> EffectOutcome? {
        await purgeExpired(now: now)
        guard let record = await store.load(key) else {
            return nil
        }
        guard record.fingerprint == payload.fingerprint else {
            stats.conflicts += 1
            await emit(.conflict(key: key.raw))
            throw IdempotencyError.keyReuseConflict(key)
        }
        switch record.state {
        case .completed(let result):
            stats.replayed += 1
            await emit(.replayed(key: key.raw))
            return .replayed(result)
        case .failed(_, .indeterminate):
            stats.indeterminateBlocks += 1
            await emit(.blockedIndeterminate(key: key.raw))
            throw IdempotencyError.indeterminateOutcome(key)
        case .failed(_, .notApplied):
            await store.remove(key)
            return nil
        }
    }

    private func perform(
        key: IdempotencyKey,
        payload: EffectPayload,
        now: Int,
        using executor: any EffectExecuting
    ) async throws -> EffectOutcome {
        do {
            let result = try await executor.perform(payload)
            let record = EffectRecord(
                key: key,
                fingerprint: payload.fingerprint,
                state: .completed(result),
                recordedAt: now
            )
            await store.save(record)
            stats.executed += 1
            await emit(.executed(key: key.raw))
            return .executed(result)
        } catch let failure as EffectFailure {
            throw await settle(failure, key: key, payload: payload, now: now)
        } catch {
            // Unclassified, so not evidence that nothing happened. Freeze the key
            // rather than let an optimistic retry duplicate the effect.
            let failure = EffectFailure(reason: String(describing: error), mode: .indeterminate)
            throw await settle(failure, key: key, payload: payload, now: now)
        }
    }

    private func settle(
        _ failure: EffectFailure,
        key: IdempotencyKey,
        payload: EffectPayload,
        now: Int
    ) async -> EffectFailure {
        let record = EffectRecord(
            key: key,
            fingerprint: payload.fingerprint,
            state: .failed(reason: failure.reason, mode: failure.mode),
            recordedAt: now
        )
        await store.save(record)
        stats.failures += 1
        await emit(.failed(key: key.raw, mode: failure.mode))
        return failure
    }

    private func emit(_ kind: IdempotencyEvent.Kind) async {
        sequence += 1
        await recorder?.record(IdempotencyEvent(sequence: sequence, kind: kind))
    }
}

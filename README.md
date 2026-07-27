# IdempotencyKit

**At-most-once side effects, under at-least-once delivery.**

An actor-based idempotency guard for Swift. Give it a key and a payload, and the effect
behind it runs **once** — no matter how many times the network, a retry policy, or an
agent loop asks for it again.

```
swift build   ✅  0 warnings, 0 errors
swift test    ✅  38 tests, 0 failures
llvm-cov      ✅  100.00% regions (124) · functions (69) · lines (307)
swiftlint     ✅  0 violations (--strict, 0.63.2)
```

<img src="Screenshots/architecture.svg" width="820" alt="IdempotencyKit architecture">

## The problem

Every reliability layer in an LLM stack makes the same promise: *if it fails, try again*.
`RetryPolicyKit` retries a request. An agent loop re-issues a tool call. A queue redelivers
a message. All of them are correct, and all of them are dangerous the moment the thing being
retried has a side effect — a charge, an email, a row insert, a webhook.

The usual fix is a cache, but a cache is the wrong shape here. A cache that misses is a
slow request. A guard that misses is a second charge.

Three cases are where naive implementations break:

**A duplicate under a used key, with a different body.** Replaying the stored result answers
a question nobody asked. `IdempotencyKit` refuses it.

**A duplicate that arrives while the first is still running.** A store-backed reservation has
a window — you `await` the read, and a second caller slips through before the write lands.
The in-flight set lives on the actor itself, so check-and-claim happens in one uninterrupted
turn and the rejection is exact.

**A failure whose outcome is unknown.** This is the one that costs money. A connection refused
before the request left the process provably did nothing; a timeout *after* it was sent may
well have charged the card. Treating both as retryable is how systems double-charge. The
guard freezes an indeterminate key until something reconciles it, and treats an
*unclassified* error as indeterminate — because an unknown error is not evidence that
nothing happened.

## Install

```swift
.package(url: "https://github.com/rajatslakhina/idempotency-kit.git", from: "1.0.0")
```

```swift
.target(name: "YourTarget", dependencies: ["IdempotencyKit"])
```

## Usage

```swift
import IdempotencyKit

let sentry = IdempotencyGuard()
let payload = EffectPayload(action: "charge", fields: ["amount": "4200", "currency": "usd"])
let key = IdempotencyKey.derived(from: payload)

let first  = try await sentry.execute(key: key, payload: payload, using: paymentExecutor)
let second = try await sentry.execute(key: key, payload: payload, using: paymentExecutor)

first.wasReplayed   // false — the executor ran
second.wasReplayed  // true  — it did not
```

Your executor is the only thing that knows what the effect actually is:

```swift
struct PaymentExecutor: EffectExecuting {
    func perform(_ payload: EffectPayload) async throws -> EffectResult {
        do {
            let receipt = try await gateway.charge(payload.fields)
            return EffectResult(body: receipt.id)
        } catch let error as URLError where error.code == .cannotConnectToHost {
            throw EffectFailure.notApplied("connection refused")   // safe to retry
        } catch {
            throw EffectFailure.indeterminate("\(error)")          // freeze the key
        }
    }
}
```

When a reconciler later learns what really happened:

```swift
try await sentry.resolve(key: key, as: .applied(EffectResult(body: "receipt-7788")))
// or
try await sentry.resolve(key: key, as: .notApplied)   // releases the key for a real retry
```

### Two kinds of retry

A network retry must reuse the key, or the effect happens twice. A *sampling* retry —
re-asking the model because the last answer failed to parse — must not, or the guard
replays the bad answer forever.

```swift
IdempotencyKey.derived(from: payload)                         // k-9738aa3807483e0e
IdempotencyKey.derived(from: payload, scope: .perAttempt(2))  // k-9738aa3807483e0e-a2
```

Derivation is deterministic across processes: fields are serialised in sorted key order
and hashed with FNV-1a, not with Swift's per-process-seeded `Hasher`. The same payload
yields the same key after a crash and restart — which is exactly when it matters.

## Architecture

| Type | Role |
|---|---|
| `IdempotencyGuard` | The actor. Admits, replays, refuses, records. |
| `IdempotencyKey` | Caller-supplied, or derived from the payload. |
| `EffectPayload` | Action plus fields; canonicalised with sorted keys before hashing. |
| `AttemptScope` | `.logical` for network retries, `.perAttempt(n)` for sampling retries. |
| `EffectExecuting` | The seam that performs the real effect. |
| `EffectStore` | The seam that persists records. `InMemoryEffectStore` included. |
| `EffectFailure` / `FailureMode` | Says whether a failure provably did not apply. |
| `EffectOutcome` | `.executed` or `.replayed` — the distinction a meter bills on. |
| `EffectResolution` | How a reconciler settles a frozen key. |
| `RetentionWindow` | How long a key is remembered, in logical ticks. |
| `IdempotencyEvent` | Ordered audit trail with monotonic sequence numbers. |

Time is a caller-supplied `Int` tick, never a clock reading, so a retention boundary is
asserted exactly rather than slept through. Events carry a sequence, never a timestamp,
so two runs of the same scenario produce byte-identical trails.

### What this deliberately does not own

- **Retrying.** `RetryPolicyKit` decides *when* to try again; this decides *whether trying
  again is safe*. Owning both would give you two places to configure one behaviour.
- **Caching reads.** `ResponseCacheKit` does that. A read cache and a write guard have
  opposite failure modes and should not share an implementation.
- **Session dedup.** `RealtimeSessionKit` dedups *inbound* events within one live session.
  This dedups *outbound* effects across processes and restarts.
- **Metering.** `TokenMeterKit` bills what ran. Feed it `outcome.wasReplayed == false` and
  a replay costs nothing, which is the honest number.

## Demo

```bash
swift run IdempotencyDemo
```

<img src="Screenshots/demo.svg" width="820" alt="IdempotencyDemo output">

Five scenarios on real output: a charge retried three times that runs once; a reused key
with a changed amount refused; a concurrent duplicate rejected while the first is still
inside the executor; an indeterminate timeout that blocks the retry, a clean failure that
permits it, and a reconciliation that unblocks the first; and key derivation plus an exact
retention edge at ticks 10 and 11.

## Testing

```bash
swift test --enable-code-coverage
```

38 tests, no sleeps and no wall-clock anywhere in the suite. The concurrency test uses a
signal-based gate so the in-flight rejection is observed at a known moment rather than a
lucky one. 100.00% line, region, and function coverage across all 19 library files that
have executable regions; `EffectStore`, `EffectExecuting`, `EffectEventRecording`, and
`EffectState` are declarations with no executable regions and are omitted by `llvm-cov`.

## Part of a Swift LLM toolkit

Built alongside [ProviderGatewayKit](https://github.com/rajatslakhina/foundation-model-provider-gateway),
[RetryPolicyKit](https://github.com/rajatslakhina/retry-policy-kit),
[ToolRegistryKit](https://github.com/rajatslakhina/tool-registry-kit),
[ResponseCacheKit](https://github.com/rajatslakhina/response-cache-kit),
[BatchInferenceKit](https://github.com/rajatslakhina/batch-inference-kit), and
[RealtimeSessionKit](https://github.com/rajatslakhina/realtime-session-kit).
See them working together in
[llm-ecosystem-demo](https://github.com/rajatslakhina/llm-ecosystem-demo).

## License

MIT

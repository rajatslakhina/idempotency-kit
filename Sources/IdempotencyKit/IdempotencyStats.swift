/// A running tally of what the guard has done.
///
/// `executed` versus `replayed` is the number that pays for the package: every
/// replay is a side effect that did not happen twice, and a provider call not billed.
public struct IdempotencyStats: Sendable, Hashable {
    public var executed = 0
    public var replayed = 0
    public var failures = 0
    public var conflicts = 0
    public var inFlightRejections = 0
    public var indeterminateBlocks = 0
    public var resolutions = 0
    public var purged = 0

    public init() {}
}

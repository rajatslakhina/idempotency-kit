/// Where settled records live between attempts.
///
/// The seam that would be a database in production. Everything the guard needs from
/// storage is here and nothing else, so a Redis or SQL implementation is a small file.
public protocol EffectStore: Sendable {
    func load(_ key: IdempotencyKey) async -> EffectRecord?
    func save(_ record: EffectRecord) async
    func remove(_ key: IdempotencyKey) async
    /// Drops every record older than `tick`, returning how many were dropped.
    func purge(recordedBefore tick: Int) async -> Int
    func count() async -> Int
}

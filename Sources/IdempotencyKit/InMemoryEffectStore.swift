/// A store that keeps records in actor state. The default, and what the tests use.
public actor InMemoryEffectStore: EffectStore {
    private var records: [IdempotencyKey: EffectRecord] = [:]

    public init() {}

    public func load(_ key: IdempotencyKey) -> EffectRecord? {
        records[key]
    }

    public func save(_ record: EffectRecord) {
        records[record.key] = record
    }

    public func remove(_ key: IdempotencyKey) {
        records.removeValue(forKey: key)
    }

    public func purge(recordedBefore tick: Int) -> Int {
        let expired = records.filter { $0.value.recordedAt < tick }.map(\.key)
        for key in expired {
            records.removeValue(forKey: key)
        }
        return expired.count
    }

    public func count() -> Int {
        records.count
    }
}

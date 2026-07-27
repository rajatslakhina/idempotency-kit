/// A deterministic, process-stable 64-bit hash.
///
/// Swift's own `Hasher` is seeded per process, so `"a".hashValue` differs between
/// runs of the same binary. An idempotency key derived from a payload must survive
/// a process restart — a retry after a crash is exactly the case the whole package
/// exists for — so the derivation cannot use `Hasher`.
enum FNV1a {
    private static let offsetBasis: UInt64 = 0xcbf2_9ce4_8422_2325
    private static let prime: UInt64 = 0x0000_0100_0000_01b3

    /// Hashes the UTF-8 bytes of `text` with FNV-1a.
    static func hash64(_ text: String) -> UInt64 {
        var hash = offsetBasis
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* prime
        }
        return hash
    }

    /// Lowercase hexadecimal, unpadded — the value is only ever compared, never parsed.
    static func hex(_ value: UInt64) -> String {
        String(value, radix: 16)
    }
}

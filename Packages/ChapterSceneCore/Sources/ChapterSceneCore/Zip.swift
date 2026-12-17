import Foundation

/// Reads entries out of a zip held in memory. Stored and deflated entries only, which is all EPUB allows.
struct ZipArchive {
    struct Entry {
        let method: Int
        let compressed: Int
        let size: Int
        let offset: Int
    }

    static let entryLimit = 8 * 1024 * 1024

    private let bytes: [UInt8]
    private(set) var entries: [String: Entry] = [:]

    init?(_ data: Data) {
        bytes = [UInt8](data)
        guard bytes.count >= 22 else { return nil }
        var end = bytes.count - 22
        let floor = max(0, bytes.count - 22 - 65_535)
        while end >= floor, number(end, 4) != 0x0605_4b50 { end -= 1 }
        guard end >= floor else { return nil }
        var cursor = number(end + 16, 4)
        for _ in 0..<number(end + 10, 2) {
            guard cursor >= 0, cursor + 46 <= bytes.count, number(cursor, 4) == 0x0201_4b50 else { return nil }
            let nameLength = number(cursor + 28, 2)
            guard cursor + 46 + nameLength <= bytes.count else { return nil }
            let name = String(decoding: bytes[cursor + 46..<cursor + 46 + nameLength], as: UTF8.self)
            entries[name] = Entry(method: number(cursor + 10, 2), compressed: number(cursor + 20, 4),
                                  size: number(cursor + 24, 4), offset: number(cursor + 42, 4))
            cursor += 46 + nameLength + number(cursor + 30, 2) + number(cursor + 32, 2)
        }
    }

    private func number(_ at: Int, _ length: Int) -> Int {
        var value = 0
        for index in 0..<length { value |= Int(bytes[at + index]) << (8 * index) }
        return value
    }

    func contents(_ name: String) -> Data? {
        guard let entry = entries[name], entry.size <= Self.entryLimit,
              entry.offset + 30 <= bytes.count, number(entry.offset, 4) == 0x0403_4b50 else { return nil }
        let start = entry.offset + 30 + number(entry.offset + 26, 2) + number(entry.offset + 28, 2)
        guard start + entry.compressed <= bytes.count else { return nil }
        let raw = Array(bytes[start..<start + entry.compressed])
        switch entry.method {
        case 0: return Data(raw)
        case 8: return (try? Inflate.inflate(raw, limit: Self.entryLimit)).map { Data($0) }
        default: return nil
        }
    }
}

import Foundation

/// Raw DEFLATE (RFC 1951) in plain Swift, for EPUB entries. Small on purpose, so it runs under `swift test` on
/// Linux, where there is no Compression framework.
enum Inflate {
    struct Failure: Error {}

    private struct Bits {
        let data: [UInt8]
        var position = 0
        var buffer: UInt32 = 0
        var count = 0

        mutating func read(_ wanted: Int) throws -> Int {
            while count < wanted {
                guard position < data.count else { throw Failure() }
                buffer |= UInt32(data[position]) << UInt32(count)
                position += 1
                count += 8
            }
            let value = Int(buffer & ((1 << UInt32(wanted)) - 1))
            buffer >>= UInt32(wanted)
            count -= wanted
            return value
        }
    }

    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int]

        init(lengths: [Int]) {
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            var offsets = [Int](repeating: 0, count: 16)
            for length in 1..<16 { offsets[length] = offsets[length - 1] + counts[length - 1] }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (symbol, length) in lengths.enumerated() where length > 0 {
                symbols[offsets[length]] = symbol
                offsets[length] += 1
            }
        }

        func decode(_ bits: inout Bits) throws -> Int {
            var code = 0, first = 0, index = 0
            for length in 1..<16 {
                code |= try bits.read(1)
                let count = counts[length]
                if code - first < count { return symbols[index + code - first] }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            throw Failure()
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59,
                                     67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4,
                                      5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385,
                                       513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distanceExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10,
                                        10, 11, 11, 12, 12, 13, 13]

    /// Stops with an error rather than grow past `limit`: an EPUB is untrusted input.
    static func inflate(_ data: [UInt8], limit: Int) throws -> [UInt8] {
        var bits = Bits(data: data)
        var out: [UInt8] = []
        var last = false
        while !last {
            last = try bits.read(1) == 1
            switch try bits.read(2) {
            case 0:
                bits.buffer = 0
                bits.count = 0
                let size = try bits.read(16)
                _ = try bits.read(16)
                guard out.count + size <= limit, bits.position + size <= data.count else { throw Failure() }
                out += data[bits.position..<bits.position + size]
                bits.position += size
            case 1:
                var lengths = [Int](repeating: 8, count: 288)
                for symbol in 144..<256 { lengths[symbol] = 9 }
                for symbol in 256..<280 { lengths[symbol] = 7 }
                try block(&bits, &out, Huffman(lengths: lengths),
                          Huffman(lengths: [Int](repeating: 5, count: 30)), limit)
            case 2:
                let literalCount = try bits.read(5) + 257
                let distanceCount = try bits.read(5) + 1
                let codeCount = try bits.read(4) + 4
                let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
                var codeLengths = [Int](repeating: 0, count: 19)
                for index in 0..<codeCount { codeLengths[order[index]] = try bits.read(3) }
                let codes = Huffman(lengths: codeLengths)
                var lengths: [Int] = []
                while lengths.count < literalCount + distanceCount {
                    let symbol = try codes.decode(&bits)
                    switch symbol {
                    case 0..<16: lengths.append(symbol)
                    case 16:
                        guard let previous = lengths.last else { throw Failure() }
                        for _ in 0..<(try bits.read(2) + 3) { lengths.append(previous) }
                    case 17: for _ in 0..<(try bits.read(3) + 3) { lengths.append(0) }
                    default: for _ in 0..<(try bits.read(7) + 11) { lengths.append(0) }
                    }
                }
                guard lengths.count == literalCount + distanceCount else { throw Failure() }
                try block(&bits, &out, Huffman(lengths: Array(lengths[..<literalCount])),
                          Huffman(lengths: Array(lengths[literalCount...])), limit)
            default:
                throw Failure()
            }
        }
        return out
    }

    private static func block(_ bits: inout Bits, _ out: inout [UInt8], _ literals: Huffman,
                              _ distances: Huffman, _ limit: Int) throws {
        while true {
            let symbol = try literals.decode(&bits)
            if symbol == 256 { return }
            if symbol < 256 {
                guard out.count < limit else { throw Failure() }
                out.append(UInt8(symbol))
                continue
            }
            let code = symbol - 257
            guard code < lengthBase.count else { throw Failure() }
            let length = lengthBase[code] + (try bits.read(lengthExtra[code]))
            let distanceCode = try distances.decode(&bits)
            guard distanceCode < distanceBase.count else { throw Failure() }
            let distance = distanceBase[distanceCode] + (try bits.read(distanceExtra[distanceCode]))
            guard distance <= out.count, out.count + length <= limit else { throw Failure() }
            let start = out.count - distance
            for offset in 0..<length { out.append(out[start + offset]) }
        }
    }
}

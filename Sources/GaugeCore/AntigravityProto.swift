import Foundation

/// Minimal reader for the varint and length-delimited fields in agy usage metadata.
/// Skip fixed-width fields and stop on malformed or unsupported wire types.
struct Proto {
    private let data: Data
    init(_ data: Data) { self.data = data }

    var firstVarint: Int? {
        var cursor = data.startIndex
        return readVarint(&cursor)
    }

    func number(_ field: Int) -> Int? { value(field)?.number }
    func message(_ field: Int) -> Proto? { value(field)?.bytes.map(Proto.init) }

    private func readVarint(_ cursor: inout Int) -> Int? {
        var result = 0
        for shift in stride(from: 0, to: 63, by: 7) {
            guard cursor < data.endIndex else { return nil }
            let byte = data[cursor]
            cursor += 1
            result |= Int(byte & 127) << shift
            if byte < 128 { return result }
        }
        return nil
    }

    private func value(_ field: Int) -> (number: Int?, bytes: Data?)? {
        var cursor = data.startIndex
        while let tag = readVarint(&cursor), tag > 0 {
            let matches = tag >> 3 == field
            switch tag & 7 {
            case 0:
                guard let number = readVarint(&cursor) else { return nil }
                if matches { return (number, nil) }
            case 1: cursor += 8
            case 2:
                guard let size = readVarint(&cursor), size <= data.endIndex - cursor else { return nil }
                if matches { return (nil, data[cursor..<(cursor + size)]) }
                cursor += size
            case 5: cursor += 4
            default: return nil
            }
        }
        return nil
    }
}

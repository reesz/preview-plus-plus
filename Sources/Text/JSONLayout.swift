import Foundation

struct JSONLayout {
    var lines: [String] = []
    var sections: [Int: Int] = [:]

    // Reflow whitespace only. Reserializing a dictionary could reorder fields,
    // lose duplicate keys, round numbers or rewrite escape sequences.
    static func format(_ source: String) -> JSONLayout? {
        let data = Data(source.utf8)
        guard (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil else { return nil }
        var result = JSONLayout()
        var stack = [Int]()
        var line = [UInt8]()
        var quoted = false, escaped = false
        var outputBytes = 0
        func flush() -> Bool {
            outputBytes += line.count
            guard result.lines.count < 100_000, outputBytes <= 12 * 1024 * 1024 else { return false }
            result.lines.append(String(decoding: line, as: UTF8.self))
            line.removeAll(keepingCapacity: true)
            return true
        }
        for byte in data {
            if quoted {
                line.append(byte)
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { quoted = false }
                continue
            }
            switch byte {
            case 9, 10, 13, 32: continue
            case 34: quoted = true; line.append(byte)
            case 123, 91: // { [
                stack.append(result.lines.count)
                line.append(byte)
                guard flush() else { return nil }
                line = Array(repeating: 32, count: stack.count * 2)
            case 125, 93: // } ]
                guard let start = stack.popLast() else { return nil }
                if line.count == (stack.count + 1) * 2 {
                    // Empty object or array stays inline and has no fold button.
                    line = Array(result.lines.removeLast().utf8)
                } else {
                    guard flush() else { return nil }
                    result.sections[start] = result.lines.count + 1
                    line = Array(repeating: 32, count: stack.count * 2)
                }
                line.append(byte)
            case 44: // comma
                line.append(byte)
                guard flush() else { return nil }
                line = Array(repeating: 32, count: stack.count * 2)
            case 58: line.append(contentsOf: [58, 32])
            default: line.append(byte)
            }
        }
        guard !quoted, stack.isEmpty, flush() else { return nil }
        return result
    }
}

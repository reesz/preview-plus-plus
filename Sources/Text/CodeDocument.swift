import Foundation

struct CodeDocument {
    let original: String
    let isJSON: Bool
    let formatted: Bool
    let lines: [String]
    // A start line maps to the first line after its indented children.
    let sections: [Int: Int]

    init(url: URL, pretty: Bool = true) throws {
        let isJSON = url.pathExtension.lowercased() == "json" ||
            Bundle.main.bundleIdentifier?.hasPrefix("local.macos-ext-previews.json.") == true
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let limit = 4 * 1024 * 1024
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
        guard var source = String(data: data, encoding: utf16 ? .utf16 : .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        if source.first == "\u{feff}" { source.removeFirst() }
        try self.init(source: source, isJSON: isJSON, pretty: pretty)
    }

    init(source: String, isJSON: Bool, pretty: Bool) throws {
        self.original = source
        self.isJSON = isJSON
        if isJSON, pretty, let layout = JSONLayout.format(source) {
            lines = layout.lines
            sections = layout.sections
            formatted = true
            return
        }
        formatted = false
        let rows = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard rows.count <= 100_000 else { throw CocoaError(.fileReadTooLarge) }
        lines = rows.map(String.init)
        if isJSON { sections = [:]; return }
        var stack: [(index: Int, indent: Int)] = []
        var ranges: [Int: Int] = [:]
        var previous: (index: Int, indent: Int)?
        for (i, line) in lines.enumerated() {
            let content = line.drop(while: { $0 == " " || $0 == "\t" })
            guard let first = content.first, first != "#" else { continue }
            let indent = line.utf8.count - content.utf8.count
            while let top = stack.last, top.indent >= indent {
                ranges[top.index] = i
                stack.removeLast()
            }
            if let previous, previous.indent < indent { stack.append(previous) }
            previous = (i, indent)
        }
        for item in stack { ranges[item.index] = lines.count }
        sections = ranges
    }

    func visibleLines(folded: Set<Int>) -> [Int] {
        var result = [Int]()
        var index = 0
        while index < lines.count {
            result.append(index)
            index = folded.contains(index) ? sections[index] ?? index + 1 : index + 1
        }
        return result
    }
}

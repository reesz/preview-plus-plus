import AppKit

enum CodeStyle {
    // Match quoted spans before comments, so '#' inside a string stays part of it.
    private static let yamlTokens = try! NSRegularExpression(
        pattern: ##"("(?:\\.|[^"\\])*"|'(?:''|[^'])*')|((?<!\S)#.*)|(^\s*(?:-\s+)?[^#'"\s][^:#]*?(?=:(?:\s|$)))|((?<!\S)[&*!][^\s,\]}]+)|(\b(?:true|false|null|yes|no|[-+]?\d+(?:\.\d+)?)\b)"##,
        options: .caseInsensitive)

    private static let jsonTokens = try! NSRegularExpression(
        pattern: ##"("(?:\\.|[^"\\])*")(?=\s*:)|("(?:\\.|[^"\\])*")|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|(true|false)|(null)"##)

    static func style(_ line: String, font: NSFont, json: Bool, paper: Bool = false) -> NSMutableAttributedString {
        let normal = paper ? NSColor.black : .labelColor
        let result = NSMutableAttributedString(string: line, attributes: [.font: font, .foregroundColor: normal])
        guard result.length < 16_384 else { return result }
        let tokens = json ? jsonTokens : yamlTokens
        let colors: [NSColor] = json
            ? [.systemBlue, .systemGreen, .systemPurple, .systemOrange, .systemPink]
            : paper
            ? [.systemGreen, .darkGray, .systemBlue, .systemOrange, .systemPurple]
            : [.systemGreen, .secondaryLabelColor, .systemBlue, .systemOrange, .systemPurple]
        tokens.enumerateMatches(in: line, range: NSRange(location: 0, length: result.length)) { match, _, _ in
            guard let match else { return }
            for i in colors.indices where match.range(at: i + 1).location != NSNotFound {
                let range = match.range(at: i + 1)
                result.addAttribute(.foregroundColor, value: colors[i], range: range)
            }
        }
        return result
    }
}

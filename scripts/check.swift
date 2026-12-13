import Foundation

@main
struct Check {
    static func main() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try "app:\r\n  services:\r\n    - web\r\n  name: café\r\n# note\r\nnext: true".write(to: file, atomically: true, encoding: .utf8)
        let doc = try CodeDocument(url: file)
        precondition(doc.visibleLines(folded: [0]) == [0, 5])
        precondition(doc.visibleLines(folded: [1]) == [0, 1, 3, 4, 5])
        precondition(doc.lines[3] == "  name: café")
        let json = file.appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: json) }
        let input = ##"{"z":[{},{"a":"escaped \"},[","n":1.230e+4}],"z":null,"b":true}"##
        try input.write(to: json, atomically: true, encoding: .utf8)
        let pretty = try CodeDocument(url: json)
        precondition(pretty.formatted && pretty.lines[2] == "    {},")
        precondition(pretty.lines[4].contains(#"escaped \"},["#))
        precondition(pretty.lines[5].contains("1.230e+4"))
        precondition(pretty.visibleLines(folded: [1]) == [0, 1, 8, 9, 10])
        precondition(pretty.lines[8].contains(#""z": null"#))
        let raw = try CodeDocument(url: json, pretty: false)
        precondition(raw.lines == [input])
        try "{bad".write(to: json, atomically: true, encoding: .utf8)
        let invalid = try CodeDocument(url: json)
        precondition(!invalid.formatted && invalid.lines == ["{bad"])
        var flags = [String: String]()
        var fail: String?
        let manager = ExtensionSettings { args in
            let id = args.last!
            if args[0] == "-m" { return "\(flags[id] ?? " ") \(id)(1.0)\n" }
            if id == fail { throw CocoaError(.fileWriteUnknown) }
            flags[id] = ["use": "+", "ignore": "-", "default": " "][args[1]]
            return ""
        }
        let suite = "preview-check-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try manager.initialize(defaults: defaults)
        precondition(flags.count == 8 && flags.values.allSatisfy { $0 == "+" })
        try manager.set(.yaml, enabled: false)
        try manager.initialize(defaults: defaults)
        let model = try manager.states(.model)
        precondition(model == [.enabled, .enabled])
        fail = PreviewFormat.yaml.identifiers.last
        do {
            try manager.set(.yaml, enabled: true)
            fatalError("Expected failed second change")
        } catch is CocoaError {}
        let yaml = try manager.states(.yaml)
        precondition(yaml == [.disabled, .disabled])
        print("Passed JSON formatting, YAML folding and independent extension switches with simulated rollback.")
    }
}

import Foundation

enum PreviewFormat: String, CaseIterable {
    case model = "3mf", yaml = "yaml", json = "json", drawing = "excalidraw"
    var title: String {
        switch self {
        case .yaml: return "YAML / YML"
        case .drawing: return "Excalidraw"
        default: return rawValue.uppercased()
        }
    }
    var summary: String {
        switch self {
        case .model: return "3D preview and thumbnail"
        case .drawing: return "Zoomable drawing and thumbnail"
        default: return "Highlighted text and thumbnail"
        }
    }
    var identifiers: [String] {
        ["preview", "thumbnail"].map { "local.macos-ext-previews.\(rawValue).\($0)" }
    }
}

struct ExtensionSettings {
    enum Election: String { case enabled = "use", disabled = "ignore", automatic = "default" }
    struct Failure: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    var run: ([String]) throws -> String = { arguments in
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure(message: text.isEmpty ? "macOS could not update Quick Look." : text)
        }
        return text
    }

    func read(_ id: String) throws -> Election {
        let output = try run(["-m", "-i", id])
        for line in output.split(separator: "\n") {
            let item = line.trimmingCharacters(in: .whitespaces)
            let prefix = item.prefix(while: { "+-!?= ".contains($0) })
            let name = item.dropFirst(prefix.count).prefix(while: { $0 != "(" && !$0.isWhitespace })
            guard name == id, !prefix.contains("="), !prefix.contains("?") else { continue }
            if prefix.contains("-") { return .disabled }
            if prefix.contains("+") || prefix.contains("!") { return .enabled }
            return .automatic
        }
        throw Failure(message: "macOS hasn’t registered \(id). Run scripts/install.sh, then reopen settings.")
    }

    func states(_ format: PreviewFormat) throws -> [Election] {
        try format.identifiers.map(read)
    }

    func set(_ format: PreviewFormat, enabled: Bool) throws {
        let target: Election = enabled ? .enabled : .disabled
        let old = try states(format)
        var changed: [(String, Election)] = []
        do {
            for (id, previous) in zip(format.identifiers, old) where previous != target {
                _ = try run(["-e", target.rawValue, "-i", id])
                changed.append((id, previous))
                guard try read(id) == target else {
                    throw Failure(message: "macOS didn’t confirm the change. Check Quick Look in System Settings.")
                }
            }
        } catch {
            for (id, previous) in changed.reversed() {
                _ = try? run(["-e", previous.rawValue, "-i", id])
            }
            throw error
        }
    }

    func initialize(defaults: UserDefaults = .standard) throws {
        for format in PreviewFormat.allCases {
            let key = "initialized.\(format.rawValue)"
            guard !defaults.bool(forKey: key) else { continue }
            if try !states(format).contains(.disabled) { try set(format, enabled: true) }
            defaults.set(true, forKey: key)
        }
    }
}

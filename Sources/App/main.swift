import AppKit
import QuickLookUI
import QuickLookThumbnailing
import UniformTypeIdentifiers

func writePNG(_ image: NSImage, to path: String) throws {
    guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
          let data = bitmap.representation(using: .png, properties: [:]) else {
        throw ThreeMFError.invalid("Could not encode the preview image.")
    }
    try data.write(to: URL(fileURLWithPath: path))
}

let arguments = CommandLine.arguments
if arguments.dropFirst().first == "--initialize-extensions" {
    do { try ExtensionSettings().initialize(); exit(0) }
    catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
}
if arguments.count >= 3 && arguments[1].hasPrefix("--") {
    do {
        let url = URL(fileURLWithPath: arguments[2])
        switch arguments[1] {
        case "--inspect", "--render":
            _ = NSApplication.shared
            let start = Date()
            var document = try ThreeMFLoader.load(url: url)
            if arguments.count > 4, let plate = Int(arguments[4]) { document = document.selectingPlate(at: plate) }
            let size = SceneRenderer.dimensions(for: document)
            let report: [String: Any] = ["objects": document.objectCount, "triangles": document.triangleCount,
                "plates": document.plates.map(\.name), "dimensionsMM": [size.x, size.y, size.z],
                "loadSeconds": Date().timeIntervalSince(start)]
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            print(String(decoding: data, as: UTF8.self))
            if arguments[1] == "--render" {
                guard arguments.count >= 4 else { throw ThreeMFError.invalid("Usage: --render FILE OUTPUT.png [PLATE_INDEX]") }
                try writePNG(SceneRenderer.thumbnail(for: document, size: CGSize(width: 1200, height: 1000)), to: arguments[3])
            }
        case "--system-thumbnail":
            guard arguments.count >= 4 else { throw ThreeMFError.invalid("Usage: --system-thumbnail FILE OUTPUT.png") }
            _ = NSApplication.shared
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 512, height: 512), scale: 1, representationTypes: .thumbnail)
            var finished = false
            var failure: Error?
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, error in
                do {
                    if let error { throw error }
                    guard let representation else { throw ThreeMFError.invalid("macOS returned no thumbnail.") }
                    try writePNG(representation.nsImage, to: arguments[3])
                    print("macOS thumbnail saved (representation type \(representation.type.rawValue)).")
                } catch { failure = error }
                finished = true
            }
            let deadline = Date().addingTimeInterval(45)
            while !finished && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
            if let failure { throw failure }
            if !finished { throw ThreeMFError.invalid("macOS did not return a thumbnail within 45 seconds.") }
        default: throw ThreeMFError.invalid("Unknown option: \(arguments[1])")
        }
        exit(0)
    } catch {
        fputs("3MF Preview: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appItem = NSMenuItem(); let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About macOS Previews", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let settings = appMenu.addItem(withTitle: "Preview Settings…", action: #selector(showWelcome), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit macOS Previews", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu; menu.addItem(appItem)
        let fileItem = NSMenuItem(); let fileMenu = NSMenu(title: "File")
        let openItem = fileMenu.addItem(withTitle: "Open…", action: #selector(openFile(_:)), keyEquivalent: "o")
        openItem.target = self
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu; menu.addItem(fileItem)
        NSApp.mainMenu = menu
        if windows.isEmpty { showWelcome() }
        NSApp.activate(ignoringOtherApps: true)
    }

    private var settingsWindow: NSWindow?
    private var toggles: [PreviewFormat: NSButton] = [:]
    private var status: [PreviewFormat: NSTextField] = [:]
    private let queue = DispatchQueue(label: "preview.settings")
    private var busy = false

    func applicationDidBecomeActive(_ notification: Notification) {
        if settingsWindow?.isVisible == true { update() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showWelcome() }
        return true
    }

    @objc func showWelcome() {
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            update()
            return
        }
        let window = makeWindow(title: "macOS Previews", size: NSSize(width: 520, height: 440))
        settingsWindow = window
        window.styleMask.remove(.resizable)
        let title = NSTextField(labelWithString: "Finder previews")
        title.font = .systemFont(ofSize: 23, weight: .semibold)
        let body = NSTextField(labelWithString: "Select a file in Finder and press Space to preview it.")
        body.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [title, body])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        for (index, format) in PreviewFormat.allCases.enumerated() {
            let toggle = NSButton(checkboxWithTitle: format.title,
                                  target: self, action: #selector(change(_:)))
            toggle.tag = index
            toggle.font = .systemFont(ofSize: 14, weight: .semibold)
            toggle.isEnabled = false
            let detail = NSTextField(labelWithString: "Checking extensions…")
            detail.textColor = .secondaryLabelColor
            detail.font = .systemFont(ofSize: 12)
            detail.lineBreakMode = .byTruncatingTail
            toggles[format] = toggle
            status[format] = detail
            let row = NSStackView(views: [toggle, detail])
            toggle.widthAnchor.constraint(equalToConstant: 135).isActive = true
            row.heightAnchor.constraint(equalToConstant: 42).isActive = true
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        let open = NSButton(title: "Open a file…", target: self, action: #selector(openFile(_:)))
        stack.addArrangedSubview(open)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -28),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        window.makeKeyAndOrderFront(nil)
        update()
    }

    @objc private func change(_ button: NSButton) {
        let format = PreviewFormat.allCases[button.tag]
        update(change: (format, button.state != .off))
    }

    private func update(change: (PreviewFormat, Bool)? = nil) {
        guard !busy else { return }
        busy = true
        for button in toggles.values { button.isEnabled = false }
        queue.async {
            let manager = ExtensionSettings()
            let action = Result {
                if let (format, enabled) = change { try manager.set(format, enabled: enabled) }
                else { try manager.initialize() }
            }
            let results = PreviewFormat.allCases.map { format in
                (format, Result { try manager.states(format) })
            }
            DispatchQueue.main.async {
                self.busy = false
                for (format, result) in results {
                    guard let button = self.toggles[format], let label = self.status[format] else { continue }
                    switch result {
                    case .success(let states):
                        let off = states.filter { $0 == .disabled }.count
                        button.allowsMixedState = off == 1
                        button.state = off == 0 ? .on : off == 2 ? .off : .mixed
                        button.isEnabled = true
                        label.stringValue = off == 1 ? "Only one extension enabled" :
                            (off == 2 ? "Off in Finder" : format.summary)
                        label.toolTip = nil
                    case .failure(let error):
                        button.state = .off
                        label.stringValue = "Unavailable · Check Quick Look settings"
                        label.toolTip = error.localizedDescription
                    }
                }
                if change != nil, case .failure(let error) = action, let window = self.settingsWindow {
                    NSAlert(error: error).beginSheetModal(for: window)
                }
            }
        }
    }

    func makeWindow(title: String, size: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title; window.isReleasedWhenClosed = false; window.center()
        windows.append(window)
        NotificationCenter.default.addObserver(self, selector: #selector(closed(_:)), name: NSWindow.willCloseNotification, object: window)
        return window
    }

    @objc private func closed(_ notification: Notification) {
        windows.removeAll { $0 === notification.object as? NSWindow }
    }

    @objc func openFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "3mf") ?? .data, .yaml, .json, UTType(filenameExtension: "excalidraw") ?? .data]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        filenames.forEach { open(URL(fileURLWithPath: $0)) }
        sender.reply(toOpenOrPrint: .success)
    }

    func open(_ url: URL) {
        let controller: NSViewController & QLPreviewingController
        switch url.pathExtension.lowercased() {
        case "yaml", "yml", "json": controller = CodePreviewViewController()
        case "excalidraw": controller = DrawingPreviewViewController()
        default: controller = PreviewViewController()
        }
        let window = makeWindow(title: url.lastPathComponent, size: NSSize(width: 900, height: 700))
        window.contentViewController = controller
        window.makeKeyAndOrderFront(nil)
        controller.preparePreviewOfFile?(at: url) { error in
            if let error { let alert = NSAlert(error: error); alert.beginSheetModal(for: window) }
        }
    }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()

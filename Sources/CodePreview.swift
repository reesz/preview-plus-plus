import AppKit
import QuickLookUI

private final class CodeView: NSView {
    weak var search: NSSearchField?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "f", let search {
            window?.makeFirstResponder(search)
            search.selectText(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@objc(CodePreviewViewController)
final class CodePreviewViewController: NSViewController, QLPreviewingController,
                                       NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let table = NSTableView()
    private let search = NSSearchField()
    private let mode = NSButton(title: "Raw", target: nil, action: nil)
    private let count = NSTextField(labelWithString: "")
    private var document: CodeDocument?
    private var visible = [Int]()
    private var folded = Set<Int>()
    private var hits = [Int]()
    private var current = 0
    private var request = UUID()
    private let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    override func loadView() {
        preferredContentSize = NSSize(width: 840, height: 600)
        let container = CodeView(frame: NSRect(origin: .zero, size: preferredContentSize))
        view = container
        container.search = search
        search.placeholderString = "Find in YAML  ⌘F"
        search.sendsWholeSearchString = true
        search.delegate = self
        search.target = self
        search.action = #selector(nextHit)
        count.textColor = .secondaryLabelColor
        count.font = .systemFont(ofSize: 12)
        let previous = NSButton(title: "↑", target: self, action: #selector(previousHit))
        let next = NSButton(title: "↓", target: self, action: #selector(nextHit))
        previous.toolTip = "Previous matching line"
        next.toolTip = "Next matching line"
        let expand = NSButton(title: "Expand all", target: self, action: #selector(expandAll))
        mode.isHidden = true
        mode.target = self
        mode.action = #selector(toggleJSONFormatting)
        let bar = NSStackView(views: [expand, mode, NSView(), count, search, previous, next])
        bar.spacing = 6
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.documentView = table
        table.headerView = nil
        table.rowHeight = 21
        table.intercellSpacing = .zero
        for (name, width) in [("line", 86.0), ("source", 800.0)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(name))
            column.maxWidth = 40_000_000
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .noColumnAutoresizing
        for subview in [bar, scroll] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            search.widthAnchor.constraint(equalToConstant: 205),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        load(url, pretty: true, handler: handler)
    }

    @objc private func toggleJSONFormatting() {
        guard let document else { return }
        load(nil, pretty: !document.formatted) { _ in self.mode.isEnabled = true }
    }

    private func load(_ url: URL?, pretty: Bool, handler: @escaping (Error?) -> Void) {
        _ = view
        mode.isEnabled = false
        let id = UUID()
        request = id
        let original = document?.original
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = Result {
                if let url { return try CodeDocument(url: url, pretty: pretty) }
                guard let original else { throw CocoaError(.fileReadUnknown) }
                return try CodeDocument(source: original, isJSON: true, pretty: pretty)
            }
            DispatchQueue.main.async {
                guard self.request == id else { handler(CocoaError(.userCancelled)); return }
                do {
                    let doc = try loaded.get()
                    self.mode.isHidden = !doc.isJSON || (pretty && !doc.formatted)
                    self.mode.isEnabled = true
                    self.mode.title = doc.formatted ? "Raw" : "Format"
                    self.search.placeholderString = doc.isJSON ? "Find in JSON  ⌘F" : "Find in YAML  ⌘F"
                    self.document = doc
                    self.folded.removeAll()
                    self.search.stringValue = ""
                    self.hits = []
                    let width = doc.lines.map { $0.utf16.count }.max() ?? 0
                    self.table.tableColumns[1].width = max(800, CGFloat(width) * 14 + 32)
                    self.reload()
                    self.table.scroll(.zero)
                    handler(nil)
                } catch { handler(error) }
            }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let doc = document, visible.indices.contains(row) else { return nil }
        let index = visible[row]
        if column?.identifier.rawValue == "line" {
            let canFold = doc.sections[index] != nil
            let arrow = canFold ? (folded.contains(index) ? "▸" : "▾") : " "
            let button = NSButton(title: "\(index + 1) \(arrow)", target: self, action: #selector(toggle(_:)))
            button.isBordered = false
            button.alignment = .right
            button.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            button.contentTintColor = .secondaryLabelColor
            button.tag = index
            button.isEnabled = canFold
            return button
        }
        let text = CodeStyle.style(doc.lines[index], font: font, json: doc.isJSON)
        if folded.contains(index) {
            let suffix = doc.formatted ? String(doc.lines[doc.sections[index]! - 1].drop(while: { $0 == " " })) : ""
            text.append(NSAttributedString(string: " … " + suffix, attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
        }
        if !search.stringValue.isEmpty {
            let span = (text.string as NSString).range(of: search.stringValue, options: .caseInsensitive)
            if span.location != NSNotFound {
                let active = hits.indices.contains(current) && hits[current] == index
                text.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(active ? 0.65 : 0.25), range: span)
            }
        }
        let label = NSTextField(labelWithAttributedString: text)
        label.isSelectable = true
        label.usesSingleLineMode = true
        return label
    }

    @objc private func toggle(_ sender: NSButton) {
        if !folded.insert(sender.tag).inserted { folded.remove(sender.tag) }
        reload()
    }
    @objc private func expandAll() { folded.removeAll(); reload() }
    private func reload() {
        visible = document?.visibleLines(folded: folded) ?? []
        table.reloadData()
        count.stringValue = search.stringValue.isEmpty ? "\(document?.lines.count ?? 0) lines" :
            (hits.isEmpty ? "No matches" : "\(current + 1) of \(hits.count)")
    }
    func controlTextDidChange(_ notification: Notification) {
        let term = search.stringValue
        guard let doc = document else { return }
        hits = term.isEmpty ? [] : doc.lines.indices.filter {
            doc.lines[$0].range(of: term, options: .caseInsensitive) != nil
        }
        current = 0
        reveal()
    }
    @objc private func nextHit() { move(1) }
    @objc private func previousHit() { move(-1) }
    private func move(_ step: Int) {
        guard !hits.isEmpty else { return }
        current = (current + step + hits.count) % hits.count
        reveal()
    }
    private func reveal() {
        guard let doc = document, hits.indices.contains(current) else { reload(); return }
        let line = hits[current]
        folded = folded.filter { !($0 < line && line < (doc.sections[$0] ?? 0)) }
        reload()
        if let row = visible.firstIndex(of: line) { table.scrollRowToVisible(row) }
    }
}

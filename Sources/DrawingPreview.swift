import AppKit
import QuickLookUI

private final class Canvas: NSView {
    override var isFlipped: Bool { true }
    var drawing: Drawing?
    private var zoom: CGFloat = 1
    private var pan = CGPoint.zero
    private var last = CGPoint.zero
    override func draw(_ dirtyRect: NSRect) { drawing?.draw(in: bounds, zoom: zoom, pan: pan) }

    @objc func fit() { zoom = 1; pan = .zero; needsDisplay = true }
    @objc func enlarge() { scale(by: 1.4) }
    @objc func shrink() { scale(by: 1 / 1.4) }
    private func scale(by factor: CGFloat, around location: CGPoint? = nil) {
        let next = max(0.1, min(64, zoom * factor))
        let dx = (location?.x ?? bounds.midX) - bounds.midX
        let dy = (location?.y ?? bounds.midY) - bounds.midY
        pan.x = dx + (pan.x - dx) * next / zoom
        pan.y = dy + (pan.y - dy) * next / zoom
        zoom = next
        needsDisplay = true
    }
    override func mouseDown(with event: NSEvent) {
        last = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 { fit() }
    }
    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        pan.x += point.x - last.x
        pan.y += point.y - last.y
        last = point
        needsDisplay = true
    }
    override func magnify(with event: NSEvent) {
        scale(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil))
    }
    override func scrollWheel(with event: NSEvent) {
        let speed: CGFloat = event.hasPreciseScrollingDeltas ? 0.008 : 0.12
        scale(by: exp(event.scrollingDeltaY * speed), around: convert(event.locationInWindow, from: nil))
    }
}

@objc(DrawingPreviewViewController)
final class DrawingPreviewViewController: NSViewController, QLPreviewingController {
    private let canvas = Canvas()
    private var request = UUID()

    override func loadView() {
        preferredContentSize = NSSize(width: 900, height: 640)
        view = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
        let help = NSTextField(labelWithString: "Drag to pan · Scroll or pinch to zoom")
        help.textColor = .secondaryLabelColor
        help.font = .systemFont(ofSize: 12)
        help.lineBreakMode = .byTruncatingTail
        help.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = NSStackView(views: [help, NSView(),
            NSButton(title: "−", target: canvas, action: #selector(Canvas.shrink)),
            NSButton(title: "+", target: canvas, action: #selector(Canvas.enlarge)),
            NSButton(title: "Fit", target: canvas, action: #selector(Canvas.fit))])
        for item in [canvas, bar] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: view.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -8),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8)
        ])
    }

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        _ = view
        let id = UUID()
        request = id
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Drawing(url: url) }
            DispatchQueue.main.async {
                guard self.request == id else { handler(CocoaError(.userCancelled)); return }
                do {
                    self.canvas.drawing = try result.get()
                    self.canvas.fit()
                    handler(nil)
                } catch { handler(error) }
            }
        }
    }
}

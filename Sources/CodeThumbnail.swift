import AppKit
import QuickLookThumbnailing

@objc(CodeThumbnailProvider)
final class CodeThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        do {
            let document = try CodeDocument(url: request.fileURL)
            let lines = document.lines.prefix(19)
            let size = request.maximumSize
            let scale = min(size.width / 400, size.height / 500)
            let reply = QLThumbnailReply(contextSize: CGSize(width: 400 * scale, height: 500 * scale),
                                         currentContextDrawing: {
                guard let context = NSGraphicsContext.current?.cgContext else { return false }
                context.scaleBy(x: scale, y: scale)
                NSColor.white.setFill()
                NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 400, height: 500), xRadius: 18, yRadius: 18).fill()
                NSColor(srgbRed: 0.13, green: 0.31, blue: 0.56, alpha: 1).setFill()
                NSRect(x: 0, y: 434, width: 400, height: 52).fill()
                ((document.isJSON ? "JSON" : "YAML") as NSString).draw(at: NSPoint(x: 18, y: 442),
                    withAttributes: [.font: NSFont.boldSystemFont(ofSize: 28), .foregroundColor: NSColor.white])
                NSRect(x: 16, y: 12, width: 368, height: 410).clip()
                let font = NSFont.monospacedSystemFont(ofSize: 15, weight: .medium)
                for (i, line) in lines.enumerated() {
                    CodeStyle.style(String(line.prefix(60)), font: font, json: document.isJSON, paper: true)
                        .draw(at: NSPoint(x: 18, y: 402 - i * 21))
                }
                return true
            })
            handler(reply, nil)
        } catch { handler(nil, error) }
    }
}

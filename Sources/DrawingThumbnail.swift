import AppKit
import QuickLookThumbnailing

@objc(DrawingThumbnailProvider)
final class DrawingThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        do {
            let drawing = try Drawing(url: request.fileURL)
            let size = request.maximumSize
            let reply = QLThumbnailReply(contextSize: size, drawing: { context in
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                context.translateBy(x: 0, y: size.height)
                context.scaleBy(x: 1, y: -1)
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                drawing.draw(in: CGRect(origin: .zero, size: size))
                return true
            })
            handler(reply, nil)
        } catch { handler(nil, error) }
    }
}

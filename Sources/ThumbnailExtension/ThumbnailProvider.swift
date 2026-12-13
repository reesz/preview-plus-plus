import AppKit
import QuickLookThumbnailing

@objc(ThumbnailProvider)
final class ThumbnailProvider: QLThumbnailProvider {
    // Serial rendering avoids a burst of Finder requests creating many Metal contexts at once.
    private static let renderQueue = DispatchQueue(label: "app.3mf-preview.thumbnails", qos: .userInitiated)

    override func provideThumbnail(for request: QLFileThumbnailRequest,
                                   _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        Self.renderQueue.async {
            do {
                let size = request.maximumSize
                let image: NSImage
                if let embedded = try ThreeMFLoader.embeddedThumbnail(url: request.fileURL) {
                    image = embedded
                } else {
                    let document = try ThreeMFLoader.load(url: request.fileURL)
                    let pixelSize = CGSize(width: size.width * request.scale, height: size.height * request.scale)
                    image = SceneRenderer.thumbnail(for: document, size: pixelSize)
                }
                guard image.size.width > 0, image.size.height > 0 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let reply = QLThumbnailReply(contextSize: size, currentContextDrawing: {
                    let scale = min(size.width / image.size.width, size.height / image.size.height)
                    let imageSize = NSSize(width: image.size.width * scale, height: image.size.height * scale)
                    let rect = NSRect(x: (size.width - imageSize.width) / 2,
                                      y: (size.height - imageSize.height) / 2,
                                      width: imageSize.width, height: imageSize.height)
                    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                               respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high])
                    return true
                })
                handler(reply, nil)
            } catch {
                handler(nil, error)
            }
        }
    }
}

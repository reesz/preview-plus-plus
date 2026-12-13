import AppKit
import ImageIO

private typealias Fields = [String: Any]
private extension Dictionary where Key == String, Value == Any {
    func number(_ key: String, _ fallback: CGFloat = 0) -> CGFloat {
        guard let value = self[key] as? NSNumber else { return fallback }
        return Swift.max(-10_000_000, Swift.min(10_000_000, CGFloat(value.doubleValue)))
    }
    func color(_ key: String, _ fallback: NSColor) -> NSColor {
        guard var value = self[key] as? String else { return fallback }
        if value == "transparent" { return .clear }
        if value.hasPrefix("#") { value.removeFirst() }
        if value.count == 3 { value = value.map { "\($0)\($0)" }.joined() }
        if value.count == 6 { value += "ff" }
        guard value.count == 8, let n = UInt32(value, radix: 16) else { return fallback }
        func channel(_ shift: Int) -> CGFloat { CGFloat((n >> shift) & 255) / 255 }
        return NSColor(srgbRed: channel(24), green: channel(16), blue: channel(8), alpha: channel(0))
    }
}

struct Drawing {
    private struct Element {
        let data: Fields
        let type: String
        let frame: CGRect
        let points: [CGPoint]
        let transform: CGAffineTransform
        let bounds: CGRect

        init(_ fields: Fields) {
            data = fields
            type = fields["type"] as? String ?? ""
            let raw = fields["points"] as? [[Double]] ?? []
            let vertices = raw.compactMap { pair -> CGPoint? in
                guard pair.count >= 2, abs(pair[0]) <= 1e7, abs(pair[1]) <= 1e7 else { return nil }
                return CGPoint(x: pair[0], y: pair[1])
            }
            points = vertices
            var box = CGRect(x: 0, y: 0, width: fields.number("width"), height: fields.number("height")).standardized
            if let first = vertices.first {
                box = CGRect(origin: first, size: .zero)
                for point in vertices { box = box.union(CGRect(origin: point, size: .zero)) }
            }
            frame = box
            let matrix = CGAffineTransform(translationX: fields.number("x") + box.midX, y: fields.number("y") + box.midY)
                .rotated(by: fields.number("angle")).translatedBy(x: -box.midX, y: -box.midY)
            transform = matrix
            let pad = max(2, min(fields.number("strokeWidth", 1), 100))
            bounds = box.applying(matrix).insetBy(dx: -pad, dy: -pad)
        }

        func paint(in context: CGContext, images: [String: NSImage]) {
            context.saveGState()
            defer { context.restoreGState() }
            context.concatenate(transform)
            context.setAlpha(max(0, min(100, data.number("opacity", 100))) / 100)
            let stroke = data.color("strokeColor", .black)
            let width = min(100, max(0.1, data.number("strokeWidth", 1)))
            let fill = data.color("backgroundColor", .clear)
            let path = NSBezierPath()
            let box = frame
            switch type {
            case "text":
                let size = max(1, min(2048, data.number("fontSize", 20)))
                let family = data.number("fontFamily")
                let font: NSFont
                switch family {
                case 1, 5: font = NSFont(name: "Noteworthy-Bold", size: size * 0.9) ?? .systemFont(ofSize: size)
                case 3, 8: font = .monospacedSystemFont(ofSize: size, weight: .regular)
                default: font = .systemFont(ofSize: size)
                }
                let lineHeight = size * min(5, max(0.5, data.number("lineHeight", 1.25)))
                let text = data["text"] as? String ?? data["originalText"] as? String ?? ""
                for (i, line) in text.components(separatedBy: "\n").enumerated() where !line.isEmpty {
                    let label = NSAttributedString(string: line, attributes: [.font: font, .foregroundColor: stroke])
                    let measured = label.size()
                    let scale = min(1, box.width / max(measured.width, 1))
                    let space = box.width - measured.width * scale
                    let alignment = data["textAlign"] as? String
                    let x = alignment == "center" ? space / 2 : alignment == "right" ? space : 0
                    guard scale > 0 else { continue }
                    context.saveGState()
                    context.translateBy(x: x, y: CGFloat(i) * lineHeight + (lineHeight - measured.height) / 2)
                    context.scaleBy(x: scale, y: 1)
                    label.draw(at: .zero)
                    context.restoreGState()
                }
                return
            case "image":
                if let id = data["fileId"] as? String, let image = images[id] {
                    let scale = data["scale"] as? [Double] ?? []
                    if scale.count == 2 {
                        context.translateBy(x: box.midX, y: box.midY)
                        context.scaleBy(x: scale[0] < 0 ? -1 : 1, y: scale[1] < 0 ? -1 : 1)
                        context.translateBy(x: -box.midX, y: -box.midY)
                    }
                    image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                    return
                }
                path.appendRect(box)
                path.move(to: box.origin)
                path.line(to: CGPoint(x: box.maxX, y: box.maxY))
            case "ellipse": path.appendOval(in: box)
            case "diamond":
                path.move(to: CGPoint(x: box.midX, y: box.minY))
                path.line(to: CGPoint(x: box.maxX, y: box.midY))
                path.line(to: CGPoint(x: box.midX, y: box.maxY))
                path.line(to: CGPoint(x: box.minX, y: box.midY))
                path.close()
            case "line", "arrow", "freedraw", "draw":
                guard let first = points.first else { return }
                path.move(to: first)
                for point in points.dropFirst() { path.line(to: point) }
                if points.count == 1 { path.relativeLine(to: NSPoint(x: 0.1, y: 0)) }
            case "frame", "magicframe":
                path.appendRect(box)
                if let name = data["name"] as? String {
                    (name as NSString).draw(at: CGPoint(x: 0, y: -20), withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.gray])
                }
            default:
                let radius = data["roundness"] is Fields ? min(24, min(box.width, box.height) / 4) : 0
                path.appendRoundedRect(box, xRadius: radius, yRadius: radius)
            }
            // AppKit implicitly joins the endpoints when filling an open path.
            // Connectors have no interior, even if they carry a background color.
            let canFill: Bool
            switch type {
            case "arrow", "frame", "magicframe", "image":
                canFill = false
            case "line", "freedraw", "draw":
                canFill = points.count >= 3 && (points.first == points.last || data["polygon"] as? Bool == true)
                if canFill { path.close() }
            default:
                canFill = true
            }
            if canFill && fill.alphaComponent > 0 {
                fill.setFill()
                path.fill()
                if let style = data["fillStyle"] as? String, style == "hachure" || style == "cross-hatch" {
                    context.saveGState()
                    path.addClip()
                    context.setStrokeColor(stroke.withAlphaComponent(0.2).cgColor)
                    context.setLineWidth(width * 0.5)
                    let size = box.width + box.height
                    for x in stride(from: box.minX - box.height, to: box.maxX, by: max(5, width * 4, size / 500)) {
                        context.move(to: CGPoint(x: x, y: box.maxY))
                        context.addLine(to: CGPoint(x: x + box.height, y: box.minY))
                        if style == "cross-hatch" {
                            context.move(to: CGPoint(x: x, y: box.minY))
                            context.addLine(to: CGPoint(x: x + box.height, y: box.maxY))
                        }
                    }
                    context.strokePath()
                    context.restoreGState()
                }
            }
            stroke.setStroke()
            path.lineWidth = width
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            switch data["strokeStyle"] as? String {
            case "dashed": path.setLineDash([6 * width, 4 * width], count: 2, phase: 0)
            case "dotted": path.setLineDash([0.1, 3 * width], count: 2, phase: 0)
            default: break
            }
            path.stroke()
            if points.count >= 2 && (type == "line" || type == "arrow") {
                func head(_ key: String, _ tip: CGPoint, _ previous: CGPoint) {
                    let fallback = key == "endArrowhead" && type == "arrow" && data[key] == nil
                    guard let kind = data[key] as? String ?? (fallback ? "arrow" : nil) else { return }
                    context.saveGState()
                    defer { context.restoreGState() }
                    context.translateBy(x: tip.x, y: tip.y)
                    context.rotate(by: atan2(tip.y - previous.y, tip.x - previous.x))
                    let length = min(25, 10 + width * 3)
                    stroke.setFill()
                    let arrow = NSBezierPath()
                    arrow.lineWidth = width
                    arrow.lineCapStyle = .round
                    if ["dot", "circle", "circle_outline"].contains(kind) {
                        arrow.appendOval(in: CGRect(x: -length / 3, y: -length / 3, width: length * 2 / 3, height: length * 2 / 3))
                    } else {
                        let dx = kind == "bar" ? 0 : -length
                        arrow.move(to: CGPoint(x: dx, y: -length * 0.42))
                        arrow.line(to: .zero)
                        arrow.line(to: CGPoint(x: dx, y: length * 0.42))
                        if kind.hasPrefix("triangle") { arrow.close() }
                    }
                    if ["triangle", "dot", "circle"].contains(kind) { arrow.fill() }
                    arrow.stroke()
                }
                head("startArrowhead", points[0], points[1])
                head("endArrowhead", points[points.count - 1], points[points.count - 2])
            }
        }
    }

    private let elements: [Element]
    private var images: [String: NSImage] = [:]
    private let background: NSColor
    private let bounds: CGRect

    init(url: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = 32 * 1024 * 1024
        let bytes = try file.read(upToCount: limit + 1) ?? Data()
        guard bytes.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        guard let scene = try JSONSerialization.jsonObject(with: bytes) as? Fields,
              scene["type"] as? String == "excalidraw", let items = scene["elements"] as? [Fields] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard items.count <= 30_000 else { throw CocoaError(.fileReadTooLarge) }
        elements = items.filter { $0["isDeleted"] as? Bool != true && $0["type"] as? String != "selection" }.map(Element.init)
        background = (scene["appState"] as? Fields ?? [:]).color("viewBackgroundColor", .white)
        bounds = elements.reduce(CGRect.null) { $0.union($1.bounds) }.insetBy(dx: -24, dy: -24)
        let files = scene["files"] as? [String: Fields] ?? [:]
        var pixels = 0
        for item in elements where item.type == "image" {
            guard let id = item.data["fileId"] as? String, images[id] == nil,
                  let url = files[id]?["dataURL"] as? String, url.hasPrefix("data:image/"),
                  let split = url.range(of: ";base64,"), let data = Data(base64Encoded: String(url[split.upperBound...])),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0,
                    [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2048,
                     kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { continue }
            images[id] = NSImage(cgImage: image, size: .zero)
            pixels += image.width * image.height
            if pixels >= 24_000_000 { break }
        }
    }

    // Both clients use a flipped graphics context, matching Excalidraw's downward Y axis.
    func draw(in rect: CGRect, zoom: CGFloat = 1, pan: CGPoint = .zero) {
        guard let context = NSGraphicsContext.current?.cgContext, !rect.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: rect)
        background.setFill()
        rect.fill()
        if elements.isEmpty {
            let label = NSAttributedString(string: "Empty drawing", attributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.gray])
            label.draw(at: CGPoint(x: rect.midX - label.size().width / 2, y: rect.midY - 10))
            return
        }
        let scale = min(rect.width / bounds.width, rect.height / bounds.height) * zoom
        context.translateBy(x: rect.midX + pan.x, y: rect.midY + pan.y)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -bounds.midX, y: -bounds.midY)
        for element in elements { element.paint(in: context, images: images) }
    }
}

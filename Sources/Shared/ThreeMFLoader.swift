import AppKit
import SceneKit
import simd

struct ThreeMFPlate {
    let name: String
    let instances: Set<String>
}

struct ThreeMFDocument {
    let rootNode: SCNNode
    let triangleCount: Int
    let objectCount: Int
    let embeddedThumbnail: NSImage?
    var plates: [ThreeMFPlate] = []

    func selectingPlate(at index: Int) -> ThreeMFDocument {
        guard plates.indices.contains(index) else { return self }
        let root = SCNNode()
        for node in rootNode.childNodes where plates[index].instances.contains(node.name ?? "") {
            root.addChildNode(node.clone())
        }
        guard !root.childNodes.isEmpty else { return self }
        var triangles = 0
        root.enumerateChildNodes { node, _ in
            triangles += node.geometry?.elements.reduce(0) { $0 + $1.primitiveCount } ?? 0
        }
        return ThreeMFDocument(rootNode: root, triangleCount: triangles, objectCount: root.childNodes.count,
                               embeddedThumbnail: nil)
    }
}

enum ThreeMFError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
}

private final class Package {
    var entries: [String: Data] = [:]

    init(url: URL, imagesOnly: Bool = false) throws {
        var error: UnsafeMutablePointer<CChar>?
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = mf_read_archive(url.path, imagesOnly ? 1 : 0, { name, bytes, count, context in
            guard let name, let bytes, let context else { return 0 }
            let package = Unmanaged<Package>.fromOpaque(context).takeUnretainedValue()
            package.entries[Package.path(String(cString: name))] = Data(bytes: bytes, count: count)
            return 1
        }, context, &error)
        if status != 0 {
            let message = error.map { String(cString: $0) } ?? "Could not open this 3MF file."
            mf_free_error(error)
            throw ThreeMFError.invalid(message)
        }
    }

    static func path(_ value: String, relativeTo parent: String = "") -> String {
        let decoded = value.removingPercentEncoding ?? value
        let full = decoded.hasPrefix("/") || parent.isEmpty ? decoded : (parent as NSString).deletingLastPathComponent + "/" + decoded
        var parts: [String] = []
        for part in full.replacingOccurrences(of: "\\", with: "/").split(separator: "/") {
            if part == ".." { if !parts.isEmpty { parts.removeLast() } }
            else if part != "." { parts.append(String(part)) }
        }
        return parts.joined(separator: "/")
    }

    var thumbnail: NSImage? {
        let preferred = ["Metadata/thumbnail.png", "Metadata/plate_1.png", "Metadata/plate_1_small.png", "Metadata/thumbnail.jpg"]
        for key in preferred + entries.keys.filter({ $0.lowercased().contains("thumbnail") }).sorted() {
            if let data = entries[key], let image = NSImage(data: data) { return image }
        }
        return nil
    }
}

private struct Instance {
    var objectID: Int
    var path: String?
    var transform: SCNMatrix4
}

private struct PropertyKey: Hashable { let resource: Int; let index: Int }

private final class ModelObject {
    let id: Int
    var name: String
    var property: PropertyKey
    var vertices: [SIMD3<Float>] = []
    var groups: [PropertyKey: [UInt32]] = [:]
    var components: [Instance] = []
    var geometry: SCNGeometry?
    init(id: Int, name: String, property: PropertyKey) { self.id = id; self.name = name; self.property = property }
}

private final class ModelParser: NSObject, XMLParserDelegate {
    var objects: [Int: ModelObject] = [:]
    var colors: [Int: [NSColor]] = [:]
    var build: [Instance] = []
    var scale: Float = 1
    var current: ModelObject?
    var colorID: Int?
    var failure: Error?
    var vertexCount = 0
    var triangleCount = 0

    func fail(_ parser: XMLParser, _ message: String) {
        failure = ThreeMFError.invalid(message); parser.abortParsing()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        let tag = elementName.split(separator: ":").last.map(String.init) ?? elementName
        switch tag {
        case "model":
            scale = ["micron": 0.001, "millimeter": 1, "centimeter": 10, "inch": 25.4, "foot": 304.8, "meter": 1000][a["unit"] ?? "millimeter"] ?? 1
        case "object":
            guard let id = a["id"].flatMap(Int.init), objects[id] == nil else { fail(parser, "The 3MF has invalid object identifiers."); return }
            let object = ModelObject(id: id, name: a["name"] ?? "Object \(id)", property: PropertyKey(resource: Int(a["pid"] ?? "") ?? -1, index: Int(a["pindex"] ?? "") ?? 0))
            objects[id] = object; current = object
        case "vertex":
            guard let x = a["x"].flatMap(Float.init), let y = a["y"].flatMap(Float.init), let z = a["z"].flatMap(Float.init), x.isFinite, y.isFinite, z.isFinite else { fail(parser, "The 3MF contains an invalid vertex."); return }
            vertexCount += 1
            guard vertexCount <= 3_000_000 else { fail(parser, "This model has too many vertices for Quick Look."); return }
            current?.vertices.append(SIMD3(x, y, z))
        case "triangle":
            guard let object = current, let v1 = a["v1"].flatMap(UInt32.init), let v2 = a["v2"].flatMap(UInt32.init), let v3 = a["v3"].flatMap(UInt32.init), max(v1, max(v2, v3)) < object.vertices.count else { fail(parser, "The 3MF contains an invalid triangle."); return }
            triangleCount += 1
            guard triangleCount <= 6_000_000 else { fail(parser, "This model has too many triangles for Quick Look."); return }
            let property = PropertyKey(resource: a["pid"].flatMap(Int.init) ?? object.property.resource, index: a["p1"].flatMap(Int.init) ?? object.property.index)
            object.groups[property, default: []].append(contentsOf: [v1, v2, v3])
        case "component", "item":
            guard let id = a["objectid"].flatMap(Int.init) else { fail(parser, "The 3MF has a missing object reference."); return }
            do {
                let path = a.first { $0.key == "path" || $0.key.hasSuffix(":path") }?.value
                let instance = Instance(objectID: id, path: path, transform: try Self.transform(a["transform"]))
                if tag == "component" { current?.components.append(instance) }
                else if a["printable"] != "0" && a["printable"] != "false" { build.append(instance) }
            } catch { failure = error; parser.abortParsing() }
        case "basematerials", "colorgroup":
            colorID = a["id"].flatMap(Int.init)
            if let colorID { colors[colorID] = [] }
        case "base", "color":
            if let colorID { colors[colorID, default: []].append(Self.color(a["displaycolor"] ?? a["color"] ?? "#78AAD8")) }
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let tag = elementName.split(separator: ":").last.map(String.init)
        if tag == "object" { current = nil }
        if tag == "basematerials" || tag == "colorgroup" { colorID = nil }
    }

    static func transform(_ value: String?) throws -> SCNMatrix4 {
        guard let value else { return SCNMatrix4Identity }
        let values = value.split(whereSeparator: { $0.isWhitespace }).compactMap { Float($0) }
        guard values.count == 12, values.allSatisfy(\.isFinite) else { throw ThreeMFError.invalid("The 3MF contains an invalid transform.") }
        return SCNMatrix4(m11: CGFloat(values[0]), m12: CGFloat(values[1]), m13: CGFloat(values[2]), m14: 0,
                          m21: CGFloat(values[3]), m22: CGFloat(values[4]), m23: CGFloat(values[5]), m24: 0,
                          m31: CGFloat(values[6]), m32: CGFloat(values[7]), m33: CGFloat(values[8]), m34: 0,
                          m41: CGFloat(values[9]), m42: CGFloat(values[10]), m43: CGFloat(values[11]), m44: 1)
    }

    static func color(_ hex: String) -> NSColor {
        let raw = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard raw.count == 6 || raw.count == 8, let number = UInt64(raw, radix: 16) else { return .systemBlue }
        let rgb = raw.count == 8 ? number >> 8 : number
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: raw.count == 8 ? CGFloat(number & 255) / 255 : 1)
    }
}

private final class RelationshipParser: NSObject, XMLParserDelegate {
    var modelPath: String?
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        if a["Type"]?.hasSuffix("/3dmodel") == true, a["TargetMode"] != "External" { modelPath = a["Target"] }
    }
}

private final class PlateParser: NSObject, XMLParserDelegate {
    var plates: [ThreeMFPlate] = []
    var inPlate = false, inInstance = false
    var name = "", objectID = "", instanceID = "0"
    var instances = Set<String>()
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        if elementName == "plate" { inPlate = true; name = ""; instances = [] }
        if elementName == "model_instance", inPlate { inInstance = true; objectID = ""; instanceID = "0" }
        if elementName == "metadata", inPlate {
            if inInstance {
                if a["key"] == "object_id" { objectID = a["value"] ?? "" }
                if a["key"] == "instance_id" { instanceID = a["value"] ?? "0" }
            } else if a["key"] == "plater_name" { name = a["value"] ?? "" }
        }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if elementName == "model_instance", inPlate { instances.insert("\(objectID):\(instanceID)"); inInstance = false }
        if elementName == "plate" { plates.append(ThreeMFPlate(name: name.isEmpty ? "Plate \(plates.count + 1)" : name, instances: instances)); inPlate = false }
    }
}

enum ThreeMFLoader {
    static func embeddedThumbnail(url: URL) throws -> NSImage? { try Package(url: url, imagesOnly: true).thumbnail }

    static func load(url: URL) throws -> ThreeMFDocument {
        let package = try Package(url: url)
        var models: [String: ModelParser] = [:]
        func model(_ path: String) throws -> ModelParser {
            if let existing = models[path] { return existing }
            guard let data = package.entries[path] else { throw ThreeMFError.invalid("A model referenced by this 3MF is missing: \(path)") }
            let result = ModelParser(), parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false; parser.delegate = result
            guard parser.parse() else { throw result.failure ?? parser.parserError ?? ThreeMFError.invalid("The 3MF model XML is unreadable.") }
            models[path] = result
            return result
        }
        var rootPath = "3D/3dmodel.model"
        if let rels = package.entries["_rels/.rels"] {
            let delegate = RelationshipParser(), parser = XMLParser(data: rels)
            parser.shouldResolveExternalEntities = false; parser.delegate = delegate
            if parser.parse(), let path = delegate.modelPath { rootPath = Package.path(path) }
        }
        let rootModel = try model(rootPath)
        var nodeCount = 0, totalTriangles = 0
        func node(objectID: Int, path: String, ancestors: Set<String>) throws -> SCNNode {
            nodeCount += 1
            guard nodeCount <= 20000, ancestors.count < 64 else { throw ThreeMFError.invalid("The 3MF component structure is too large.") }
            let key = "\(path)#\(objectID)"
            guard !ancestors.contains(key) else { throw ThreeMFError.invalid("The 3MF contains a circular component reference.") }
            let source = try model(path)
            guard let object = source.objects[objectID] else { throw ThreeMFError.invalid("The 3MF references a missing object.") }
            let result = SCNNode(); result.name = object.name
            if !object.groups.isEmpty {
                let triangles = object.groups.values.reduce(0) { $0 + $1.count / 3 }
                totalTriangles += triangles
                guard totalTriangles <= 8_000_000 else { throw ThreeMFError.invalid("The assembled model is too large for Quick Look.") }
                if object.geometry == nil {
                    var normals = [SIMD3<Float>](repeating: .zero, count: object.vertices.count)
                    var elements: [SCNGeometryElement] = [], materials: [SCNMaterial] = []
                    for (property, indices) in object.groups.sorted(by: { ($0.key.resource, $0.key.index) < ($1.key.resource, $1.key.index) }) {
                        for i in stride(from: 0, to: indices.count, by: 3) {
                            let a = Int(indices[i]), b = Int(indices[i+1]), c = Int(indices[i+2])
                            let normal = simd_cross(object.vertices[b] - object.vertices[a], object.vertices[c] - object.vertices[a])
                            normals[a] += normal; normals[b] += normal; normals[c] += normal
                        }
                        elements.append(SCNGeometryElement(indices: indices, primitiveType: .triangles))
                        let material = SCNMaterial()
                        let palette = source.colors[property.resource] ?? []
                        material.diffuse.contents = palette.indices.contains(property.index) ? palette[property.index] : NSColor(srgbRed: 0.38, green: 0.64, blue: 0.84, alpha: 1)
                        material.lightingModel = .blinn
                        material.specular.contents = NSColor(white: 0.22, alpha: 1)
                        material.shininess = 0.35; material.isDoubleSided = true
                        materials.append(material)
                    }
                    let vertices = object.vertices.map { SCNVector3($0.x, $0.y, $0.z) }
                    let normalized = normals.map { n -> SCNVector3 in
                        let v = simd_length_squared(n) > 1e-16 ? simd_normalize(n) : SIMD3<Float>(0, 0, 1)
                        return SCNVector3(v.x, v.y, v.z)
                    }
                    let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normalized)], elements: elements)
                    geometry.materials = materials; object.geometry = geometry
                    object.vertices = []; object.groups = [:]
                }
                result.geometry = object.geometry
            } else if let geometry = object.geometry {
                totalTriangles += geometry.elements.reduce(0) { $0 + $1.primitiveCount }
                guard totalTriangles <= 8_000_000 else { throw ThreeMFError.invalid("The assembled model is too large for Quick Look.") }
                result.geometry = geometry
            }
            for component in object.components {
                let childPath = component.path.map { Package.path($0, relativeTo: path) } ?? path
                let child = try node(objectID: component.objectID, path: childPath, ancestors: ancestors.union([key]))
                let ratio = try model(childPath).scale / source.scale
                let conversion = SCNMatrix4MakeScale(CGFloat(ratio), CGFloat(ratio), CGFloat(ratio))
                child.transform = SCNMatrix4Mult(conversion, component.transform)
                result.addChildNode(child)
            }
            return result
        }
        let root = SCNNode()
        var occurrence: [Int: Int] = [:]
        for item in rootModel.build {
            let path = item.path.map { Package.path($0, relativeTo: rootPath) } ?? rootPath
            let child = try node(objectID: item.objectID, path: path, ancestors: [])
            let ratio = try model(path).scale / rootModel.scale
            let conversion = SCNMatrix4MakeScale(CGFloat(ratio), CGFloat(ratio), CGFloat(ratio))
            child.transform = SCNMatrix4Mult(conversion, item.transform)
            child.name = "\(item.objectID):\(occurrence[item.objectID, default: 0])"
            occurrence[item.objectID, default: 0] += 1
            root.addChildNode(child)
        }
        guard totalTriangles > 0 else { throw ThreeMFError.invalid("This 3MF contains no printable triangle meshes.") }
        // Put the unit conversion on each build node so clones retain it in plate previews.
        let unit = SCNMatrix4MakeScale(CGFloat(rootModel.scale), CGFloat(rootModel.scale), CGFloat(rootModel.scale))
        for child in root.childNodes { child.transform = SCNMatrix4Mult(child.transform, unit) }
        var plates: [ThreeMFPlate] = []
        if let data = package.entries["Metadata/model_settings.config"] {
            let delegate = PlateParser(), parser = XMLParser(data: data)
            parser.shouldResolveExternalEntities = false; parser.delegate = delegate
            if parser.parse() { plates = delegate.plates }
        }
        return ThreeMFDocument(rootNode: root, triangleCount: totalTriangles, objectCount: root.childNodes.count, embeddedThumbnail: package.thumbnail, plates: plates)
    }
}

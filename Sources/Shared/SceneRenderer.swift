import AppKit
import SceneKit
import simd

enum SceneRenderer {
    static let cameraName = "preview-camera"

    /// Bounds include every build-item/component transform, in the original millimetres.
    static func dimensions(for document: ThreeMFDocument) -> SIMD3<Float> {
        let bounds = modelBounds(document.rootNode)
        return bounds.maximum - bounds.minimum
    }

    static func makeScene(for document: ThreeMFDocument) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = NSColor.clear

        let model = document.rootNode.clone()
        let bounds = modelBounds(model)
        let extent = bounds.maximum - bounds.minimum
        let center = (bounds.minimum + bounds.maximum) / 2
        let scale = 10 / max(max(extent.x, extent.y), max(extent.z, 0.0001))

        let centered = SCNNode()
        centered.simdPosition = -center
        centered.addChildNode(model)

        // 3MF is Z-up; SceneKit's camera controls expect Y-up.
        let upright = SCNNode()
        upright.eulerAngles.x = -.pi / 2
        upright.simdScale = SIMD3<Float>(repeating: scale)
        upright.addChildNode(centered)
        scene.rootNode.addChildNode(upright)

        let radius = max(simd_length(extent) * scale / 2, 1)
        let distance = radius / sin(Float.pi / 9) * 1.12
        let cameraNode = SCNNode()
        cameraNode.name = cameraName
        cameraNode.camera = SCNCamera()
        cameraNode.camera?.fieldOfView = 40
        cameraNode.camera?.projectionDirection = .vertical
        cameraNode.camera?.zNear = Double(radius * 0.002)
        cameraNode.camera?.zFar = Double(distance + radius * 12)
        cameraNode.camera?.wantsHDR = false
        cameraNode.simdPosition = simd_normalize(SIMD3<Float>(1.4, 1, 1.7)) * distance
        cameraNode.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(cameraNode)

        addLight(to: scene, type: .ambient, intensity: 550,
                 color: NSColor(calibratedWhite: 0.95, alpha: 1), position: .zero)
        addLight(to: scene, type: .directional, intensity: 850,
                 color: NSColor(calibratedRed: 1, green: 0.97, blue: 0.92, alpha: 1),
                 position: SIMD3<Float>(-8, 12, 10))
        addLight(to: scene, type: .directional, intensity: 350,
                 color: NSColor(calibratedRed: 0.86, green: 0.92, blue: 1, alpha: 1),
                 position: SIMD3<Float>(8, 5, -6))
        return scene
    }

    /// Keep the same horizontal clearance when a preview window is narrow.
    static func fitProjection(in scene: SCNScene, size: CGSize) {
        guard size.width > 0, size.height > 0,
              let camera = scene.rootNode.childNode(withName: cameraName, recursively: false)?.camera
        else { return }
        let aspect = Double(size.width / size.height)
        camera.fieldOfView = CGFloat(2 * atan(tan(Double.pi / 9) / min(aspect, 1)) * 180 / .pi)
    }

    static func thumbnail(for document: ThreeMFDocument, size: CGSize) -> NSImage {
        if let image = document.embeddedThumbnail { return image }
        let scene = makeScene(for: document)
        let renderSize = CGSize(width: max(1, size.width), height: max(1, size.height))
        fitProjection(in: scene, size: renderSize)
        let renderer = SCNRenderer(device: nil, options: nil)
        renderer.scene = scene
        renderer.pointOfView = scene.rootNode.childNode(withName: cameraName, recursively: false)
        renderer.autoenablesDefaultLighting = false
        return renderer.snapshot(atTime: 0, with: renderSize, antialiasingMode: .multisampling4X)
    }

    private static func addLight(to scene: SCNScene, type: SCNLight.LightType,
                                 intensity: CGFloat, color: NSColor, position: SIMD3<Float>) {
        let node = SCNNode()
        node.light = SCNLight()
        node.light?.type = type
        node.light?.intensity = intensity
        node.light?.color = color
        node.simdPosition = position
        if type != .ambient { node.look(at: SCNVector3Zero) }
        scene.rootNode.addChildNode(node)
    }

    private static func modelBounds(_ root: SCNNode) -> (minimum: SIMD3<Float>, maximum: SIMD3<Float>) {
        var minimum = SIMD3<Float>(repeating: .infinity)
        var maximum = SIMD3<Float>(repeating: -.infinity)

        func include(_ node: SCNNode) {
            guard let geometry = node.geometry else { return }
            let (low, high) = geometry.boundingBox
            for x in [Float(low.x), Float(high.x)] {
                for y in [Float(low.y), Float(high.y)] {
                    for z in [Float(low.z), Float(high.z)] {
                        let point = node.simdWorldTransform * SIMD4<Float>(x, y, z, 1)
                        let position = SIMD3<Float>(point.x, point.y, point.z)
                        guard position.x.isFinite, position.y.isFinite, position.z.isFinite else { continue }
                        minimum = simd_min(minimum, position)
                        maximum = simd_max(maximum, position)
                    }
                }
            }
        }

        include(root)
        root.enumerateChildNodes { node, _ in include(node) }
        if !minimum.x.isFinite { return (.zero, SIMD3<Float>(repeating: 1)) }
        return (minimum, maximum)
    }
}

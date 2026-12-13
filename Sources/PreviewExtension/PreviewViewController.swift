import AppKit
import QuickLookUI
import SceneKit

@objc(PreviewViewController)
final class PreviewViewController: NSViewController, QLPreviewingController {
    private let sceneView = FittedSceneView()
    private let statusLabel = NSTextField(labelWithString: "Loading 3MF…")
    private let platePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let loadQueue = DispatchQueue(label: "app.3mf-preview.load", qos: .userInitiated)
    private var document: ThreeMFDocument?
    private var displayedDocument: ThreeMFDocument?
    private var generation = UUID()

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        preferredContentSize = NSSize(width: 800, height: 600)
        sceneView.translatesAutoresizingMaskIntoConstraints = false
        sceneView.backgroundColor = .windowBackgroundColor
        sceneView.allowsCameraControl = true
        sceneView.autoenablesDefaultLighting = false
        sceneView.antialiasingMode = .multisampling4X
        sceneView.preferredFramesPerSecond = 60
        sceneView.defaultCameraController.interactionMode = .orbitTurntable
        sceneView.defaultCameraController.automaticTarget = false
        sceneView.defaultCameraController.target = SCNVector3Zero
        sceneView.defaultCameraController.inertiaEnabled = true
        sceneView.defaultCameraController.minimumVerticalAngle = -89
        sceneView.defaultCameraController.maximumVerticalAngle = 89
        view.addSubview(sceneView)

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        platePicker.controlSize = .small
        platePicker.font = .systemFont(ofSize: 11)
        platePicker.addItem(withTitle: "All plates")
        platePicker.isHidden = true
        platePicker.target = self
        platePicker.action = #selector(changePlate(_:))

        let reset = NSButton(image: NSImage(systemSymbolName: "arrow.counterclockwise",
                                           accessibilityDescription: "Reset view")!,
                             target: self, action: #selector(resetView(_:)))
        reset.bezelStyle = .inline
        reset.isBordered = false
        reset.toolTip = "Reset view"

        let topRow = NSStackView(views: [statusLabel, platePicker, reset])
        topRow.orientation = .horizontal
        topRow.spacing = 10
        topRow.alignment = .centerY

        let help = NSTextField(labelWithString: "Drag to rotate · Scroll to zoom")
        help.font = .systemFont(ofSize: 10)
        help.textColor = .tertiaryLabelColor
        let footer = NSStackView(views: [topRow, help])
        footer.orientation = .vertical
        footer.alignment = .leading
        footer.spacing = 3
        footer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footer)

        NSLayoutConstraint.activate([
            sceneView.topAnchor.constraint(equalTo: view.topAnchor),
            sceneView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sceneView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sceneView.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            topRow.widthAnchor.constraint(equalTo: footer.widthAnchor),
            platePicker.widthAnchor.constraint(lessThanOrEqualToConstant: 220)
        ])
    }

    func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        _ = view
        generation = UUID()
        let request = generation
        statusLabel.stringValue = "Loading 3MF…"
        loadQueue.async { [weak self] in
            do {
                let document = try ThreeMFLoader.load(url: url)
                let scene = SceneRenderer.makeScene(for: document)
                DispatchQueue.main.async {
                    guard let self, self.generation == request else {
                        handler(CocoaError(.userCancelled))
                        return
                    }
                    self.document = document
                    self.platePicker.removeAllItems()
                    self.platePicker.addItem(withTitle: "All plates")
                    self.platePicker.addItems(withTitles: document.plates.map(\.name))
                    self.platePicker.isHidden = document.plates.isEmpty
                    self.show(document, scene: scene)
                    handler(nil)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.statusLabel.stringValue = error.localizedDescription
                    handler(error)
                }
            }
        }
    }

    @objc private func changePlate(_ sender: NSPopUpButton) {
        guard let document else { return }
        let selection = sender.indexOfSelectedItem
        generation = UUID()
        let request = generation
        statusLabel.stringValue = "Loading plate…"
        loadQueue.async { [weak self] in
            let selected = selection == 0 ? document : document.selectingPlate(at: selection - 1)
            let scene = SceneRenderer.makeScene(for: selected)
            DispatchQueue.main.async {
                guard let self, self.generation == request else { return }
                self.show(selected, scene: scene)
            }
        }
    }

    @objc private func resetView(_ sender: Any?) {
        guard let document = displayedDocument else { return }
        show(document, scene: SceneRenderer.makeScene(for: document))
    }

    private func show(_ document: ThreeMFDocument, scene: SCNScene) {
        displayedDocument = document
        sceneView.scene = scene
        sceneView.pointOfView = scene.rootNode.childNode(withName: SceneRenderer.cameraName, recursively: false)
        sceneView.defaultCameraController.target = SCNVector3Zero
        SceneRenderer.fitProjection(in: scene, size: sceneView.bounds.size)
        let size = SceneRenderer.dimensions(for: document)
        let dimensions = String(format: "%.1f × %.1f × %.1f mm", size.x, size.y, size.z)
        let triangles = NumberFormatter.localizedString(from: NSNumber(value: document.triangleCount), number: .decimal)
        let objects = document.objectCount == 1 ? "1 object" : "\(document.objectCount) objects"
        statusLabel.stringValue = "\(dimensions)  ·  \(objects)  ·  \(triangles) triangles"
        statusLabel.toolTip = statusLabel.stringValue
    }
}

private final class FittedSceneView: SCNView {
    override func layout() {
        super.layout()
        if let scene { SceneRenderer.fitProjection(in: scene, size: bounds.size) }
    }
}

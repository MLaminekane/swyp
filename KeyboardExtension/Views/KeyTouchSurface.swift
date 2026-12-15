import SwiftUI
import UIKit
import SharedKit

/// Surface UIKit transparente posée sur les touches : reçoit tous les touchers
/// (multi-touch, vrais UIEvent pour la touche 🌐) et les transmet au coordinateur.
/// Le hit-test utilise toute la cellule de chaque touche, pas seulement le rectangle dessiné.
struct KeyTouchSurface: UIViewRepresentable {
    let geometry: KeyboardGeometry
    let coordinator: KeyTouchCoordinator

    func makeUIView(context: Context) -> KeyboardTouchView {
        let view = KeyboardTouchView()
        view.geometry = geometry
        view.coordinator = coordinator
        return view
    }

    func updateUIView(_ view: KeyboardTouchView, context: Context) {
        view.geometry = geometry
        view.coordinator = coordinator
    }
}

final class KeyboardTouchView: UIView {
    var geometry = KeyboardGeometry.empty
    weak var coordinator: KeyTouchCoordinator?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        isOpaque = false
        // Quasi transparent mais pas `.clear` : iOS ignore les touchers sur une vue
        // totalement transparente d'une extension clavier.
        backgroundColor = UIColor(white: 0, alpha: 0.002)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            let point = touch.location(in: self)
            guard let key = geometry.hitTest(point) else { continue }
            coordinator?.touchBegan(touch, key: key, point: point, geometry: geometry, view: self, event: event)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            let point = touch.location(in: self)
            coordinator?.touchMoved(ObjectIdentifier(touch), point: point, key: geometry.hitTest(point), view: self, event: event)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            coordinator?.touchEnded(ObjectIdentifier(touch), point: touch.location(in: self), view: self, event: event)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            coordinator?.touchCancelled(ObjectIdentifier(touch))
        }
    }
}

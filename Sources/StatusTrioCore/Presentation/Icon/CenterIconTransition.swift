import Foundation

/// A frame contains only the ink in the centre. The ring and footer always
/// come from the latest live scene, including during an interrupted transition.
struct CenterIconFrame: Equatable, Hashable, Sendable {
    struct Layer: Equatable, Hashable, Sendable {
        let glyph: CenterState
        var opacity: Double = 1
        var scale: Double = 1
    }
    let layers: [Layer]
}

struct CenterIconTransition {
    private let outgoing: [CenterIconFrame.Layer]
    private let reduced: Bool
    var duration: TimeInterval { reduced ? 0.14 : 0.26 }

    init(from scene: IconSceneState, reduced: Bool) {
        self.reduced = reduced
        // Resume from the visible blend. Retain at most three outgoing layers
        // even if input sources are changed faster than the animation settles.
        if let frame = scene.centerFrame {
            outgoing = Array(frame.layers.suffix(3))
        } else {
            outgoing = scene.center.map { [.init(glyph: $0)] } ?? []
        }
    }

    func frame(to target: CenterState?, elapsed: TimeInterval) -> CenterIconFrame? {
        guard elapsed < duration else { return nil }
        let t = max(0, elapsed / duration)
        let fade = min(1, t / (reduced ? 1 : 0.68))
        let blend = fade * fade * (3 - 2 * fade)
        var layers = outgoing.compactMap { old -> CenterIconFrame.Layer? in
            guard blend < 1 else { return nil }
            var layer = old
            layer.opacity *= 1 - blend
            if !reduced { layer.scale *= 1 - 0.25 * blend }
            return layer
        }
        if let target, blend > 0 {
            // Ease out past full size by ~3%, then land at exactly 1x.
            let u = 1 - t
            let scale = reduced ? 1 : 1 + 0.30 * u * u * (1.7 - 2.7 * u)
            layers.append(.init(glyph: target, opacity: blend, scale: scale))
        }
        return CenterIconFrame(layers: layers)
    }
}

extension IconSceneState {
    func displaying(_ frame: CenterIconFrame?) -> IconSceneState {
        var result = self
        result.centerFrame = frame
        return result
    }
}

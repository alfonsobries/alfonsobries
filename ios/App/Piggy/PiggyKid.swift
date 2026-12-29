import Foundation
import RealityKit

/// The child as a toy: it breathes, blinks, waves when touched and jumps when
/// money comes in. The model comes in parts, each turning around its joint.
final class PiggyKid {
    private enum Act { case idle, wave, cheer }

    /// Where it stands. The model inside does the moving.
    let stand = Entity()

    private var model: Entity?
    private var parts: [String: (entity: Entity, rest: Transform)] = [:]
    private var act = Act.idle
    private var time: Float = 0
    private var actTime: Float = 0
    private var nextBlink: Float = 2
    /// How far the arms are up, following what the act asks for.
    private var arms: SIMD2<Float> = .zero

    private static let height: Float = 0.31

    func enter(_ model: Entity) {
        self.model = model
        for name in ["body", "head", "eyes", "smile", "open", "arm_a", "arm_b"] {
            if let part = model.findEntity(named: name) { parts[name] = (part, part.transform) }
        }
        let holder = Entity()
        holder.scale = .one * Self.height
        holder.addChild(model)
        stand.addChild(holder)
        parts["open"]?.entity.isEnabled = false
    }

    func wave() { if act != .cheer { begin(.wave) } }
    func cheer() { begin(.cheer) }

    private func begin(_ act: Act) { (self.act, actTime) = (act, 0) }

    func advance(_ step: Float, isStill: Bool) {
        guard model != nil else { return }
        time += step
        actTime += step
        if act == .wave && actTime > 1.7 || act == .cheer && actTime > 2.4 { act = .idle }

        let isHappy = act != .idle
        parts["open"]?.entity.isEnabled = isHappy
        parts["smile"]?.entity.isEnabled = !isHappy

        let goal: SIMD2<Float> = switch act {
        case .idle: [0, 0]
        case .wave: [1.95 + (isStill ? 0 : sin(actTime * 13) * 0.28), 0]
        case .cheer: [1.8, 1.8]
        }
        arms += (goal - arms) * min(1, step * 14)
        turn("arm_a", arms.x + sway(1.6, 0.03, isStill), [0, 1, 0])
        turn("arm_b", -arms.y - sway(1.6, 0.03, isStill), [0, 1, 0])

        let tilt: Float = act == .wave ? 0.10 : sway(0.9, 0.035, isStill)
        turn("head", tilt, [0, 1, 0])
        if let body = parts["body"] { body.entity.scale = body.rest.scale * [1, 1, 1 + sway(1.6, 0.006, isStill)] }

        // Two small jumps, each half of a sine.
        let jump = act == .cheer && !isStill && actTime < 1.3 ? abs(sin(actTime / 0.65 * .pi)) * 0.13 : 0
        stand.children.first?.position.y = jump

        blink(isStill)
    }

    private func blink(_ isStill: Bool) {
        guard let eyes = parts["eyes"] else { return }
        let since = time - nextBlink
        if since > 0.16 { nextBlink = time + .random(in: 2.4 ... 5) }
        let isShut = !isStill && since > 0 && since < 0.13
        eyes.entity.scale = eyes.rest.scale * [1, 1, isShut ? 0.08 : 1]
    }

    private func sway(_ speed: Float, _ size: Float, _ isStill: Bool) -> Float { isStill ? 0 : sin(time * speed) * size }

    private func turn(_ name: String, _ angle: Float, _ axis: SIMD3<Float>) {
        guard let part = parts[name] else { return }
        part.entity.orientation = part.rest.rotation * simd_quatf(angle: angle, axis: axis)
    }
}

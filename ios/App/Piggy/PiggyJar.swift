import CoreMotion
import RealityKit
import SwiftUI

/// The savings as coins in a glass jar, with the child next to it. The coins
/// fall, lean with the phone and hop when touched; the child waves back and
/// cheers when money comes in.
struct PiggyJar: View {
    let balance: Int
    let child: PiggyChild
    @State private var scene = PiggyJarScene()
    @State private var touches = 0
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            content.add(scene.stage)
            scene.updates = content.subscribe(to: SceneEvents.Update.self) { event in scene.advance(event.deltaTime) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // New coins come into sight instead of being cut by the edge.
        .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.1)], startPoint: .top, endPoint: .bottom) }
        .onTapGesture { place in
            if place.x < width * 0.44 { scene.wave() } else { scene.hop() }
            touches += 1
        }
        .sensoryFeedback(.impact(weight: .light), trigger: touches)
        .task { await scene.prepare(child) }
        .onChange(of: balance, initial: true) { _, balance in scene.show(balance) }
        .onChange(of: reduceMotion || phase != .active, initial: true) { _, isStill in scene.lean(!isStill) }
        .onChange(of: reduceMotion, initial: true) { _, isReduced in scene.isStill = isReduced }
        .onDisappear { scene.lean(false) }
        .accessibilityElement()
        .accessibilityLabel("\(child.name) y su frasco con \(PiggyText.pesos(balance))")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Hace saltar las monedas")
    }
}

@Observable
final class PiggyJarScene {
    @ObservationIgnored let stage = Entity()
    @ObservationIgnored var updates: EventSubscription?
    @ObservationIgnored var isStill = false
    @ObservationIgnored private let kid = PiggyKid()
    @ObservationIgnored private let world = Entity()
    @ObservationIgnored private let light = Entity()
    @ObservationIgnored private var models: [PiggyCoin: Entity] = [:]
    @ObservationIgnored private var coins: [PiggyCoin: [Entity]] = [:]
    @ObservationIgnored private var shape: ShapeResource?
    @ObservationIgnored private var radius: Float = 0
    @ObservationIgnored private var balance = 0
    /// The first coins are what there already was: nothing to cheer about.
    @ObservationIgnored private var isFilled = false
    @ObservationIgnored private var filling: Task<Void, Never>?
    @ObservationIgnored private let motion = CMMotionManager()

    private static let inside: Float = 0.60
    private static let place: SIMD3<Float> = [0.30, 0, 0]
    private static let gravity: Float = 9.8
    /// Half of a coin's thickness, for a radius of one.
    private static let half: Float = 0.115

    /// Not in the initializer: SwiftUI makes and drops many of these.
    private func build() {
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 26
        camera.look(at: [0, 0.63, 0], from: [0, 1.22, 3.95], relativeTo: nil)
        stage.addChild(camera)

        if let studio = WalletScene.light {
            light.components.set(ImageBasedLightComponent(source: .single(studio), intensityExponent: 1.0))
            stage.addChild(light)
        }
        let sun = DirectionalLight()
        sun.light.intensity = 2200
        sun.look(at: .zero, from: [-1.4, 2.6, 2.2], relativeTo: nil)
        stage.addChild(sun)

        var simulation = PhysicsSimulationComponent()
        simulation.gravity = [0, -Self.gravity, 0]
        world.components.set(simulation)
        world.position = Self.place
        stage.addChild(world)
        buildWalls()
    }

    /// An invisible barrel, taller than the glass so nothing falls outside.
    private func buildWalls() {
        let material = PhysicsMaterialResource.generate(friction: 0.45, restitution: 0.15)
        func wall(_ size: SIMD3<Float>, at place: SIMD3<Float>, turned angle: Float = 0) {
            let wall = Entity()
            wall.position = place
            wall.orientation = simd_quatf(angle: angle, axis: [0, 1, 0])
            wall.components.set(CollisionComponent(shapes: [.generateBox(size: size)]))
            wall.components.set(PhysicsBodyComponent(massProperties: .default, material: material, mode: .static))
            world.addChild(wall)
        }
        wall([3, 0.4, 3], at: [0, -0.2, 0])
        let sides = 16
        for index in 0 ..< sides {
            let angle = Float(index) / Float(sides) * 2 * .pi
            let distance = Self.inside + 0.2
            wall([0.4, 6, 0.4], at: [sin(angle) * distance, 3, cos(angle) * distance], turned: angle)
        }
    }

    func prepare(_ child: PiggyChild) async {
        guard stage.children.isEmpty else { return }
        build()
        if let jar = try? await Entity(named: "jar") {
            // The scene has no background, so the glass adds its white to what is behind
            // instead of mixing with it. A little goes a long way.
            var glass = UnlitMaterial(color: .white)
            glass.blending = .transparent(opacity: 0.05)
            var ring = PhysicallyBasedMaterial()
            ring.baseColor.tint = UIColor(child.tint)
            ring.roughness = 0.35
            paint(jar, "jar_glass", glass)
            paint(jar, "jar_ring", ring)
            if let ring = jar.findEntity(named: "jar_ring") { receiveLight(ring) }
            jar.position = Self.place
            stage.addChild(jar)
        }
        if let model = try? await Entity(named: child.model) {
            receiveLight(model)
            kid.enter(model)
            // In front of the jar, turned a little towards the money.
            kid.stand.position = [-0.45, 0, 0.42]
            kid.stand.orientation = simd_quatf(angle: 0.16, axis: [0, 1, 0])
            stage.addChild(kid.stand)
        }
        shape = try? await ShapeResource.generateConvex(from: .generateCylinder(height: Self.half * 2, radius: 1))
        for coin in PiggyCoin.allCases {
            guard let model = try? await Entity(named: "coin\(coin.rawValue)") else { continue }
            receiveLight(model)
            brighten(model)
            models[coin] = model
        }
        fill()
    }

    func show(_ balance: Int) {
        guard balance != self.balance else { return }
        if isFilled, balance > self.balance {
            kid.cheer()
            PiggySound.playClink()
        }
        self.balance = balance
        fill()
    }

    /// Brings the jar to the balance: what is new falls in, what left goes up.
    private func fill() {
        guard !models.isEmpty, let shape else { return }
        isFilled = true
        let goal = PiggyCoin.count(balance)
        let total = goal.values.reduce(0, +)
        // Few coins are big ones, so there is always something to see.
        let size: Float = total <= 15 ? 0.21 : total <= 40 ? 0.17 : total <= 90 ? 0.14 : 0.115
        if size != radius {
            coins.values.joined().forEach { $0.removeFromParent() }
            coins = [:]
            radius = size
        }

        var new: [PiggyCoin] = []
        for coin in PiggyCoin.allCases {
            let there = coins[coin, default: []], wanted = goal[coin, default: 0]
            if there.count > wanted {
                for entity in there.suffix(there.count - wanted) { lift(entity) }
                coins[coin] = Array(there.prefix(wanted))
            } else {
                new += Array(repeating: coin, count: wanted - there.count)
            }
        }
        let pending = new.shuffled()
        filling?.cancel()
        guard !pending.isEmpty else { return }
        let pause = min(0.12, 1.6 / Double(pending.count))
        filling = Task { [weak self] in
            for coin in pending {
                guard let self, !Task.isCancelled else { return }
                self.drop(coin, shape)
                try? await Task.sleep(for: .seconds(pause))
            }
        }
    }

    private func drop(_ coin: PiggyCoin, _ shape: ShapeResource) {
        guard let model = models[coin]?.clone(recursive: true) else { return }
        let entity = Entity()
        entity.addChild(model)
        // Units have to be told apart from tens at a glance.
        entity.scale = .one * radius * (coin == .one ? 0.72 : 1)
        let reach = Self.inside - radius * 1.3
        entity.position = [.random(in: -reach ... reach) * 0.6, .random(in: 1.45 ... 1.75), .random(in: -reach ... reach) * 0.6]
        entity.orientation = simd_quatf(angle: .random(in: 0 ... .pi), axis: simd_normalize([.random(in: -1 ... 1), 0.3, .random(in: -1 ... 1)]))
        entity.components.set(CollisionComponent(shapes: [shape]))
        var body = PhysicsBodyComponent(massProperties: .init(mass: 0.05), material: .generate(friction: 0.4, restitution: 0.22), mode: .dynamic)
        body.linearDamping = 0.15
        body.angularDamping = 0.6
        body.isContinuousCollisionDetectionEnabled = true
        entity.components.set(body)
        world.addChild(entity)
        coins[coin, default: []].append(entity)
    }

    private func lift(_ entity: Entity) {
        entity.components.remove(PhysicsBodyComponent.self)
        entity.components.remove(CollisionComponent.self)
        var place = entity.transform
        place.translation += [0, 2.4, 0]
        entity.move(to: place, relativeTo: entity.parent, duration: 0.9, timingFunction: .easeIn)
        Task {
            try? await Task.sleep(for: .seconds(0.95))
            entity.removeFromParent()
        }
    }

    func advance(_ interval: TimeInterval) { kid.advance(Float(min(interval, 1.0 / 20)), isStill: isStill) }
    func wave() { kid.wave() }

    func hop() {
        PiggySound.playClink()
        for entity in coins.values.joined() {
            push(entity, [.random(in: -0.5 ... 0.5), .random(in: 1.1 ... 2.3), .random(in: -0.5 ... 0.5)])
        }
    }

    private func push(_ entity: Entity, _ speed: SIMD3<Float>) {
        var motion = entity.components[PhysicsMotionComponent.self] ?? PhysicsMotionComponent()
        motion.linearVelocity = speed
        motion.angularVelocity = [.random(in: -4 ... 4), .random(in: -2 ... 2), .random(in: -4 ... 4)]
        entity.components.set(motion)
    }

    /// The coins slide to the side the phone leans to.
    func lean(_ isOn: Bool) {
        guard isOn, motion.isDeviceMotionAvailable else {
            motion.stopDeviceMotionUpdates()
            return pull(0)
        }
        guard !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 20
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let side = data?.gravity.x else { return }
            MainActor.assumeIsolated { self?.pull(Float(side)) }
        }
    }

    @ObservationIgnored private var side: Float = 0

    private func pull(_ side: Float) {
        guard abs(side - self.side) > 0.06 else { return }
        self.side = side
        var simulation = world.components[PhysicsSimulationComponent.self] ?? PhysicsSimulationComponent()
        simulation.gravity = simd_normalize([side * 1.2, -1, 0]) * Self.gravity
        world.components.set(simulation)
        // Resting coins sleep, and a new pull alone doesn't wake them.
        for entity in coins.values.joined() where entity.components.has(PhysicsBodyComponent.self) {
            var motion = entity.components[PhysicsMotionComponent.self] ?? PhysicsMotionComponent()
            motion.linearVelocity += [side * 0.05, 0.01, 0]
            entity.components.set(motion)
        }
    }

    private func paint(_ entity: Entity, _ name: String, _ material: any RealityKit.Material) {
        guard let part = entity.findEntity(named: name) else { return }
        part.visit { if var model = $0.components[ModelComponent.self] { model.materials = model.materials.map { _ in material }; $0.components.set(model) } }
    }

    /// Pure metal only shows the room around it, which here is dim.
    private func brighten(_ entity: Entity) {
        entity.visit { part in
            guard var model = part.components[ModelComponent.self] else { return }
            model.materials = model.materials.map { material in
                guard var metal = material as? PhysicallyBasedMaterial else { return material }
                metal.metallic = 0.35
                return metal
            }
            part.components.set(model)
        }
    }

    private func receiveLight(_ entity: Entity) {
        entity.visit { $0.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light)) }
    }
}

import RealityKit
import SwiftUI

/// The document as an object: drag to turn it, touch to open the passport or
/// flip the card.
struct WalletModel: View {
    let document: WalletDocument
    @State private var scene = WalletScene()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RealityView { content in
            content.camera = .virtual
            content.add(scene.stage)
            scene.updates = content.subscribe(to: SceneEvents.Update.self) { event in scene.advance(event.deltaTime) }
        }
        .overlay {
            // Its outline, until the object is built.
            if !scene.isReady {
                let isPassport = document.kind == .passport
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.linearGradient(colors: document.kind.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: isPassport ? 170 : 298, height: isPassport ? 240 : 188).transition(.opacity)
            }
        }
        .background(alignment: .bottom) { Ellipse().fill(.black.opacity(0.22)).frame(width: 210, height: 20).blur(radius: 16).padding(.bottom, 10) }
        .gesture(WalletTurn { scene.turn(by: $0) } onEnd: { scene.release(speed: $0) })
        .onTapGesture { scene.flip() }
        .task(id: document.fields) { await scene.show(document) }
        .onChange(of: reduceMotion, initial: true) { _, isReduced in scene.isStill = isReduced }
        .accessibilityElement()
        .accessibilityLabel(document.title)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(document.kind == .passport ? "Abre o cierra el pasaporte" : "Voltea el documento")
        .accessibilityAction { scene.flip() }
    }
}

/// Sideways drags only, so the page still scrolls from here.
private struct WalletTurn: UIGestureRecognizerRepresentable {
    let onChange: (CGFloat) -> Void
    let onEnd: (CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }

    func makeCoordinator(converter _: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context _: Context) {
        switch pan.state {
        case .changed:
            onChange(pan.translation(in: pan.view).x)
            pan.setTranslation(.zero, in: pan.view)
        case .ended, .cancelled: onEnd(pan.velocity(in: pan.view).x)
        default: break
        }
    }
}

@Observable
final class WalletScene {
    private(set) var isReady = false

    /// A value that follows its goal like a spring.
    private struct Spring {
        var value: Float = 0
        var speed: Float = 0
        var goal: Float = 0

        mutating func advance(_ time: Float) {
            // Slightly under critical damping: it settles with one small swing.
            speed += ((goal - value) * 90 - speed * 15) * time
            value += speed * time
        }

        mutating func arrive() { (value, speed) = (goal, 0) }
    }

    @ObservationIgnored let stage = Entity()
    @ObservationIgnored var isStill = false
    @ObservationIgnored var updates: EventSubscription?

    @ObservationIgnored private let object = Entity()
    @ObservationIgnored private var cover: Entity?
    @ObservationIgnored private var turn = Spring()
    @ObservationIgnored private var opening = Spring()
    @ObservationIgnored private var isHeld = false
    @ObservationIgnored private var time: Float = 0
    private static let radiansPerPoint: Float = 0.011
    private static let light: EnvironmentResource? = studio()

    init() {
        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 28
        camera.position.z = 3.5
        stage.addChild(camera)
        stage.addChild(object)

        if let light = Self.light {
            let lamp = Entity()
            lamp.components.set(ImageBasedLightComponent(source: .single(light), intensityExponent: 0.2))
            stage.addChild(lamp)
            object.components.set(ImageBasedLightReceiverComponent(imageBasedLight: lamp))
        }
        let sun = DirectionalLight()
        sun.light.intensity = 1800
        sun.look(at: .zero, from: [-1.2, 1.8, 2.4], relativeTo: nil)
        stage.addChild(sun)
    }

    func turn(by points: CGFloat) {
        isHeld = true
        turn.value += Float(points) * Self.radiansPerPoint
        turn.speed = 0
        turn.goal = turn.value
    }

    /// Lets go: it keeps its push and settles showing the closest side.
    func release(speed: CGFloat) {
        isHeld = false
        let push = Float(speed) * Self.radiansPerPoint
        turn.speed = max(-14, min(14, push))
        turn.goal = ((turn.value + turn.speed * 0.18) / .pi).rounded() * .pi
    }

    func flip() {
        if cover != nil {
            opening.goal = opening.goal == 0 ? 1 : 0
            turn.goal = (turn.goal / (2 * .pi)).rounded() * 2 * .pi
        } else {
            turn.goal += .pi
        }
    }

    func advance(_ interval: TimeInterval) {
        let step = Float(min(interval, 1.0 / 30))
        time += step
        if isStill {
            if !isHeld { turn.arrive() }
            opening.arrive()
        } else {
            // Two short steps keep the spring steady when a frame is late.
            for _ in 0 ..< 2 {
                if !isHeld { turn.advance(step / 2) }
                opening.advance(step / 2)
            }
        }
        let sway: Float = isStill || isHeld ? 0 : 1
        let yaw = turn.value + (sin(time * 0.8) * 0.10 - 0.16) * sway * (1 - opening.value * 0.7)
        let pitch = 0.10 + sin(time * 0.6) * 0.025 * sway
        object.orientation = simd_quatf(angle: pitch, axis: [1, 0, 0]) * simd_quatf(angle: yaw, axis: [0, 1, 0])
        // An open passport takes twice the room.
        object.scale = .one * (1 - opening.value * 0.12)
        object.position.x = opening.value * WalletShape.passport.x * 0.44
        cover?.orientation = simd_quatf(angle: -opening.value * 2.75, axis: [0, 1, 0])
    }

    func show(_ document: WalletDocument) async {
        let parts = await WalletBuilder.make(document)
        guard !Task.isCancelled else { return }
        for child in Array(object.children) { child.removeFromParent() }
        object.addChild(parts.body)
        cover = parts.cover
        if let light = object.components[ImageBasedLightReceiverComponent.self] {
            parts.body.visit { $0.components.set(light) }
        }
        withAnimation(.easeOut(duration: 0.25)) { isReady = true }
    }

    /// Soft boxes in a dim room: what the foil and the plastic reflect.
    private static func studio() -> EnvironmentResource? {
        let size = CGSize(width: 512, height: 256)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [UIColor(white: 0.92, alpha: 1).cgColor, UIColor(white: 0.55, alpha: 1).cgColor, UIColor(white: 0.30, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.5, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            UIColor.white.setFill()
            for box in [CGRect(x: 40, y: 40, width: 70, height: 80), CGRect(x: 210, y: 25, width: 110, height: 45), CGRect(x: 400, y: 50, width: 60, height: 90)] {
                UIBezierPath(roundedRect: box, cornerRadius: 12).fill()
            }
        }
        return image.cgImage.flatMap { try? EnvironmentResource(equirectangular: $0) }
    }
}

private extension Entity {
    func visit(_ action: (Entity) -> Void) {
        action(self)
        for child in children { child.visit(action) }
    }
}

enum WalletShape {
    static let passport: SIMD2<Float> = [0.98, 1.38]
    static let card: SIMD2<Float> = [1.72, 1.085]
    static let visa: SIMD2<Float> = [1.72, 1.16]
}

/// Builds the object out of thin slabs, each with its printed faces.
@MainActor
private enum WalletBuilder {
    private static let gap: Float = 0.0012

    static func make(_ document: WalletDocument) async -> (body: Entity, cover: Entity?) {
        document.kind == .passport ? await passport(document) : (await card(document), nil)
    }

    private static func card(_ document: WalletDocument) async -> Entity {
        let size = document.kind == .visa ? WalletShape.visa : WalletShape.card
        let radius: Float = document.kind == .visa ? 0.03 : 0.075
        let depth: Float = document.kind == .visa ? 0.008 : 0.022
        let root = slab(size, depth: depth, radius: radius, color: UIColor(document.kind.colors[1]))
        let front = await print(WalletFace(document: document), size, radius: radius, coat: 0.9)
        front.position.z = depth / 2 + gap
        let back = await print(WalletBack(document: document), size, radius: radius, coat: 0.9)
        back.position.z = -depth / 2 - gap
        back.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0])
        root.addChild(front)
        root.addChild(back)
        return root
    }

    private static func passport(_ document: WalletDocument) async -> (body: Entity, cover: Entity?) {
        let size = WalletShape.passport
        let board: Float = 0.014, pages: Float = 0.045
        let leather = UIColor(document.kind.colors[1])
        let root = Entity()

        let paper = slab(size - [0.035, 0.05], depth: pages, radius: 0.03, color: UIColor(red: 0.95, green: 0.93, blue: 0.87, alpha: 1))
        let page = await print(WalletPage(document: document), size - [0.035, 0.05], radius: 0.03, coat: 0)
        page.position.z = pages / 2 + gap
        paper.addChild(page)
        root.addChild(paper)

        let rear = slab(size, depth: board, radius: 0.05, color: leather)
        rear.position.z = -(pages + board) / 2
        let outside = await print(WalletCover(isFront: false), size, radius: 0.05, coat: 0)
        outside.position.z = -board / 2 - gap
        outside.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0])
        rear.addChild(outside)
        root.addChild(rear)

        // The front turns on its left edge.
        let hinge = Entity()
        hinge.position = [-size.x / 2, 0, (pages + board) / 2]
        let front = slab(size, depth: board, radius: 0.05, color: leather)
        front.position.x = size.x / 2
        let face = await print(WalletCover(isFront: true), size, radius: 0.05, coat: 0, foil: WalletCover(isFront: true, isMask: true))
        face.position.z = board / 2 + gap
        let inside = await print(WalletLining(), size, radius: 0.05, coat: 0)
        inside.position.z = -board / 2 - gap
        inside.orientation = simd_quatf(angle: .pi, axis: [0, 1, 0])
        front.addChild(face)
        front.addChild(inside)
        hinge.addChild(front)
        root.addChild(hinge)
        return (root, hinge)
    }

    private static func slab(_ size: SIMD2<Float>, depth: Float, radius: Float, color: UIColor) -> Entity {
        var options = MeshResource.ShapeExtrusionOptions()
        options.extrusionMethod = .linear(depth: depth)
        let outline = Path(roundedRect: CGRect(x: CGFloat(-size.x / 2), y: CGFloat(-size.y / 2), width: CGFloat(size.x), height: CGFloat(size.y)), cornerRadius: CGFloat(radius))
        let mesh = (try? MeshResource(extruding: outline, extrusionOptions: options)) ?? .generateBox(width: size.x, height: size.y, depth: depth)
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: color)
        material.roughness = 0.6
        material.metallic = 0.0
        return ModelEntity(mesh: mesh, materials: [material])
    }

    private static func print(_ face: some View, _ size: SIMD2<Float>, radius: Float, coat: Float, foil: (some View)? = Optional<EmptyView>.none) async -> Entity {
        var material = PhysicallyBasedMaterial()
        material.roughness = 0.55
        material.metallic = 0.0
        if let texture = await texture(face, size, .color) { material.baseColor = .init(texture: .init(texture)) }
        if let foil, let mask = await texture(foil, size, .raw) {
            material.metallic = .init(scale: 0.45, texture: .init(mask))
            material.roughness = 0.32
        }
        if coat > 0 {
            material.clearcoat = .init(floatLiteral: coat)
            material.clearcoatRoughness = 0.12
        }
        return ModelEntity(mesh: .generatePlane(width: size.x, height: size.y, cornerRadius: radius), materials: [material])
    }

    /// Faces are drawn 360 points wide per unit of the object.
    private static func texture(_ face: some View, _ size: SIMD2<Float>, _ semantic: TextureResource.Semantic) async -> TextureResource? {
        let renderer = ImageRenderer(content: face.frame(width: CGFloat(size.x) * 360, height: CGFloat(size.y) * 360).environment(\.locale, Format.locale).environment(\.colorScheme, .light).dynamicTypeSize(.large))
        renderer.scale = 2.5
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { return nil }
        return try? await TextureResource(image: image, options: .init(semantic: semantic, mipmapsMode: .allocateAndGenerateAll))
    }
}

// MARK: Printed faces

/// Fine waves, like the ones official papers are printed on.
private struct WalletWaves: View {
    var color: Color = .white

    var body: some View {
        Canvas { context, size in
            for row in stride(from: -40.0, to: size.height + 40, by: 9) {
                var line = Path()
                for x in stride(from: 0.0, through: size.width, by: 6) {
                    let y = row + sin(x / 38 + row / 60) * 16 + sin(x / 90) * 10
                    if x == 0 { line.move(to: CGPoint(x: x, y: y)) } else { line.addLine(to: CGPoint(x: x, y: y)) }
                }
                context.stroke(line, with: .color(color), lineWidth: 0.8)
            }
        }
    }
}

private struct WalletCover: View {
    let isFront: Bool
    var isMask = false

    var body: some View {
        let gold: Color = isMask ? .white : Color(red: 1.0, green: 0.84, blue: 0.50)
        ZStack {
            if isMask { Color.black } else { LinearGradient(colors: WalletDocument.Kind.passport.colors, startPoint: .topLeading, endPoint: .bottomTrailing) }
            if isFront {
                VStack(spacing: 34) {
                    Text("PASAPORTE").font(.system(size: 34, weight: .semibold, design: .serif)).tracking(5)
                    ZStack {
                        Circle().strokeBorder(lineWidth: 5)
                        Circle().strokeBorder(lineWidth: 2).padding(13)
                        Image(systemName: "globe.americas.fill").resizable().scaledToFit().padding(32)
                    }
                    .frame(width: 176, height: 176)
                    RoundedRectangle(cornerRadius: 5).strokeBorder(lineWidth: 3.5).frame(width: 46, height: 30).overlay { Circle().strokeBorder(lineWidth: 3).frame(width: 15) }
                }
                .foregroundStyle(gold)
            }
        }
    }
}

private struct WalletLining: View {
    var body: some View {
        ZStack {
            Color(red: 0.86, green: 0.91, blue: 0.86)
            WalletWaves(color: WalletDocument.Kind.passport.colors[0].opacity(0.28))
        }
    }
}

private struct WalletPrinted: View {
    let document: WalletDocument
    let fields: [WalletField]
    var size: CGFloat = 21

    var body: some View {
        VStack(alignment: .leading, spacing: size * 0.55) {
            ForEach(fields.filter { document[$0] != nil }) { field in
                let value = document[field]!
                VStack(alignment: .leading, spacing: 1) {
                    Text(field.label.uppercased()).font(.system(size: size * 0.52, weight: .semibold)).opacity(0.65)
                    Text(field.isDate ? WalletDate.dayFirst.text(Day(value)) : value).font(.system(size: size, weight: .semibold, design: field.isCode ? .monospaced : .default)).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The page of the passport with its details.
private struct WalletPage: View {
    let document: WalletDocument

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(red: 0.97, green: 0.95, blue: 0.90)
            WalletWaves(color: WalletDocument.Kind.passport.colors[0].opacity(0.16))
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Image(systemName: "person.crop.rectangle.fill").font(.system(size: 62)).opacity(0.35)
                    Text(document.holder.name).font(.system(size: 34, weight: .bold, design: .serif))
                }
                WalletPrinted(document: document, fields: [.number, .name, .birthDate, .issuedOn, .expiresOn, .authority], size: 24)
            }
            .foregroundStyle(WalletDocument.Kind.passport.colors[1])
            .padding(26)
        }
    }
}

private struct WalletFace: View {
    let document: WalletDocument

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: document.kind.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            WalletWaves(color: .white.opacity(0.13))
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(document.kind.name.uppercased()).font(.system(size: 38, weight: .heavy)).tracking(2)
                    Spacer()
                    Image(systemName: document.kind.symbol).font(.system(size: 40))
                }
                Text(document.holder.name).font(.system(size: 27, weight: .medium)).opacity(0.85)
                Spacer()
                WalletPrinted(document: document, fields: [document.mainField, .expiresOn], size: 36)
            }
            .foregroundStyle(.white)
            .padding(36)
        }
    }
}

private struct WalletBack: View {
    let document: WalletDocument

    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: document.kind.colors.reversed(), startPoint: .topLeading, endPoint: .bottomTrailing)
            WalletWaves(color: .white.opacity(0.10))
            VStack(spacing: 0) {
                Rectangle().fill(.black.opacity(0.75)).frame(height: 62).padding(.top, 34)
                WalletPrinted(document: document, fields: Array(document.kind.fields.filter { $0 != document.mainField && $0 != .expiresOn && document[$0] != nil }.prefix(4)), size: 24)
                    .padding(.horizontal, 36).padding(.top, 22)
            }
            .foregroundStyle(.white)
        }
    }
}

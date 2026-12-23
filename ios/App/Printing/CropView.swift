import SwiftUI

/// Pick the part that prints. With a photo size the crop keeps its shape.
struct CropView: View {
    let session: PrintSession
    let index: Int

    @Environment(\.dismiss) private var dismiss
    @State private var draft: Adjustment
    @State private var crop: CGRect
    @State private var start: CGRect?

    private let shape: CGFloat?
    private static let handle: CGFloat = 48
    private static let smallest: CGFloat = 0.1

    init(session: PrintSession, index: Int) {
        self.session = session
        self.index = index
        let adjustment = session.adjustments[index]
        let shape = session.cropShape(index)
        self.shape = shape
        _draft = State(initialValue: adjustment)
        _crop = State(initialValue: adjustment.region(content: session.ratio(index), frame: shape))
    }

    private var ratio: CGFloat {
        let natural = session.items[index].size.ratio
        return draft.turns % 2 == 0 ? natural : 1 / natural
    }

    /// The shape the size asks for, unless the whole photo has to show.
    private var lock: CGFloat? {
        guard session.isFramed, !draft.isWhole, let shape else { return session.isFramed && !draft.isWhole ? originalShape : nil }
        return isSideways ? 1 / shape : shape
    }

    private var isSideways: Bool { (draft.turns - session.adjustments[index].turns) % 2 != 0 }
    private var originalShape: CGFloat? {
        guard let size = session.paper.isPhoto ? session.paper.size : session.size.points else { return nil }
        return (size.ratio > 1) == (ratio > 1) ? size.ratio : 1 / size.ratio
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                GeometryReader { space in
                    let size = fitted(in: space.size)
                    canvas(size).frame(width: size.width, height: size.height).frame(width: space.size.width, height: space.size.height)
                }
                .padding(24)
                Text("Mueve el cuadro o jala las esquinas").font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button { withAnimation(.snappy) { turn() } } label: { Label("Girar", systemImage: "rotate.right").lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 36) }
                    Button { withAnimation(.snappy) { crop = largest } } label: { Label("Restablecer", systemImage: "arrow.counterclockwise").lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, minHeight: 36) }
                }
                .buttonStyle(.bordered)
                .padding(.horizontal, 20)
                if session.isFramed {
                    Toggle("Que salga completa, con orillas blancas", isOn: Binding { draft.isWhole } set: { value in
                        withAnimation(.snappy) { draft.isWhole = value; crop = largest }
                    })
                    .card()
                    .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 16)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Recortar")
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Listo", action: save) }
            }
        }
        .interactiveDismissDisabled()
    }

    private func canvas(_ size: CGSize) -> some View {
        let frame = CGRect(x: crop.minX * size.width, y: crop.minY * size.height, width: crop.width * size.width, height: crop.height * size.height)
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                context.withCGContext { cg in
                    cg.translateBy(x: size.width / 2, y: size.height / 2)
                    cg.rotate(by: CGFloat(draft.turns) * .pi / 2)
                    let upright = draft.turns % 2 == 0 ? size : size.turned
                    PrintItem.Painter(image: session.items[index].preview).paint(cg, in: CGRect(x: -upright.width / 2, y: -upright.height / 2, width: upright.width, height: upright.height))
                }
            }
            Path { $0.addRect(CGRect(origin: .zero, size: size)); $0.addRect(frame) }.fill(.black.opacity(0.55), style: FillStyle(eoFill: true)).allowsHitTesting(false)
            Rectangle().strokeBorder(.white, lineWidth: 2).shadow(radius: 2).contentShape(.rect)
                .frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
                .gesture(move(size))
                .accessibilityLabel("Recorte")
                .accessibilityValue("\(Int(max(crop.width, crop.height) * 100)) por ciento de la foto")
                .accessibilityAdjustableAction { direction in zoom(direction == .increment ? 1.1 : 0.9) }
            ForEach(Corner.allCases, id: \.self) { corner in
                Circle().fill(.white).frame(width: 22, height: 22).shadow(color: .black.opacity(0.4), radius: 3)
                    .frame(width: Self.handle, height: Self.handle).contentShape(.circle)
                    .offset(x: (corner.isRight ? frame.maxX : frame.minX) - Self.handle / 2, y: (corner.isBottom ? frame.maxY : frame.minY) - Self.handle / 2)
                    .gesture(resize(corner, size))
                    .accessibilityHidden(true)
            }
        }
    }

    private enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        var isRight: Bool { self == .topRight || self == .bottomRight }
        var isBottom: Bool { self == .bottomLeft || self == .bottomRight }
    }

    private func fitted(in space: CGSize) -> CGSize {
        let width = min(space.width, space.height * ratio)
        return CGSize(width: max(1, width), height: max(1, width / ratio))
    }

    private var largest: CGRect { lock.map { Adjustment.centered(content: ratio, frame: $0) } ?? CGRect(x: 0, y: 0, width: 1, height: 1) }

    private func move(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let from = start ?? crop
                start = from
                crop.origin = CGPoint(x: (from.minX + value.translation.width / size.width).clamped(to: 0 ... max(0, 1 - from.width)), y: (from.minY + value.translation.height / size.height).clamped(to: 0 ... max(0, 1 - from.height)))
            }
            .onEnded { _ in start = nil }
    }

    private func resize(_ corner: Corner, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let from = start ?? crop
                start = from
                // The opposite corner stays where it is.
                let roomX = corner.isRight ? 1 - from.minX : from.maxX, roomY = corner.isBottom ? 1 - from.minY : from.maxY
                var width = (from.width + (corner.isRight ? 1 : -1) * value.translation.width / size.width).clamped(to: min(Self.smallest, roomX) ... roomX)
                var height = (from.height + (corner.isBottom ? 1 : -1) * value.translation.height / size.height).clamped(to: min(Self.smallest, roomY) ... roomY)
                if let lock {
                    let shape = lock / ratio
                    width = min(max(width, height * shape), roomX, roomY * shape)
                    height = width / shape
                }
                crop = CGRect(x: corner.isRight ? from.minX : from.maxX - width, y: corner.isBottom ? from.minY : from.maxY - height, width: width, height: height)
            }
            .onEnded { _ in start = nil }
    }

    private func zoom(_ factor: CGFloat) {
        let limit = min(1 / crop.width, 1 / crop.height)
        let factor = min(factor, limit)
        guard crop.width * factor >= Self.smallest, crop.height * factor >= Self.smallest else { return }
        let size = CGSize(width: crop.width * factor, height: crop.height * factor)
        crop = CGRect(x: (crop.midX - size.width / 2).clamped(to: 0 ... max(0, 1 - size.width)), y: (crop.midY - size.height / 2).clamped(to: 0 ... max(0, 1 - size.height)), width: size.width, height: size.height)
    }

    private func turn() {
        draft.crop = crop
        draft = draft.turnedRight
        crop = draft.crop ?? largest
    }

    private func save() {
        draft.crop = crop == largest ? nil : crop
        session.adjust(index, draft)
        dismiss()
    }
}

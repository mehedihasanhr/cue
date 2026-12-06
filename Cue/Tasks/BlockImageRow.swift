import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Images side by side, as one block: each drawn at the same height, the row as wide as
/// the column (or less, at the tallest they may be), so pictures of any shape line up.
/// Each image drags by itself — along the row, into another row, or out of it onto a
/// line of its own — and a click opens it in the viewer.
struct ImageRowView: View {
    let id: UUID
    let images: [DocImage]
    let model: BlockEditorModel
    @State private var hovering = false
    /// The row's height while its handle is dragged, and what it was when the drag began.
    @State private var dragging: CGFloat?
    @State private var dragStart: CGFloat?
    @State private var size: CGSize = .zero

    /// A row grows no taller than this until it is resized, however few the images.
    static let tallest: CGFloat = 320
    static let spacing: CGFloat = 8
    private static let lowest: CGFloat = 60

    /// The height the row was resized to: its widths are kept on its images, as Obsidian
    /// keeps them (`![alt|420]`), so the first one's width over its shape gives it.
    private var storedHeight: CGFloat? {
        guard let first = images.first, let width = ImageSize.split(first.alt).width else { return nil }
        return width / ratio(first)
    }

    var body: some View {
        let ratios = images.map(ratio)
        ImageRowLayout(ratios: ratios, spacing: Self.spacing, tallest: dragging ?? storedHeight ?? Self.tallest) {
            ForEach(Array(zip(keys, images.indices)), id: \.0) { _, index in
                RowImage(block: id, index: index, count: images.count, image: images[index], model: model)
            }
        }
        // Moving along the row: the images slide to their new places rather than jump.
        // Resizing follows the pointer, so it is not animated.
        .animation(dragging == nil ? .spring(duration: 0.3, bounce: 0) : nil, value: images)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { size = proxy.size }
                    .onChange(of: proxy.size) { _, value in size = value }
            }
        }
        .overlay(alignment: .trailing) { handle(ratios: ratios) }
        .onHover { hovering = $0 }
    }

    /// The bar on the row's right edge: dragged out or in, every image grows or shrinks
    /// with the others, keeping one height; a double-click fits the row to the column again.
    private func handle(ratios: [CGFloat]) -> some View {
        let showing = (hovering || dragging != nil) && !model.isDragging
        let total = ratios.reduce(0, +)
        let gaps = Self.spacing * CGFloat(max(images.count - 1, 0))
        return Capsule(style: .continuous)
            .fill(NotionStyle.accent)
            .overlay(Capsule(style: .continuous).strokeBorder(.white, lineWidth: 1.5))
            .frame(width: 8, height: 46)
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .opacity(showing ? 1 : 0)
            .animation(.easeOut(duration: 0.12), value: showing)
            .padding(.trailing, 5)
            // Bigger than it looks: an 8-point bar is hard to hit on purpose.
            .contentShape(Rectangle().inset(by: -12))
            .onHover { over in
                if over { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        guard total > 0 else { return }
                        let start = dragStart ?? size.height
                        if dragStart == nil { dragStart = start }
                        let width = start * total + gaps + value.translation.width
                        dragging = max((width - gaps) / total, Self.lowest)
                    }
                    .onEnded { _ in
                        defer { dragging = nil; dragStart = nil }
                        // Never taller than the row can be drawn at (the column's width
                        // stops it): the height it shows at the end of the drag.
                        guard let dragged = dragging else { return }
                        let height = min(dragged, max(size.height, Self.lowest))
                        let sized = zip(images, ratios).map { image, ratio in
                            DocImage(alt: ImageSize.join(text: ImageSize.split(image.alt).text, width: (ratio * height).rounded()), source: image.source)
                        }
                        model.update(id, .images(sized))
                    }
            )
            .onTapGesture(count: 2) {
                model.update(id, .images(images.map { DocImage(alt: ImageSize.split($0.alt).text, source: $0.source) }))
            }
            .help("Drag to resize the row, double-click to fit it to the page")
    }

    /// Stable names for the images, so one moved along the row keeps its view (and
    /// slides there): its source, counted when the same image is in the row twice.
    private var keys: [String] {
        var seen: [String: Int] = [:]
        return images.map { image in
            seen[image.source, default: 0] += 1
            return "\(image.source)#\(seen[image.source]!)"
        }
    }

    private func ratio(_ image: DocImage) -> CGFloat {
        guard let url = model.services.imageURL(image.source), let picture = ImageCache.image(at: url),
              picture.size.height > 0 else { return 1 }
        return picture.size.width / picture.size.height
    }
}

/// Lays images out in a line at one height: the height that makes them fill the width
/// offered, but no taller than `tallest` (then the row is narrower than the column).
struct ImageRowLayout: Layout {
    var ratios: [CGFloat]
    var spacing: CGFloat
    var tallest: CGFloat

    private func height(for width: CGFloat) -> CGFloat {
        let total = ratios.reduce(0, +)
        guard total > 0 else { return 0 }
        let room = width - spacing * CGFloat(max(ratios.count - 1, 0))
        return max(min(room / total, tallest), 24)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 720
        let height = height(for: width)
        let used = ratios.reduce(0) { $0 + $1 * height } + spacing * CGFloat(max(ratios.count - 1, 0))
        return CGSize(width: min(used, width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let height = height(for: proposal.width ?? bounds.width)
        var x = bounds.minX
        for (subview, ratio) in zip(subviews, ratios) {
            let width = ratio * height
            subview.place(at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
            x += width + spacing
        }
    }
}

/// One image in a row: a frame under the pointer, a click to view it, dragged by itself.
private struct RowImage: View {
    let block: UUID
    let index: Int
    let count: Int
    let image: DocImage
    let model: BlockEditorModel
    @State private var hovering = false
    @State private var size: CGSize = .zero

    private var dragged: Bool { model.draggingImage == .init(block: block, index: index) }

    var body: some View {
        let url = model.services.imageURL(image.source)
        let picture = url.flatMap(ImageCache.image(at:))
        Group {
            if let picture {
                Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo").font(.system(size: 18)).foregroundStyle(NotionStyle.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NotionStyle.field)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(NotionStyle.accent, lineWidth: 1.5)
                .opacity(hovering && !model.isDragging ? 1 : 0)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .allowsHitTesting(false)
        }
        // Left behind while it is carried: a faded place-holder of itself.
        .opacity(dragged ? 0.35 : 1)
        .animation(.easeOut(duration: 0.15), value: dragged)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { if let url { model.services.openImage(url) } }
        .imageDragging(block: block, index: index, picture: picture, model: model)
        .imageDropSlots(block: block, index: index, count: count, size: size, gap: ImageRowView.spacing, model: model)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { size = proxy.size }
                    .onChange(of: proxy.size) { _, value in size = value }
            }
        }
        .help("Click to view · Drag to move it along the row, into another, or out onto a line of its own")
        .accessibilityLabel(ImageSize.split(image.alt).text.isEmpty ? "Image \(index + 1) of \(count)" : ImageSize.split(image.alt).text)
        .accessibilityAddTraits(.isButton)
    }
}

extension View {
    /// An image dragged by itself: out of its row, along it, or into another.
    func imageDragging(block: UUID, index: Int, picture: NSImage?, model: BlockEditorModel) -> some View {
        onDrag {
            model.draggingImage = .init(block: block, index: index)
            model.menuID = nil
            DragEnd.whenReleased { [model] in
                model.draggingImage = nil
                model.dropTarget = nil
            }
            return NSItemProvider(object: "cue-image:\(block.uuidString):\(index)" as NSString)
        } preview: {
            Group {
                if let picture {
                    Image(nsImage: picture).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "photo")
                }
            }
            .frame(maxWidth: 160, maxHeight: 120)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
    }

    /// An image as a place to drop: its left or right half puts what is dragged beside
    /// it (a blue bar shows where), its top or bottom edge above or below its block.
    func imageDropSlots(block: UUID, index: Int, count: Int, size: CGSize, gap: CGFloat, model: BlockEditorModel) -> some View {
        onDrop(of: [.plainText], delegate: ImageSlotDropDelegate(block: block, index: index, size: size, model: model))
            .overlay(alignment: .leading) {
                SlotBar(shown: model.dropTarget == .init(id: block, below: false, slot: index))
                    .offset(x: -(gap / 2 + 1.5))
            }
            .overlay(alignment: .trailing) {
                SlotBar(shown: index == count - 1 && model.dropTarget == .init(id: block, below: false, slot: count))
                    .offset(x: gap / 2 + 1.5)
            }
    }
}

/// The blue bar where a dragged image would go in.
private struct SlotBar: View {
    let shown: Bool

    var body: some View {
        Capsule(style: .continuous)
            .fill(NotionStyle.accent)
            .frame(width: 3)
            .padding(.vertical, 2)
            // In at once (it follows the pointer), and a touch taller as it arrives.
            .scaleEffect(y: shown ? 1 : 0.9)
            .opacity(shown ? 1 : 0)
            .animation(.easeOut(duration: 0.12), value: shown)
            .allowsHitTesting(false)
    }
}

/// Where something dragged over an image would land: beside it in its row (images
/// only), or above or below its block (its top and bottom fifth, and anything else).
private struct ImageSlotDropDelegate: DropDelegate {
    let block: UUID
    let index: Int
    let size: CGSize
    let model: BlockEditorModel

    func validateDrop(info: DropInfo) -> Bool {
        model.isDragging && info.hasItemsConforming(to: [.plainText])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        guard model.isDragging else { return nil }
        let point = info.location
        let edge = size.height * 0.2
        let target: BlockEditorModel.DropTarget?
        if model.draggedImages != nil, point.y > edge, point.y < size.height - edge {
            let slot = point.x < size.width / 2 ? index : index + 1
            target = model.isStill(at: block, slot: slot) ? nil : .init(id: block, below: false, slot: slot)
        } else {
            target = .init(id: block, below: point.y > size.height / 2)
        }
        if model.dropTarget != target { model.dropTarget = target }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if model.dropTarget?.id == block { model.dropTarget = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        withAnimation(.spring(duration: 0.3, bounce: 0)) { model.performDrop() }
    }
}

import CoreImage.CIFilterBuiltins
import SwiftUI

/// The cover as wide as the screen. Further down it melts into the page, and there the title stands.
struct CoverFront: View {
    @Environment(Library.self) private var library
    let book: Book
    let width: CGFloat
    /// Where the title begins.
    let title: CGFloat
    /// The colour of the page it melts into.
    let paper: Color
    /// What the clock and the buttons lie on.
    let bar: CGFloat
    @State private var sharp: UIImage?
    @State private var melted: UIImage?

    /// How far below the title the cover can still be seen.
    static let below: CGFloat = 270
    /// How far above the title it begins to melt. Less on a low screen, so there is some of the cover left to see.
    private var above: CGFloat { min(150, title * 0.4) }

    /// How tall a cover is for its width. Those that are unusually narrow or wide are cut a little.
    nonisolated static func shape(of image: UIImage?) -> CGFloat {
        guard let image, image.size.width > 0 else { return 1.5 }
        return min(1.6, max(1, image.size.height / image.size.width))
    }

    private var height: CGFloat { title + Self.below }

    var body: some View {
        ZStack(alignment: .top) {
            paper
            if let image = sharp ?? Covers.shared.known(book) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: width, height: width * Self.shape(of: image), alignment: .top).clipped()
                    // A tall cover would make everything here as tall as itself, and the light would never reach the paper.
                    .frame(height: height, alignment: .top)
            }
            if let melted { Image(uiImage: melted).resizable().frame(width: width, height: height).transition(.opacity) }
            LinearGradient(stops: [
                .init(color: paper.opacity(0), location: (title - above * 0.8) / height), .init(color: paper.opacity(0.64), location: title / height),
                .init(color: paper.opacity(0.84), location: (title + 90) / height), .init(color: paper, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            // So the clock can be read on any cover.
            LinearGradient(colors: [paper.opacity(0.4), paper.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: bar * 1.3)
        }
        .frame(width: width, height: height, alignment: .top)
        .clipped()
        .task(id: "\(book.id) \(book.updatedAt) \(width) \(title)") {
            guard let image = await Covers.shared.image(of: book, .page, from: library) else { return }
            sharp = image
            let soft = await Self.melt(image, tall: height / width, from: (title - above) / width, to: (title + 10) / width)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.25)) { melted = soft } }
        }
        .accessibilityHidden(true)
    }

    /// Blurred more and more on the way down, and clear above. It is made once, as a picture, so it costs nothing to scroll it.
    /// All lengths are in parts of the width.
    @concurrent static func melt(_ image: UIImage, tall: CGFloat, from: CGFloat, to: CGFloat) async -> UIImage? {
        let width: CGFloat = 480, size = CGSize(width: width, height: (width * tall).rounded()), shape = shape(of: image)
        // Below its lower edge the cover goes on as its own mirror image.
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.opaque) = (1, true)
        let whole = UIGraphicsImageRenderer(size: size, format: format).image { drawing in
            let part = CGSize(width: width, height: width * shape), scale = max(1, shape * image.size.width / image.size.height)
            let all = CGSize(width: width * scale, height: width * scale * image.size.height / image.size.width)
            for number in 0...Int(size.height / part.height) {
                let context = drawing.cgContext
                context.saveGState()
                context.translateBy(x: 0, y: CGFloat(number + number % 2) * part.height)
                if number % 2 == 1 { context.scaleBy(x: 1, y: -1) }
                context.clip(to: CGRect(origin: .zero, size: part))
                image.draw(in: CGRect(origin: CGPoint(x: (width - all.width) / 2, y: 0), size: all))
                context.restoreGState()
            }
        }
        guard let picture = CIImage(image: whole) else { return nil }
        // Core Image counts from below.
        func slope(_ from: CGFloat, _ to: CGFloat) -> CIImage? {
            let slope = CIFilter.smoothLinearGradient()
            (slope.point0, slope.point1) = (CGPoint(x: 0, y: size.height - from * width), CGPoint(x: 0, y: size.height - to * width))
            (slope.color0, slope.color1) = (.black, .white)
            return slope.outputImage?.cropped(to: picture.extent)
        }
        let blur = CIFilter.maskedVariableBlur()
        (blur.inputImage, blur.mask, blur.radius) = (picture.clampedToExtent(), slope(from, to), 46)
        let blend = CIFilter.blendWithMask()
        (blend.inputImage, blend.backgroundImage, blend.maskImage) = (blur.outputImage?.cropped(to: picture.extent), CIImage(color: .clear).cropped(to: picture.extent), slope(from, from + (to - from) * 0.35))
        guard let output = blend.outputImage, let made = CIContext().createCGImage(output, from: picture.extent) else { return nil }
        return UIImage(cgImage: made)
    }
}

/// A page that begins with a cover all the way up. Pulled down, the cover grows instead of leaving the top of the screen.
struct UnderCover: ViewModifier {
    /// Where the title begins. Nil when the page has no cover at its top.
    let title: CGFloat?
    let paper: Color
    @Binding var pulled: CGFloat
    @State private var isPast = false

    func body(content: Content) -> some View {
        content
            .scrollClipDisabled(title != nil)
            .onScrollGeometryChange(for: CGFloat.self) { max(0, -$0.contentOffset.y - $0.contentInsets.top) } action: { pulled = $1 }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > (title ?? 0) - 80 } action: { isPast = $1 }
            .scrollEdgeEffectHidden(title != nil && !isPast, for: .top)
            .background(paper)
            .ignoresSafeArea(edges: title == nil ? [] : .top)
    }
}

/// The colours of a cover as light at the top of a page, fading downwards. For pages that are about more than one book.
struct CoverGlow: View {
    @Environment(Library.self) private var library
    let book: Book
    let height: CGFloat
    @State private var light: UIImage?

    var body: some View {
        // Faint enough for words to be read on the darkest and the lightest cover.
        ZStack { if let light { Image(uiImage: light).resizable().transition(.opacity) } }
            .frame(maxWidth: .infinity).frame(height: height)
            .opacity(0.42)
            .task(id: "\(book.id) \(book.updatedAt)") {
                guard let image = await Covers.shared.image(of: book, from: library) else { return light = nil }
                let made = await Self.light(of: image)
                if !Task.isCancelled { withAnimation(.easeOut(duration: 0.35)) { light = made } }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Small, for nothing in it is sharp. It fades in the picture itself, so nothing has to be done while the page is scrolled.
    @concurrent private static func light(of image: UIImage) async -> UIImage? {
        let size = CGSize(width: 120, height: 120), format = UIGraphicsImageRendererFormat()
        (format.scale, format.opaque) = (1, true)
        // The upper part, for the title of the book often stands at the bottom.
        let whole = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: size.width, height: size.width * CoverFront.shape(of: image)))
        }
        guard let picture = CIImage(image: whole) else { return nil }
        let blur = CIFilter.gaussianBlur()
        (blur.inputImage, blur.radius) = (picture.clampedToExtent(), 14)
        let slope = CIFilter.smoothLinearGradient()
        (slope.point0, slope.point1, slope.color0, slope.color1) = (.zero, CGPoint(x: 0, y: size.height * 0.62), .black, .white)
        let blend = CIFilter.blendWithMask()
        (blend.inputImage, blend.backgroundImage, blend.maskImage) = (blur.outputImage?.cropped(to: picture.extent), CIImage(color: .clear).cropped(to: picture.extent), slope.outputImage?.cropped(to: picture.extent))
        guard let output = blend.outputImage, let made = CIContext().createCGImage(output, from: picture.extent) else { return nil }
        return UIImage(cgImage: made)
    }
}

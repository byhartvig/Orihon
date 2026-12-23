import SwiftUI
import VisionKit

/// A picture from a book, as a file.
struct Picture: Identifiable {
    let file: URL
    let image: UIImage
    var id: URL { file }

    init?(_ file: URL) {
        guard let image = UIImage(contentsOfFile: file.path(percentEncoded: false)) else { return nil }
        (self.file, self.image) = (file, image)
    }
}

/// A map or a drawing by itself, where it can be brought closer.
struct PictureView: View {
    @Environment(\.dismiss) private var dismiss
    let picture: Picture

    var body: some View {
        NavigationStack {
            Closer(image: picture.image, says: picture.file.deletingPathExtension().lastPathComponent)
                .ignoresSafeArea()
                .background(Color.page)
                .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) { ShareLink(item: picture.file) }
                }
        }
        .accessibilityAction(.escape) { dismiss() }
    }
}

private struct Closer: UIViewRepresentable {
    let image: UIImage
    let says: String

    func makeUIView(context: Context) -> PictureScroll { PictureScroll(image, says: says) }
    func updateUIView(_ view: PictureScroll, context: Context) {}
}

/// The whole picture at first. Two fingers or two taps bring it closer, and its words can be chosen like any others.
private final class PictureScroll: UIScrollView, UIScrollViewDelegate {
    private let picture: UIImageView
    private var room = CGRect.zero

    init(_ image: UIImage, says: String) {
        picture = UIImageView(image: image)
        super.init(frame: .zero)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        decelerationRate = .fast
        // Drawings are often lines without a paper of their own.
        picture.backgroundColor = .white
        picture.isUserInteractionEnabled = true
        picture.isAccessibilityElement = true
        picture.accessibilityTraits = .image
        picture.accessibilityLabel = says
        addSubview(picture)
        let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
        twice.numberOfTapsRequired = 2
        addGestureRecognizer(twice)
        guard ImageAnalyzer.isSupported else { return }
        let words = ImageAnalysisInteraction()
        words.preferredInteractionTypes = .textSelection
        words.isSupplementaryInterfaceHidden = true
        picture.addInteraction(words)
        Task { words.analysis = try? await ImageAnalyzer().analyze(image, configuration: .init([.text])) }
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let now = bounds.size == .zero ? .zero : CGRect(origin: .zero, size: bounds.size).inset(by: safeAreaInsets)
        // Also when the phone is turned or folded.
        guard now != room, now.width > 0, now.height > 0, let size = picture.image?.size, size.width > 0, size.height > 0 else { return }
        room = now
        zoomScale = 1
        let scale = min(now.width / size.width, now.height / size.height)
        picture.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        contentSize = picture.frame.size
        // Far enough in to read the smallest names, whatever the picture is made of.
        maximumZoomScale = max(4, 2 / scale)
        settle()
        contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
    }

    /// In the middle for as long as it is smaller than the screen.
    private func settle() {
        let across = max(0, room.width - contentSize.width) / 2, down = max(0, room.height - contentSize.height) / 2
        contentInset = UIEdgeInsets(top: room.minY + down, left: room.minX + across, bottom: bounds.height - room.maxY + down, right: bounds.width - room.maxX + across)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { settle() }

    @objc private func tappedTwice(_ tap: UITapGestureRecognizer) {
        guard zoomScale < 1.05 else { return setZoomScale(1, animated: true) }
        let point = tap.location(in: picture), closer = min(3, maximumZoomScale), size = CGSize(width: bounds.width / closer, height: bounds.height / closer)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

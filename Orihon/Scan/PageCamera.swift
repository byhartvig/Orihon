import AVFoundation
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// A picture to be read. Nothing changes it while it is passed on, which is why it may be used from any thread.
nonisolated struct PageSight: @unchecked Sendable {
    enum Picture { case video(CVPixelBuffer), still(CGImage) }
    let picture: Picture
    /// How much it must be turned to stand upright.
    let angle: Int

    var orientation: CGImagePropertyOrientation { [.up, .right, .down, .left][(angle / 90 % 4 + 4) % 4] }

    /// Upright, in parts of its width.
    var tall: CGFloat {
        let (width, height) = switch picture {
        case .video(let buffer): (CGFloat(CVPixelBufferGetWidth(buffer)), CGFloat(CVPixelBufferGetHeight(buffer)))
        case .still(let image): (CGFloat(image.width), CGFloat(image.height))
        }
        return angle / 90 % 2 == 0 ? height / width : width / height
    }

    /// Where something upright is in the picture as the camera took it, from 0 to 1.
    func inCamera(_ point: CGPoint) -> CGPoint {
        switch orientation {
        case .right: CGPoint(x: point.y, y: 1 - point.x)
        case .down: CGPoint(x: 1 - point.x, y: 1 - point.y)
        case .left: CGPoint(x: 1 - point.y, y: point.x)
        default: point
        }
    }
}

/// The camera over a book. It films all the time, and picks out a picture when the page lies still.
/// Everything it does happens on its own queue, which is why it may be used from any thread.
nonisolated final class PageCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    let frames: AsyncStream<PageSight>
    private let found: AsyncStream<PageSight>.Continuation
    private let queue = DispatchQueue(label: "dk.byhartvig.orihon.pages", qos: .userInitiated)
    private var device: AVCaptureDevice?
    private var steady = Steady()
    /// A picture is being read. The next has to wait.
    private var isBusy = false
    private var angle = 90
    /// Over a table a phone can't tell which way it is held, so the ways that weren't tried yet are, until there is something to read.
    private var turn = 0, tries = 0

    override init() {
        (frames, found) = AsyncStream.makeStream(of: PageSight.self, bufferingPolicy: .bufferingNewest(1))
        super.init()
    }

    /// False when there is no camera.
    func start() async -> Bool {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.begin()) } }
    }

    func stop() { queue.async { self.session.stopRunning() } }

    func turned(_ angle: Double) { queue.async { self.angle = Int(angle.rounded()) } }

    func light(_ isOn: Bool) {
        queue.async {
            guard let device = self.device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
            device.torchMode = isOn ? .on : .off
            device.unlockForConfiguration()
        }
    }

    /// The picture has been read. `isDone` when the page is finished with, and it is time for the next one.
    func next(isDone: Bool, isReadable: Bool) {
        queue.async {
            if isDone { self.steady.finish() }
            if isReadable {
                (self.turn, self.tries) = ((self.turn + Self.turns[self.tries % 6]) % 360, 0)
            } else {
                self.tries += 1
            }
            self.isBusy = false
        }
    }

    @objc private func warmed() { queue.async { self.slowDown() } }

    /// Large pictures many times a second make the phone warm, and a page that lies still doesn't need them. A warm phone gets even fewer.
    private func slowDown() {
        guard let device else { return }
        let rate: Double = [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) ? 12 : 20
        guard device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= rate && rate <= $0.maxFrameRate }), (try? device.lockForConfiguration()) != nil else { return }
        device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: CMTimeScale(rate))
        device.unlockForConfiguration()
    }

    private static let turns = [0, 90, 0, 270, 0, 180]

    private func begin() -> Bool {
        if session.inputs.isEmpty {
            let output = AVCaptureVideoDataOutput()
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input), session.canAddOutput(output) else { return false }
            self.device = device
            session.beginConfiguration()
            session.addInput(input)
            // The words of two pages are small, and need all the detail there is.
            if session.canSetSessionPreset(.hd4K3840x2160) { session.sessionPreset = .hd4K3840x2160 }
            session.addOutput(output)
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
            session.commitConfiguration()
            if (try? device.lockForConfiguration()) != nil {
                if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
                device.unlockForConfiguration()
            }
            slowDown()
            NotificationCenter.default.addObserver(self, selector: #selector(warmed), name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        }
        isBusy = false
        session.startRunning()
        return true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let isTime = steady.see(Self.small(buffer), at: CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
        guard isTime, !isBusy else { return }
        isBusy = true
        found.yield(PageSight(picture: .video(buffer), angle: angle + turn + Self.turns[tries % 6]))
    }

    /// How light it is in 32 by 24 places.
    private static func small(_ buffer: CVPixelBuffer) -> [Float] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard CVPixelBufferIsPlanar(buffer), let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return [] }
        let width = CVPixelBufferGetWidthOfPlane(buffer, 0), height = CVPixelBufferGetHeightOfPlane(buffer, 0), row = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        let light = base.assumingMemoryBound(to: UInt8.self), across = width / 32, down = height / 24
        return (0..<24).flatMap { y in
            (0..<32).map { x in
                var sum = 0
                for dy in 0..<6 { for dx in 0..<6 { sum += Int(light[(y * down + dy * down / 6) * row + x * across + dx * across / 6]) } }
                return Float(sum) / (36 * 255)
            }
        }
    }
}

/// Reads a picture with Apple's own recognition of text, on the phone. The picture isn't sent anywhere, and only a cover is kept.
nonisolated enum PageReader {
    struct Cover: Sendable { var picture: Data; var title: String; var author: String }

    struct Seen: Sendable {
        var opening: PageMaker.Opening
        var words: Set<String>
        /// From 0 to 1.
        var sureness: Double
        var cover: Cover?
        /// The lines that were kept, as the ends of their lower edges in the picture as the camera took it, and how tall they are there.
        var lines: [[CGPoint]]
    }

    @concurrent static func read(_ frame: PageSight, wantsCover: Bool) async -> Seen {
        let request = VNRecognizeTextRequest(), known = (try? request.supportedRecognitionLanguages()) ?? []
        let mine = Locale.preferredLanguages.compactMap { language in known.first { $0.prefix(2) == language.prefix(2) } }
        let languages = (mine + ["en-US"]).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        func prepare(_ request: VNRecognizeTextRequest) {
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            // Half of what is printed on a page would be too small otherwise.
            request.minimumTextHeight = 0
            request.recognitionLanguages = languages
        }
        prepare(request)
        let shape = VNDetectDocumentSegmentationRequest()
        let handler = switch frame.picture {
        case .video(let buffer): VNImageRequestHandler(cvPixelBuffer: buffer, orientation: frame.orientation)
        case .still(let image): VNImageRequestHandler(cgImage: image, orientation: frame.orientation)
        }
        // One by one: when the one can't, the other still may.
        try? handler.perform([request])
        if wantsCover { try? handler.perform([shape]) }

        let tall = frame.tall
        var sure: [Double] = []
        func words(_ request: VNRecognizeTextRequest) -> [[SeenWord]] {
            let part = request.regionOfInterest
            func place(_ point: CGPoint) -> CGPoint { CGPoint(x: part.minX + point.x * part.width, y: (1 - part.minY - point.y * part.height) * tall) }
            return (request.results ?? []).compactMap { observation in
                guard let text = observation.topCandidates(1).first else { return nil }
                let words = text.string.split(separator: " ").compactMap { word -> SeenWord? in
                    guard let box = try? text.boundingBox(for: word.startIndex..<word.endIndex) else { return nil }
                    let start = place(box.bottomLeft), end = place(box.bottomRight), top = place(box.topLeft)
                    return SeenWord(text: String(word), start: start, end: end, height: hypot(top.x - start.x, top.y - start.y))
                }
                sure += words.map { _ in Double(text.confidence) }
                return words.isEmpty ? nil : words
            }
        }
        var lines = words(request), opening = PageMaker.read(lines, tall: tall)
        func part(_ place: CGRect) -> CGRect { CGRect(x: place.minX, y: 1 - place.maxY / tall, width: place.width, height: place.height / tall).intersection(CGRect(x: 0, y: 0, width: 1, height: 1)) }
        // Two pages in one picture are small, and Apple may leave out half a line. Each is read again by itself.
        for place in opening.places {
            let closer = VNRecognizeTextRequest()
            prepare(closer)
            closer.regionOfInterest = part(place.frame)
            try? handler.perform([closer])
            lines = PageMaker.better(lines, words(closer), in: place)
        }
        opening = PageMaker.read(lines, tall: tall)
        for margin in PageMaker.margins(opening, tall: tall) {
            let closer = VNRecognizeTextRequest()
            closer.recognitionLevel = .accurate
            closer.usesLanguageCorrection = false
            closer.minimumTextHeight = 0
            closer.recognitionLanguages = ["en-US"]
            closer.regionOfInterest = part(margin)
            try? handler.perform([closer])
            // Lines of the page itself may look in.
            lines += words(closer).filter { $0.count == 1 && $0[0].text.count < 5 && Int($0[0].text) != nil }
        }
        opening = PageMaker.read(lines, tall: tall)
        let marks = opening.sheets.flatMap(\.lines).compactMap { line -> [CGPoint]? in
            guard let first = line.first, let last = line.last else { return nil }
            let height = line.map(\.height).max() ?? 0
            return [first.start, last.end, CGPoint(x: last.end.x, y: last.end.y - height), CGPoint(x: first.start.x, y: first.start.y - height)].map { frame.inCamera(CGPoint(x: $0.x, y: $0.y / tall)) }
        }
        return Seen(
            opening: opening, words: Set(lines.flatMap { $0.flatMap { ScannedPage.words($0.text) } }), sureness: sure.isEmpty ? 0 : sure.reduce(0, +) / Double(sure.count),
            cover: wantsCover ? shape.results?.first.flatMap { cover(in: frame, at: $0, lines, tall) } ?? edges(handler).lazy.compactMap { cover(in: frame, at: $0, lines, tall) }.first : nil, lines: marks
        )
    }

    /// The rectangles that are seen, the largest first, for when what lies there wasn't found, or isn't like the front of a book.
    private static func edges(_ handler: VNImageRequestHandler) -> [VNRectangleObservation] {
        let request = VNDetectRectanglesRequest()
        (request.minimumAspectRatio, request.maximumAspectRatio, request.minimumSize, request.maximumObservations, request.quadratureTolerance) = (0.45, 1, 0.3, 8, 25)
        request.minimumConfidence = 0.5
        try? handler.perform([request])
        return (request.results ?? []).sorted { $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height }
    }

    /// The front of a book, seen straight on.
    private static func cover(in frame: PageSight, at shape: VNRectangleObservation, _ lines: [[SeenWord]], _ tall: CGFloat) -> Cover? {
        let width = hypot(shape.topRight.x - shape.topLeft.x, (shape.topRight.y - shape.topLeft.y) * tall), height = hypot(shape.bottomLeft.x - shape.topLeft.x, (shape.bottomLeft.y - shape.topLeft.y) * tall)
        guard shape.confidence >= 0.5, width * height > tall * 0.12, height > width * 1.08, height < width * 2.2 else { return nil }
        let image = switch frame.picture {
        case .video(let buffer): CIImage(cvPixelBuffer: buffer).oriented(frame.orientation)
        case .still(let still): CIImage(cgImage: still).oriented(frame.orientation)
        }
        func corner(_ point: CGPoint) -> CGPoint { CGPoint(x: image.extent.minX + point.x * image.extent.width, y: image.extent.minY + point.y * image.extent.height) }
        let straight = CIFilter.perspectiveCorrection()
        straight.inputImage = image
        (straight.topLeft, straight.topRight, straight.bottomLeft, straight.bottomRight) = (corner(shape.topLeft), corner(shape.topRight), corner(shape.bottomLeft), corner(shape.bottomRight))
        guard let front = straight.outputImage, front.extent.height > 0 else { return nil }
        let scale = min(1, 1400 / front.extent.height), small = front.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let picture = CIContext().jpegRepresentation(of: small, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.85]) else { return nil }
        let (title, author) = names(lines)
        return Cover(picture: picture, title: title, author: author)
    }

    /// What is printed largest is most likely the title, and one can correct it.
    private static func names(_ lines: [[SeenWord]]) -> (title: String, author: String) {
        let rows = lines.map { line in (text: line.map(\.text).joined(separator: " "), height: line.map(\.height).max() ?? 0) }
        guard let largest = rows.map(\.height).max() else { return ("", "") }
        func plain(_ text: String) -> String { text == text.uppercased() ? text.localizedCapitalized : text }
        let title = rows.filter { $0.height > largest * 0.7 }.map(\.text).joined(separator: " ")
        let author = rows.filter { $0.height <= largest * 0.7 && (2...4).contains($0.text.split(separator: " ").count) && $0.text.allSatisfy { !$0.isNumber } }.max { $0.height < $1.height }?.text ?? ""
        return (plain(title), plain(author))
    }
}

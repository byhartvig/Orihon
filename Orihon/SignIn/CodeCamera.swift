import AVFoundation
import CoreImage
import SwiftUI

/// The camera while it looks for a code. Everything it does happens on its own queue, which is why it may be used from any thread.
nonisolated final class CodeCamera: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    /// A code, and where its corners are in the picture, from 0 to 1.
    struct Seen: Sendable { let text: String; let corners: [CGPoint] }

    let session = AVCaptureSession()
    let codes: AsyncStream<Seen>
    private let found: AsyncStream<Seen>.Continuation
    private let queue = DispatchQueue(label: "dk.byhartvig.orihon.codes")

    override init() {
        (codes, found) = AsyncStream.makeStream(of: Seen.self, bufferingPolicy: .bufferingNewest(1))
        super.init()
    }

    /// False when there is no camera.
    func start() async -> Bool {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.begin()) } }
    }

    func stop() { queue.async { self.session.stopRunning() } }

    private func begin() -> Bool {
        if session.inputs.isEmpty {
            let output = AVCaptureMetadataOutput()
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input), session.canAddOutput(output) else { return false }
            session.beginConfiguration()
            session.addInput(input)
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: queue)
            // Which kinds there are is only known once the output is part of the session.
            if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
            session.commitConfiguration()
        }
        session.startRunning()
        return true
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        for case let code as AVMetadataMachineReadableCodeObject in objects {
            if let text = code.stringValue, code.corners.count == 4 { return _ = found.yield(Seen(text: text, corners: code.corners)) }
        }
    }

    /// The code in a still picture, for the test: the simulator has no camera.
    static func code(in picture: UIImage) -> Seen? {
        guard let image = CIImage(image: picture), let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return nil }
        let size = image.extent.size
        return detector.features(in: image).lazy.compactMap { $0 as? CIQRCodeFeature }.first.flatMap { code in
            code.messageString.map { text in Seen(text: text, corners: [code.topLeft, code.topRight, code.bottomRight, code.bottomLeft].map { CGPoint(x: $0.x / size.width, y: 1 - $0.y / size.height) }) }
        }
    }
}

/// Four corners on the screen, clockwise from the upper left.
nonisolated struct Quad: Equatable, Sendable {
    var corners: [CGPoint]

    init(_ rect: CGRect) { corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)] }

    /// Around a code, with a little air. The code may be seen from any side, and the frame shouldn't twist on its way to it.
    init(around points: [CGPoint]) {
        let middle = CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count), y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
        let turned = points.sorted { atan2($0.y - middle.y, $0.x - middle.x) < atan2($1.y - middle.y, $1.x - middle.x) }
        let first = turned.indices.min { turned[$0].x + turned[$0].y < turned[$1].x + turned[$1].y } ?? 0
        corners = turned.indices.map { index in
            let point = turned[(first + index) % turned.count]
            return CGPoint(x: middle.x + (point.x - middle.x) * 1.16, y: middle.y + (point.y - middle.y) * 1.16)
        }
    }

    var middle: CGPoint { CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4) }
    var bottom: CGFloat { corners.map(\.y).max() ?? 0 }

    typealias Animated = AnimatablePair<AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>, AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData>>
    var animated: Animated {
        get { .init(.init(corners[0].animatableData, corners[1].animatableData), .init(corners[2].animatableData, corners[3].animatableData)) }
        set {
            corners[0].animatableData = newValue.first.first
            corners[1].animatableData = newValue.first.second
            corners[2].animatableData = newValue.second.first
            corners[3].animatableData = newValue.second.second
        }
    }

    func outline(_ radius: CGFloat) -> Path {
        var path = Path()
        path.move(to: Self.between(corners[3], corners[0], 0.5))
        for index in 0..<4 { path.addArc(tangent1End: corners[index], tangent2End: corners[(index + 1) % 4], radius: radius) }
        path.closeSubpath()
        return path
    }

    static func between(_ a: CGPoint, _ b: CGPoint, _ part: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part) }
}

/// The four corners of a frame that moves by itself onto the code.
nonisolated struct Brackets: Shape {
    var quad: Quad
    var animatableData: Quad.Animated { get { quad.animated } set { quad.animated = newValue } }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for index in 0..<4 {
            let corner = quad.corners[index], before = quad.corners[(index + 3) % 4], after = quad.corners[(index + 1) % 4]
            path.move(to: Quad.between(corner, before, 0.24))
            path.addArc(tangent1End: corner, tangent2End: after, radius: min(30, hypot(after.x - corner.x, after.y - corner.y) * 0.18))
            path.addLine(to: Quad.between(corner, after, 0.24))
        }
        return path
    }
}

/// Everything but the frame.
nonisolated struct Around: Shape {
    var quad: Quad
    var animatableData: Quad.Animated { get { quad.animated } set { quad.animated = newValue } }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addPath(quad.outline(min(30, hypot(quad.corners[1].x - quad.corners[0].x, quad.corners[1].y - quad.corners[0].y) * 0.18)))
        return path
    }
}

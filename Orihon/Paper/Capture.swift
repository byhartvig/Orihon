import AVFoundation
import SwiftUI

/// The camera. Everything it does happens on its own queue, which is why it may be used from any thread.
nonisolated final class Capture: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "dk.byhartvig.orihon.camera")
    private var answer: CheckedContinuation<Data?, Never>?

    /// False when there is no camera.
    func start() async -> Bool {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.begin()) } }
    }

    func stop() { queue.async { self.session.stopRunning() } }

    /// `angle` is how much the picture must be turned to stand upright.
    func take(angle: Double) async -> Data? {
        await withCheckedContinuation { next in
            queue.async {
                guard self.answer == nil, self.session.isRunning else { return next.resume(returning: nil) }
                self.answer = next
                if let connection = self.output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
                self.output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        let data = photo.fileDataRepresentation()
        queue.async {
            self.answer?.resume(returning: data)
            self.answer = nil
        }
    }

    private func begin() -> Bool {
        if session.inputs.isEmpty {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input), session.canAddOutput(output) else { return false }
            session.beginConfiguration()
            session.sessionPreset = .photo
            session.addInput(input)
            session.addOutput(output)
            session.commitConfiguration()
        }
        session.startRunning()
        return true
    }
}

/// Knows where on the screen something in the camera's picture is.
final class CameraEye {
    fileprivate weak var view: CameraPreview.Preview?
    func points(_ points: [CGPoint]) -> [CGPoint] { view.map { view in points.map { view.preview.layerPointConverted(fromCaptureDevicePoint: $0) } } ?? [] }
}

/// What the camera sees. It tells which way is up, for the picture.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    var eye: CameraEye?
    let turned: (Double) -> Void

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        view.turned = turned
        eye?.view = view
        return view
    }

    func updateUIView(_ view: Preview, context: Context) {}

    final class Preview: UIView {
        var turned: (Double) -> Void = { _ in }
        private var coordinator: AVCaptureDevice.RotationCoordinator?
        private var watching: [NSKeyValueObservation] = []

        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            if coordinator == nil, let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
                let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
                self.coordinator = coordinator
                watching = [
                    coordinator.observe(\.videoRotationAngleForHorizonLevelPreview) { [weak self] _, _ in Task { @MainActor [weak self] in self?.turn() } },
                    coordinator.observe(\.videoRotationAngleForHorizonLevelCapture) { [weak self] _, _ in Task { @MainActor [weak self] in self?.turn() } },
                ]
            }
            turn()
        }

        private func turn() {
            guard let coordinator else { return }
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            if let connection = preview.connection, connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            turned(coordinator.videoRotationAngleForHorizonLevelCapture)
        }
    }
}

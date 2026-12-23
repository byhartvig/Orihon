import AVFoundation
import SwiftUI

/// Knows where on the screen something in the camera's picture is.
final class CameraEye {
    fileprivate weak var view: CameraPreview.Preview?
    func points(_ points: [CGPoint]) -> [CGPoint] { view.map { view in points.map { view.preview.layerPointConverted(fromCaptureDevicePoint: $0) } } ?? [] }
}

/// What the camera sees. It tells how much the picture must be turned to be upright on the screen.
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
                ]
            }
            turn()
        }

        private func turn() {
            guard let coordinator else { return }
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            if let connection = preview.connection, connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            turned(angle)
        }
    }
}

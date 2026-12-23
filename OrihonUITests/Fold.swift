import XCTest

/// The hinge of an iPhone Duo. Only a simulator with iOS 27.3 or newer lets a test move it, and XCTest halts a test that tries on an older one.
@MainActor enum Fold {
    /// In degrees: 0 is closed and 180 fully open.
    static var angle: Double? {
        XCUIDevice.shared.hinge.map { Double($0.angle) * 180 / .pi }
    }

    static func set(_ degrees: Double) async throws {
        guard let hinge = XCUIDevice.shared.hinge else { return }
        // Unfolding goes by way of fully open, so the inner screen is the one that is lit.
        if degrees > 0, degrees < 180, let angle, angle < 1 {
            hinge.angle = .pi
            try await Task.sleep(for: .seconds(3))
        }
        hinge.angle = degrees * .pi / 180
        try await Task.sleep(for: .seconds(3))
    }
}

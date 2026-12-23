import XCTest

/// Folds the simulator the way Device Hub's own slider does. Apple's `XCUIHinge` can read the angle, but on GitHub's Macs it refuses to set it.
/// This is only for simulators, and only for the test: nothing here is in the app.
@MainActor enum Fold {
    private typealias Serialize = @convention(c) (AnyObject, UInt) -> Unmanaged<CFData>?
    private typealias CreateEvent = @convention(c) (CFAllocator?, UInt64, UInt32, UInt32, UInt32, UnsafePointer<UInt8>?, CFIndex, UInt32) -> Unmanaged<AnyObject>?
    private typealias CreateClient = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias Dispatch = @convention(c) (AnyObject, AnyObject) -> Void

    /// In degrees: 0 is closed and 180 fully open.
    static var angle: Double? {
        XCUIDevice.shared.hinge.map { Double($0.angle) * 180 / .pi }
    }

    /// Whether this phone has a hinge that moves when it is asked to. It is open afterwards.
    static func works() async throws -> Bool {
        guard angle != nil else { return false }
        try await set(180)
        return abs((angle ?? 0) - 180) < 1
    }

    static func set(_ degrees: Double) async throws {
        // Unfolding goes by way of fully open, so the inner screen is the one that is lit.
        if degrees > 0, degrees < 180, let angle, angle < 1 {
            send(180)
            try await Task.sleep(for: .seconds(3))
        }
        send(degrees)
        try await Task.sleep(for: .seconds(2))
        // The first move can stop a little short. A second one that differs slightly lands where it should.
        if degrees > 0, degrees < 180 {
            send(degrees - 0.001)
            try await Task.sleep(for: .seconds(1))
        }
    }

    private static func send(_ degrees: Double) {
        guard let kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let serialize = dlsym(kit, "IOCFSerialize"),
              let createEvent = dlsym(kit, "IOHIDEventCreateVendorDefinedEvent"),
              let createClient = dlsym(kit, "IOHIDEventSystemClientCreate"),
              let dispatch = dlsym(kit, "IOHIDEventSystemClientDispatchEvent") else { return print("Pose: no way to move the hinge") }
        let message: NSDictionary = ["provider": "com.apple.Virtualization.VirtualMachines", "source": "hinge-slider-control", "type": "range", "value": NSNumber(value: degrees)]
        guard let data = unsafeBitCast(serialize, to: Serialize.self)(message, 1)?.takeRetainedValue(),
              let event = unsafeBitCast(createEvent, to: CreateEvent.self)(nil, mach_absolute_time(), 0xff61, 0x5b, 0, CFDataGetBytePtr(data), CFDataGetLength(data), 0)?.takeRetainedValue(),
              let client = unsafeBitCast(createClient, to: CreateClient.self)(nil)?.takeRetainedValue() else { return print("Pose: the hinge's message can't be made") }
        unsafeBitCast(dispatch, to: Dispatch.self)(client, event)
    }
}

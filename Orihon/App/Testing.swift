import Foundation

/// What the test in the simulator can't wait for, or doesn't have. None of it is in the app people get.
enum Testing {
    #if DEBUG
    private static let values = ProcessInfo.processInfo.environment
    /// How long ten minutes are, in seconds.
    static let sitting = values["ORIHON_SITTING"].flatMap(Double.init)
    /// How many days it is later than today.
    static let days = values["ORIHON_DAYS"].flatMap(Int.init) ?? 0
    /// The picture to use instead of a camera.
    static let page = values["ORIHON_PAGE"].flatMap { URL(string: $0) }
    #else
    static let sitting: Double? = nil
    static let days = 0
    static let page: URL? = nil
    #endif
}

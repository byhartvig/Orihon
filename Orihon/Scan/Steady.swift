import Foundation

/// Knows from small grey pictures when the camera and the page lie still enough to be read.
nonisolated struct Steady: Sendable {
    /// How much two pictures in a row may differ. Someone's hand is never quite still.
    private static let much: Float = 0.018
    private var before: [Float] = []
    private var since: Double?
    private var restless: Double?
    private var tried: Double?
    /// Something has moved since the last picture was picked out.
    private var hasMoved = false
    /// The page has been read, and there is nothing to do until something moves.
    private var isFinished = false

    /// `picture` is brightness from 0 to 1. True when it is time to look for a page: as soon as it lies still, then now and then,
    /// and also when it never quite does.
    mutating func see(_ picture: [Float], at time: Double) -> Bool {
        defer { before = picture }
        guard before.count == picture.count, !picture.isEmpty else { return false }
        // The light may change without anything moving.
        let count = Float(picture.count), lighter = zip(picture, before).reduce(Float(0)) { $0 + $1.0 - $1.1 } / count
        let moved = zip(picture, before).reduce(Float(0)) { $0 + abs($1.0 - $1.1 - lighter) } / count
        if moved > Self.much {
            (since, isFinished, hasMoved, restless) = (nil, false, true, restless ?? time)
        } else if since == nil {
            since = time
        }
        let isStill = since.map { time - $0 >= 0.3 } ?? false, last = tried ?? time
        if isStill { restless = nil }
        if tried == nil { tried = time }
        // A page turned very slowly may never have moved enough to be noticed.
        guard isStill && !isFinished && time - last >= 0.5 || isStill && time - last >= 3 || time - last >= 2.5 && restless.map({ time - $0 >= 2.5 }) == true else { return false }
        (tried, hasMoved) = (time, false)
        return true
    }

    /// The page may have been turned already, while it was read.
    mutating func finish() { isFinished = !hasMoved }
}

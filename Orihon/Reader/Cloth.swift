import CoreGraphics
import simd

/// The ribbon as a piece of cloth: a chain of points with weight, stiffness and air around it, hanging out of the top of the book.
/// Point 0 is the end one pulls. Distances are in points, times in seconds, and z is towards the reader.
struct Cloth {
    typealias Point = SIMD3<Double>

    private static let step = 1.0 / 240
    private static let count = 54
    private static let length = 6.0

    /// Where it hangs, across.
    let x: Double
    /// How much of it is out when nothing is marked, and when something is.
    var tip: Double
    var long: Double
    var isMarked: Bool
    /// How much is out when it was pulled all the way for ten minutes, and how much is left of them, from 1 to 0.
    var deep: Double
    var left = 0.0
    /// Drawn all the way into the book.
    var isAway = false

    private(set) var points: [Point]
    private(set) var isLanded = true
    private var before: [Point]
    private var out: Double
    private var speed = 0.0
    private var time = 0.0
    private var leftOver = 0.0
    private var still = 0
    private var held: Point?

    init(x: Double, tip: Double, long: Double, deep: Double, isMarked: Bool) {
        (self.x, self.tip, self.long, self.deep, self.isMarked) = (x, tip, long, deep, isMarked)
        out = isMarked ? long : tip
        points = (0...Self.count).map { [x, (isMarked ? long : tip) - Double($0) * Self.length, 0] }
        before = points
        settle()
    }

    private var target: Double {
        let usual = isMarked ? long : tip
        return isAway ? -20 : usual + (deep - usual) * left
    }
    var isAsleep: Bool { still > 60 }
    var isHeld: Bool { held != nil }

    // MARK: What can happen to it

    /// The end follows the finger. Cloth doesn't stretch, so far away it only follows a little.
    mutating func hold(at x: Double, _ y: Double) {
        let across = x - self.x, distance = max(1, (across * across + y * y).squareRoot()), most = deep + 26
        let reach = distance <= most ? distance : most + 26 * (1 - exp(-(distance - most) / 60))
        held = [self.x + across / distance * reach, y / distance * reach, 0]
        wake()
    }

    mutating func letGo() {
        held = nil
        speed = max(0, speed)
        wake()
    }

    /// A little dip, which shows that it can be pulled.
    mutating func nudge() {
        speed = 330
        wake()
    }

    /// Air from a page being turned.
    mutating func breeze(_ strength: Double) {
        for j in points.indices where Double(j) * Self.length < out {
            before[j].x -= strength * (1 - Double(j) * Self.length / out) * Self.step
        }
        wake()
    }

    mutating func wake() { (still, isLanded) = (0, false) }

    /// Straight to where it ends up. All of it is moved along first, and no more is worked out once it hangs still, or each of the ribbon's small steps would cost far too much.
    mutating func settle() {
        let way = target - out
        for j in points.indices { points[j].y += way }
        before = points
        (out, speed, still) = (target, 0, 0)
        for _ in 0..<700 where !isAsleep { step() }
        (still, isLanded) = (61, true)
    }

    mutating func advance(_ seconds: Double) {
        leftOver += min(seconds, 1.0 / 30)
        while leftOver >= Self.step {
            step()
            leftOver -= Self.step
        }
    }

    // MARK: Physics

    private mutating func step() {
        let h = Self.step, n = Self.count, length = Self.length
        time += h
        feed(h)
        let out = out
        func isInside(_ j: Int) -> Bool { Double(j) * length >= out }

        var fastest = 0.0
        for j in 0...n {
            let now = points[j]
            if isInside(j) {
                before[j] = now
                points[j] = [x, out - Double(j) * length, 0]
                continue
            }
            var v = (now - before[j]) / h
            let pace = simd_length(v)
            fastest = max(fastest, pace)
            // Cloth slips through the air lengthwise, but is held back when it moves sideways.
            let way = points[max(0, j - 1)] - points[min(n, j + 1)], along = way / max(1e-6, simd_length(way))
            let forward = along * simd_dot(v, along)
            v = forward * exp(-1.2 * h) + (v - forward) * exp(-6.5 * h)
            // The faster it moves, the more it flutters.
            let gust = min(pace, 700) * 3.2 * h
            v.x += sin(time * 17 + Double(j) * 0.55) * gust * 0.55
            v.z += sin(time * 23 + Double(j) * 0.8 + 1) * gust
            v.y += 2200 * h
            before[j] = now
            points[j] = now + v * h
        }

        for _ in 0..<14 {
            if let held { points[0] = [held.x, held.y, points[0].z * 0.9] }
            // Stiffness, with the curl the cloth has by itself.
            for j in 1..<n where !isInside(j - 1) {
                let s = Double(j) * length, end = exp(-pow((s - 20) / 20, 2))
                let curl = Point(-0.42 * end + 0.1 * sin(s / 24), 0, 0.8 * sin(s / 10 + 0.6) + 0.35 * sin(s / 6.3))
                let pull = ((points[j - 1] + points[j + 1]) / 2 + curl - points[j]) * (0.06 + 0.16 * end)
                if !isInside(j) { points[j] += pull }
                if held == nil || j > 1 { points[j - 1] -= pull / 2 }
                if !isInside(j + 1) { points[j + 1] -= pull / 2 }
            }
            // It keeps its length.
            for j in stride(from: n - 1, through: 0, by: -1) where !isInside(j) {
                let lower = held != nil && j == 0 ? 0.0 : 1, upper = isInside(j + 1) ? 0.0 : 1
                guard lower + upper > 0 else { continue }
                let way = points[j] - points[j + 1], distance = max(1e-6, simd_length(way))
                let move = way * ((distance - length) / distance / (lower + upper))
                points[j] -= move * lower
                points[j + 1] += move * upper
            }
        }
        still = held == nil && out == target && speed == 0 && fastest < 2.5 ? still + 1 : 0
    }

    /// Lets ribbon out of the book, or takes it in.
    private mutating func feed(_ h: Double) {
        if let held {
            let wanted = max(target, simd_length(held - Point(x, 0, 0)) * 1.01)
            // Out at once, or the cloth would have to stretch; back in a little slower, so it hangs slack.
            let next = wanted > out ? wanted : out + (wanted - out) * 40 * h
            speed = min(1500, (next - out) / h)
            out = next
        } else if out < target {
            // It falls by its own weight, and gives a small jerk when there is no more of it.
            speed += 1900 * h
            out += speed * h
            if out >= target {
                out = target
                speed = speed > 40 ? -speed * 0.16 : 0
                isLanded = true
            }
        } else if out > target || speed != 0 {
            speed += ((target - out) * 170 - speed * 24) * h
            out += speed * h
            if abs(target - out) < 0.05, abs(speed) < 1 { (out, speed) = (target, 0) }
        }
    }

    // MARK: Shape

    /// Points three times as close as the ones above, on a smooth curve through them. The first is the end one pulls.
    var curve: [Point] {
        let last = min(Self.count - 1, Int((max(0, out) / Self.length).rounded(.up)) + 1)
        return (0..<last).flatMap { j -> [Point] in
            let a = points[max(0, j - 1)], b = points[j], c = points[j + 1], d = points[min(Self.count, j + 2)]
            return (0..<3).map { k in
                let t = Double(k) / 3
                let first = (c - a) * t, second = (2 * a - 5 * b + 4 * c - d) * (t * t), third = (3 * b - a - 3 * c + d) * (t * t * t)
                return (2 * b + first + second + third) * 0.5
            }
        }
    }
    static let spacing = length / 3
}

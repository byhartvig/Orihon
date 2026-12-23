import AVFoundation

/// Plays what a narrator has read into a book, one piece after the other. The sound lies in the book's own file.
final class Narrator: NSObject {
    /// A piece of one of the files with sound, in seconds. Without an end it is all of it.
    nonisolated struct Clip: Decodable, Equatable { var src: String; var begin: Double; var end: Double? }

    private let book: URL
    private var player: AVAudioPlayer?
    private var src: String?
    private var isOver = false

    init(book: URL) { self.book = book }

    /// Most pieces follow each other, and then the voice isn't touched.
    func play(_ clip: Clip, speed: Double) async throws {
        if src != clip.src {
            pause()
            let sound = try await ZipFile.entry(clip.src, of: book)
            try Task.checkCancellation()
            let new = try AVAudioPlayer(data: sound)
            new.enableRate = true
            new.delegate = self
            (player, src, isOver) = (new, clip.src, false)
        }
        guard let player else { return }
        if isOver || player.currentTime < clip.begin - 0.25 || isPast(clip) { player.currentTime = clip.begin }
        isOver = false
        player.rate = Float(speed)
        if !player.isPlaying, !player.play() { throw CocoaError(.fileReadCorruptFile) }
    }

    func pause() { player?.pause() }

    func isPast(_ clip: Clip) -> Bool {
        guard let player, src == clip.src else { return false }
        return isOver || clip.end.map { player.currentTime >= $0 } == true
    }
}

extension Narrator: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in if self.player.map(ObjectIdentifier.init) == id { isOver = true } }
    }
}

/// Takes one file out of a zip, which is what an epub is.
nonisolated enum ZipFile {
    @concurrent static func entry(_ name: String, of file: URL) async throws -> Data {
        let all = try Data(contentsOf: file, options: .mappedIfSafe), broken = CocoaError(.fileReadCorruptFile)
        func number(_ at: Int, _ bytes: Int) -> Int {
            guard at >= 0, at + bytes <= all.count else { return -1 }
            return (0..<bytes).reduce(0) { $0 | Int(all[at + $1]) << (8 * $1) }
        }
        // The list of what is in it lies at the end.
        guard let end = stride(from: all.count - 22, through: max(0, all.count - 65_557), by: -1).first(where: { number($0, 4) == 0x0605_4B50 }) else { throw broken }
        var at = number(end + 16, 4)
        while number(at, 4) == 0x0201_4B50 {
            let packed = number(at + 20, 4), length = number(at + 28, 2), start = number(at + 42, 4), next = at + 46 + length
            guard next <= all.count else { throw broken }
            if String(decoding: all[at + 46..<next], as: UTF8.self) == name {
                let from = start + 30 + number(start + 26, 2) + number(start + 28, 2)
                guard number(start, 4) == 0x0403_4B50, packed >= 0, from + packed <= all.count else { throw broken }
                let part = Data(all[from..<from + packed])
                return switch number(at + 10, 2) {
                case 0: part
                case 8: try (part as NSData).decompressed(using: .zlib) as Data
                default: throw broken
                }
            }
            at = next + number(at + 30, 2) + number(at + 32, 2)
        }
        throw CocoaError(.fileNoSuchFile)
    }
}

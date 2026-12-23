import AVFoundation

/// Turns the phone's sound on and off, one thing at a time and away from the screen's own work: it can take a while, and a page would stand still.
actor Sound {
    static let shared = Sound()

    private let voice = AVSpeechSynthesizer()
    private var paper: AVAudioPlayer?
    private var session: AVAudioSession { .sharedInstance() }

    /// For a book that is read aloud, also while the phone is locked.
    func readAloud() {
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
    }

    func goOn() { try? session.setActive(true) }

    /// Whatever played before may go on.
    func rest() { try? session.setActive(false, options: .notifyOthersOnDeactivation) }

    // MARK: While a book on paper is scanned

    /// It is heard also when the phone is silent, since one is looking at the book. Music only becomes lower.
    func guide() { try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers]) }

    func say(_ words: String) {
        voice.stopSpeaking(at: .immediate)
        let words = AVSpeechUtterance(string: words)
        words.voice = AVSpeechSynthesisVoice(language: "en-US")
        words.rate = 0.52
        voice.speak(words)
    }

    func hush() {
        voice.stopSpeaking(at: .immediate)
        rest()
        try? session.setCategory(.ambient)
    }

    // MARK: When the app opens

    /// Paper, very quietly. It obeys the phone's silent mode, and says nothing at all when something else is playing.
    func rustle() {
        guard !session.isOtherAudioPlaying, let file = Bundle.main.url(forResource: "paper", withExtension: "m4a") else { return }
        try? session.setCategory(.ambient)
        paper = try? AVAudioPlayer(contentsOf: file)
        paper?.volume = 0.4
        paper?.play()
    }
}

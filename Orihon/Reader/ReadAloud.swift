import AVFoundation
import MediaPlayer
import Observation
import SwiftUI

/// Reads a book aloud with the iPhone's own voices, one sentence at a time, or with the narrator's when there is sound in the book. The whole text is here from the start, so it goes on while
/// the phone is locked; the page can't follow then, and is told where it should be when the app is back.
@Observable
final class ReadAloud: NSObject {
    struct Sentence: Decodable { var text, lang, place: String; var fraction: Double; var isLast: Bool; var clip: Narrator.Clip? }
    struct Spot: Equatable { var section: Int; var index: Int }
    enum Ending: Hashable, CaseIterable { case never, chapter, quarter, half, hour }

    /// There is one voice, however many windows there are.
    private static weak var speaking: ReadAloud?

    private(set) var isOn = false
    private(set) var isPlaying = false
    var ending = Ending.never { didSet { if ending != oldValue { setEnd() } } }
    var speed: Double { didSet { UserDefaults.standard.set(speed, forKey: "speed"); again() } }
    private(set) var voice: AVSpeechSynthesisVoice?
    private(set) var voices: [AVSpeechSynthesisVoice] = []
    static let speeds = [0.75, 1, 1.25, 1.5, 1.75, 2]

    /// Each sentence as it begins, and nil when the reading is over.
    @ObservationIgnored var onSentence: ((Spot, Sentence)?) -> Void = { _ in }

    private struct Line { let spot: Spot; let sentence: Sentence }
    @ObservationIgnored private var lines: [Line] = []
    /// The sentence that is spoken, and the last one the voice has been given.
    @ObservationIgnored private var now = 0
    @ObservationIgnored private var given = -1
    @ObservationIgnored private var isWhole = false
    /// The phone's sound is on.
    @ObservationIgnored private var isHeard = false
    @ObservationIgnored private var said: [ObjectIdentifier: Int] = [:]
    @ObservationIgnored private var end: Date?
    @ObservationIgnored private var lastSection: Int?
    @ObservationIgnored private lazy var synthesizer = makeSynthesizer()
    @ObservationIgnored private var watching: [any NSObjectProtocol] = []
    @ObservationIgnored private var narrator: Narrator?
    @ObservationIgnored private var narrating: Task<Void, Never>?
    /// The narrator has come to the end of what is here so far.
    @ObservationIgnored private var isWaiting = false

    override init() {
        let kept = UserDefaults.standard.double(forKey: "speed")
        speed = kept > 0 ? kept : 1
    }

    private func makeSynthesizer() -> AVSpeechSynthesizer {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        return synthesizer
    }

    // MARK: From the reader

    /// The sentences follow, chapter by chapter, with `add`.
    func start(title: String, author: String, cover: UIImage?, file: URL) {
        Self.speaking?.stop()
        Self.speaking = self
        stop()
        isOn = true
        isPlaying = true
        (lines, now, given, isWhole, said) = ([], 0, -1, false, [:])
        (isHeard, isWaiting, narrator) = (false, false, Narrator(book: file))
        Task {
            await Sound.shared.readAloud()
            isHeard = true
            give()
        }
        watch()
        var info: [String: Any] = [MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: author, MPNowPlayingInfoPropertyPlaybackRate: 1.0]
        if let cover { info[MPMediaItemPropertyArtwork] = Self.artwork(cover) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        listen()
    }

    /// No sentences means that this was all of the book.
    func add(_ sentences: [Sentence], of section: Int, from first: Int) {
        guard isOn else { return }
        if sentences.isEmpty { isWhole = true }
        for (index, sentence) in sentences.enumerated().dropFirst(first) { lines.append(Line(spot: Spot(section: section, index: index), sentence: sentence)) }
        if lines.isEmpty { if isWhole { stop() } } else { give() }
    }

    func toggle() { if isPlaying { pause() } else { play() } }

    /// Waits for the phone's sound.
    @ObservationIgnored private var resuming: Task<Void, Never>?

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        resuming?.cancel()
        if isNarrated {
            stopNarrating()
        } else {
            synthesizer.pauseSpeaking(at: .word)
        }
        tellSystem()
    }

    func play() {
        guard isOn, !isPlaying else { return }
        isPlaying = true
        tellSystem()
        resuming = Task {
            await Sound.shared.goOn()
            if !Task.isCancelled, isPlaying, isNarrated || !synthesizer.continueSpeaking() { again() }
        }
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        isPlaying = false
        said = [:]
        if isNarrated {
            stopNarrating()
        } else {
            synthesizer.stopSpeaking(at: .immediate)
        }
        narrator = nil
        for watcher in watching { NotificationCenter.default.removeObserver(watcher) }
        watching = []
        let commands = MPRemoteCommandCenter.shared()
        for command in [commands.playCommand, commands.pauseCommand, commands.togglePlayPauseCommand, commands.nextTrackCommand, commands.previousTrackCommand] { command.removeTarget(nil) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        Task { await Sound.shared.rest() }
        ending = .never
        onSentence(nil)
    }

    func move(_ steps: Int) {
        let to = min(max(0, now + steps), lines.count - 1)
        guard isOn, to != now, lines.indices.contains(to) else { return }
        now = to
        again()
    }

    func choose(_ voice: AVSpeechSynthesisVoice) {
        self.voice = voice
        UserDefaults.standard.set(voice.identifier, forKey: Self.key(voice.language))
        again()
    }

    // MARK: The voice

    /// Begins the sentence over again, as when the voice is another.
    private func again() {
        guard isOn, !lines.isEmpty else { return }
        if isNarrated {
            isWaiting = false
            return isPlaying ? narrate() : tell(now)
        }
        said = [:]
        synthesizer.stopSpeaking(at: .immediate)
        given = now - 1
        if isPlaying { give() } else { tell(now) }
    }

    /// One sentence is always waiting, so there is no pause between them.
    private func give() {
        guard isPlaying, isHeard else { return }
        if isNarrated {
            if isWaiting, lines.indices.contains(now + 1) {
                (now, isWaiting) = (now + 1, false)
                narrate()
            } else if narrating == nil, !isWaiting { narrate() }
            return
        }
        while given < now + 1, lines.indices.contains(given + 1) {
            let line = lines[given + 1]
            if let lastSection, line.spot.section != lastSection { return }
            given += 1
            let utterance = AVSpeechUtterance(string: line.sentence.text)
            findVoice(line.sentence.lang)
            utterance.voice = voice
            // Apple's scale isn't a number of times: 0.5 is normal and 0.6 about half as fast again.
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate + Float(speed < 1 ? (speed - 1) * 0.28 : (speed - 1) * 0.16)
            // A paragraph is followed by a breath.
            utterance.postUtteranceDelay = line.sentence.isLast ? 0.35 : 0
            said[ObjectIdentifier(utterance)] = given
            recent = recent.suffix(8) + [utterance]
            synthesizer.speak(utterance)
        }
    }
    /// A sentence given to the voice is known by its address, which must not be used again at once.
    @ObservationIgnored private var recent: [AVSpeechUtterance] = []

    private func began(_ id: ObjectIdentifier) {
        guard isOn, let index = said[id] else { return }
        now = index
        tell(index)
    }

    private func ended(_ id: ObjectIdentifier) {
        guard isOn, let index = said.removeValue(forKey: id) else { return }
        now = max(now, index)
        if let end, end <= .now { return stop() }
        if index == given, !lines.indices.contains(given + 1) || lastSection.map({ lines[given + 1].spot.section != $0 }) == true {
            // The rest of the book may still be on its way.
            if isWhole || lastSection != nil { stop() }
            return
        }
        give()
    }

    private func tell(_ index: Int) { onSentence((lines[index].spot, lines[index].sentence)) }

    private static func key(_ language: String) -> String { "voice-\(language.prefix(2).lowercased())" }

    /// The best one on the phone for the language, or the one the reader chose for it. Voices made for fun aren't for books.
    private func findVoice(_ language: String) {
        let wanted = (language.isEmpty ? Locale.app.identifier : language).lowercased(), short = wanted.prefix(2)
        guard voice?.language.lowercased().hasPrefix(short) != true else { return }
        voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.lowercased().hasPrefix(short) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
        let kept = UserDefaults.standard.string(forKey: Self.key(wanted))
        let best = voices.first?.quality
        voice = voices.first { $0.identifier == kept } ?? voices.first { $0.quality == best && $0.language.lowercased() == wanted }
            ?? AVSpeechSynthesisVoice(language: wanted) ?? voices.first
    }

    // MARK: The narrator

    private var isNarrated: Bool { lines.first?.sentence.clip != nil }

    private func stopNarrating() {
        narrating?.cancel()
        narrating = nil
        narrator?.pause()
    }

    /// From where the voice is in this sentence, or from its beginning.
    private func narrate() {
        guard let narrator, let clip = lines[now].sentence.clip else { return }
        tell(now)
        narrating?.cancel()
        narrating = Task {
            do { try await narrator.play(clip, speed: speed) } catch {
                if !Task.isCancelled { stop() }
                return
            }
            while !Task.isCancelled, !narrator.isPast(clip) { try? await Task.sleep(for: .milliseconds(40)) }
            if !Task.isCancelled { narrated() }
        }
    }

    private func narrated() {
        if let end, end <= .now { return stop() }
        var next = now + 1
        // A phone that was busy may have let more than one go by.
        while lines.indices.contains(next + 1), let clip = lines[next].sentence.clip, let said = lines[now].sentence.clip, clip.src == said.src, clip.end != nil, clip.begin >= (said.end ?? .infinity) - 0.01, narrator?.isPast(clip) == true, lines[next + 1].sentence.clip?.src == clip.src { next += 1 }
        let isHere = lines.indices.contains(next)
        if let lastSection, !isHere || lines[next].spot.section != lastSection { return stop() }
        guard isHere else {
            if isWhole { return stop() }
            // The rest of the book is still on its way.
            stopNarrating()
            isWaiting = true
            return
        }
        now = next
        narrate()
    }

    // MARK: When to stop

    private func setEnd() {
        let minutes: Double? = switch ending { case .quarter: 15; case .half: 30; case .hour: 60; case .never, .chapter: nil }
        end = minutes.map { .now + $0 * 60 }
        lastSection = ending == .chapter && lines.indices.contains(now) ? lines[now].spot.section : nil
        if isOn, isPlaying { give() }
    }

    // MARK: The rest of the phone

    /// What was paused by the reader stays so after a call.
    @ObservationIgnored private var wasPlaying = false

    private func watch() {
        let center = NotificationCenter.default
        watching = [
            // A call, or another app that speaks.
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { @Sendable [weak self] note in
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                let goesOn = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } == true
                Task { @MainActor in
                    guard let self else { return }
                    if type == .began {
                        self.wasPlaying = self.isPlaying
                        self.pause()
                    } else if goesOn, self.wasPlaying { self.play() }
                }
            },
            // The headphones were taken out.
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { @Sendable [weak self] note in
                let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
                Task { @MainActor in if reason == .oldDeviceUnavailable { self?.pause() } }
            },
        ]
    }

    /// The buttons on the Lock Screen, in the Control Center and on headphones.
    private func listen() {
        let commands = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ act: @escaping @MainActor @Sendable (ReadAloud) -> Void) {
            command.isEnabled = true
            command.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in if let self { act(self) } }
                return .success
            }
        }
        on(commands.playCommand) { $0.play() }
        on(commands.pauseCommand) { $0.pause() }
        on(commands.togglePlayPauseCommand) { $0.toggle() }
        on(commands.nextTrackCommand) { $0.move(1) }
        on(commands.previousTrackCommand) { $0.move(-1) }
    }

    private func tellSystem() { MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0 }

    /// The system asks for the picture on a thread of its own.
    private nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork { MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image } }
}

extension ReadAloud: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in began(id) }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in ended(id) }
    }
}

/// The button that reads aloud. While it does, it is a menu with all there is to choose.
struct ListenButton: View {
    let aloud: ReadAloud
    let start: () -> Void

    var body: some View {
        if aloud.isOn {
            Menu("Reading aloud", systemImage: aloud.isPlaying ? "pause.fill" : "play.fill") {
                Button(aloud.isPlaying ? "Pause" : "Play", systemImage: aloud.isPlaying ? "pause" : "play") { aloud.toggle() }
                Picker("Speed", systemImage: "gauge.with.needle", selection: Binding { aloud.speed } set: { aloud.speed = $0 }) {
                    ForEach(ReadAloud.speeds, id: \.self) { Text(verbatim: "\($0.formatted(.number.locale(.app)))×").tag($0) }
                }
                .pickerStyle(.menu)
                if aloud.voices.count > 1, let voice = aloud.voice {
                    Picker("Voice", systemImage: "person.wave.2", selection: Binding { voice.identifier } set: { id in if let voice = aloud.voices.first(where: { $0.identifier == id }) { aloud.choose(voice) } }) {
                        ForEach(aloud.voices, id: \.identifier) { Text(verbatim: "\($0.name), \(Locale.app.localizedString(forRegionCode: String($0.language.suffix(2))) ?? $0.language)").tag($0.identifier) }
                    }
                    .pickerStyle(.menu)
                }
                Picker("Stop after", systemImage: "moon.zzz", selection: Binding { aloud.ending } set: { aloud.ending = $0 }) {
                    Text("Never").tag(ReadAloud.Ending.never)
                    Text("The chapter").tag(ReadAloud.Ending.chapter)
                    Text("15 minutes").tag(ReadAloud.Ending.quarter)
                    Text("30 minutes").tag(ReadAloud.Ending.half)
                    Text("An hour").tag(ReadAloud.Ending.hour)
                }
                .pickerStyle(.menu)
                Button("Stop", systemImage: "stop") { aloud.stop() }
            }
        } else {
            Button("Read aloud", systemImage: "headphones", action: start)
        }
    }
}

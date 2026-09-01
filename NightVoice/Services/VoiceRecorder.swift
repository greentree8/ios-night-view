import AVFoundation
import Combine

final class VoiceRecorder: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let silenceTimeout: TimeInterval = 120

    @Published var isMonitoring = false
    @Published var isRecording = false
    @Published var recordingDuration: TimeInterval = 0
    @Published private(set) var silenceTimeRemaining = VoiceRecorder.silenceTimeout
    @Published var status = "Ready"
    @Published var recordings: [Recording] = []
    @Published var playingURL: URL?
    @Published var sensitivity: Double = 0.7

    private let audioEngine = AVAudioEngine()
    private var recordingFile: AVAudioFile?
    private var lastActivity = Date()
    private var durationTimer: Timer?
    private var silenceTimeoutTimer: Timer?
    private var audioPlayer: AVAudioPlayer?
    private var currentMonitoringSessionID: Int?

    private enum StorageKey {
        static let nextMonitoringSessionID = "nextMonitoringSessionID"
    }

    /// A higher sensitivity uses a lower decibel threshold, so quieter sounds can start recording.
    private var activityThreshold: Float {
        Float(-10 - (sensitivity * 50))
    }

    func startMonitoring() {
        Task {
            let permission = await AVAudioApplication.requestRecordPermission()
            guard permission else {
                await MainActor.run { self.status = "Microphone permission denied" }
                return
            }
            await MainActor.run {
                self.startNewMonitoringSession()
                self.setupAudio()
            }
        }
    }

    func stopMonitoring() {
        if isRecording { stopRecording() }
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        recordingFile = nil
        durationTimer?.invalidate()
        durationTimer = nil
        silenceTimeoutTimer?.invalidate()
        silenceTimeoutTimer = nil
        isMonitoring = false
        isRecording = false
        recordingDuration = 0
        silenceTimeRemaining = Self.silenceTimeout
        currentMonitoringSessionID = nil
        status = "Ready"
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Starts a recording immediately while monitoring is already active.
    func startRecordingManually() {
        guard isMonitoring, !isRecording else { return }
        beginRecording()
    }

    /// Stops the current recording but keeps microphone monitoring active.
    func stopRecordingAndResumeMonitoring() {
        guard isMonitoring, isRecording else { return }
        stopRecording()
    }

    func loadRecordings() {
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.creationDateKey],
                options: [.skipsHiddenFiles]
            )
            recordings = files
                .filter { $0.pathExtension.lowercased() == "m4a" }
                .map(Recording.init(url:))
                .sorted { $0.date > $1.date }
        } catch {
            print("Could not load recordings:", error)
        }
    }

    func deleteRecordings(at offsets: IndexSet) {
        for index in offsets {
            try? FileManager.default.removeItem(at: recordings[index].url)
        }
        loadRecordings()
    }

    func togglePlayback(_ recording: Recording) {
        if playingURL == recording.url {
            audioPlayer?.stop()
            audioPlayer = nil
            playingURL = nil
            return
        }

        audioPlayer?.stop()
        audioPlayer = nil
        playingURL = nil

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)

            let player = try AVAudioPlayer(contentsOf: recording.url)
            player.delegate = self
            player.prepareToPlay()
            audioPlayer = player
            playingURL = recording.url

            guard player.play() else {
                print("AVAudioPlayer could not start")
                audioPlayer = nil
                playingURL = nil
                return
            }
            try? session.overrideOutputAudioPort(.speaker)
        } catch {
            print("Playback error:", error)
            audioPlayer = nil
            playingURL = nil
        }
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.audioPlayer = nil
            self.playingURL = nil
        }
    }

    @MainActor
    private func setupAudio() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.defaultToSpeaker, .allowBluetoothHFP]
            )
            try session.setActive(true)

            let input = audioEngine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else {
                status = "Microphone unavailable"
                return
            }

            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                guard let self else { return }
                let level = self.calculateLevel(buffer)
                if self.isRecording {
                    do {
                        try self.recordingFile?.write(from: buffer)
                    } catch {
                        print("Audio write error:", error)
                    }
                }
                DispatchQueue.main.async { self.processLevel(level) }
            }

            audioEngine.prepare()
            try audioEngine.start()
            isMonitoring = true
            status = "Listening..."
        } catch {
            status = "Audio error: \(error.localizedDescription)"
            print("Audio setup error:", error)
        }
    }

    private func calculateLevel(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else {
            return -160
        }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for index in 0..<count {
            let sample = channel[index]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(count))
        return rms > 0 ? 20 * log10(rms) : -160
    }

    private func processLevel(_ level: Float) {
        guard isMonitoring else { return }
        let now = Date()
        if level > activityThreshold {
            lastActivity = now
            silenceTimeRemaining = Self.silenceTimeout
            if !isRecording { beginRecording() }
        }
    }

    private func beginRecording() {
        guard !isRecording else { return }
        guard let sessionID = currentMonitoringSessionID else { return }

        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = directory.appendingPathComponent("\(sessionID)-\(timestamp()).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        do {
            recordingFile = try AVAudioFile(forWriting: url, settings: settings)
            lastActivity = Date()
            isRecording = true
            recordingDuration = 0
            silenceTimeRemaining = Self.silenceTimeout
            status = "Recording..."
            durationTimer?.invalidate()
            durationTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.recordingDuration += 1
            }
            startSilenceTimeoutTimer()
            print("Recording started:", url.path)
        } catch {
            status = "Recording failed: \(error.localizedDescription)"
            print("Recording creation error:", error)
        }
    }

    private func stopRecording() {
        guard isRecording else { return }
        let finishedURL = recordingFile?.url
        recordingFile = nil
        durationTimer?.invalidate()
        durationTimer = nil
        silenceTimeoutTimer?.invalidate()
        silenceTimeoutTimer = nil
        isRecording = false
        recordingDuration = 0
        silenceTimeRemaining = Self.silenceTimeout
        if let finishedURL { print("Recording finished:", finishedURL.path) }
        status = "Listening..."
        loadRecordings()
    }

    private func startSilenceTimeoutTimer() {
        silenceTimeoutTimer?.invalidate()
        silenceTimeoutTimer = Timer.scheduledTimer(
            withTimeInterval: 0.25,
            repeats: true
        ) { [weak self] _ in
            self?.updateSilenceTimeout()
        }
    }

    private func updateSilenceTimeout() {
        guard isRecording else { return }

        let elapsedSilence = Date().timeIntervalSince(lastActivity)
        let remaining = max(0, Self.silenceTimeout - elapsedSilence)

        silenceTimeRemaining = remaining

        if remaining == 0 {
            stopRecording()
        }
    }

    private func startNewMonitoringSession() {
        let nextID = UserDefaults.standard.object(
            forKey: StorageKey.nextMonitoringSessionID
        ) as? Int ?? 300

        currentMonitoringSessionID = nextID

        UserDefaults.standard.set(
            nextID + 1,
            forKey: StorageKey.nextMonitoringSessionID
        )
    }

    private func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        return formatter.string(from: Date())
    }
}

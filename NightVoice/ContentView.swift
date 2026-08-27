import SwiftUI
import AVFoundation
import Combine

struct ContentView: View {
    @StateObject private var recorder = VoiceRecorder()

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {

                Image(systemName:
                    recorder.isRecording
                    ? "record.circle.fill"
                    : recorder.isMonitoring
                    ? "waveform.circle.fill"
                    : "waveform.circle"
                )
                .font(.system(size: 75))
                .foregroundStyle(
                    recorder.isRecording
                    ? .red
                    : recorder.isMonitoring
                    ? .orange
                    : .gray
                )

                Text(recorder.status)
                    .font(.title2)

                if recorder.isRecording {
                    Text(formatTime(recorder.recordingDuration))
                        .font(.system(size: 36, weight: .medium))
                        .monospacedDigit()
                }

                Button {
                    if recorder.isMonitoring {
                        recorder.stopMonitoring()
                    } else {
                        recorder.startMonitoring()
                    }
                } label: {
                    Text(
                        recorder.isMonitoring
                        ? "Stop Monitoring"
                        : "Start Monitoring"
                    )
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                }
                .buttonStyle(.borderedProminent)

                Divider()

                HStack {
                    Text("Recordings")
                        .font(.title3.bold())

                    Spacer()

                    Text("\(recorder.recordings.count)")
                        .foregroundStyle(.secondary)
                }

                if recorder.recordings.isEmpty {
                    ContentUnavailableView(
                        "No Recordings",
                        systemImage: "waveform",
                        description: Text(
                            "Detected recordings will appear here."
                        )
                    )
                } else {
                    List {
                        ForEach(recorder.recordings) { recording in
                            RecordingRow(
                                recording: recording,
                                recorder: recorder
                            )
                        }
                        .onDelete { indexSet in
                            recorder.deleteRecordings(at: indexSet)
                        }
                    }
                    .listStyle(.plain)
                }

                Spacer()
            }
            .padding()
            .navigationTitle("Night Voice")
            .onAppear {
                recorder.loadRecordings()
            }
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(
            format: "%02d:%02d",
            total / 60,
            total % 60
        )
    }
}


// MARK: - Recording Row

struct RecordingRow: View {

    let recording: Recording
    @ObservedObject var recorder: VoiceRecorder

    var body: some View {

        HStack {

            Button {
                recorder.togglePlayback(recording)
            } label: {
                Image(
                    systemName:
                        recorder.playingURL == recording.url
                        ? "stop.circle.fill"
                        : "play.circle.fill"
                )
                .font(.system(size: 32))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {

                Text(recording.name)
                    .font(.headline)

                Text(
                    recording.date.formatted(
                        date: .abbreviated,
                        time: .shortened
                    )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Text(formatDuration(recording.duration))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func formatDuration(
        _ seconds: TimeInterval
    ) -> String {

        let total = Int(seconds)

        return String(
            format: "%02d:%02d",
            total / 60,
            total % 60
        )
    }
}


// MARK: - Recording Model

struct Recording: Identifiable {

    let id = UUID()
    let url: URL

    var name: String {
        url.deletingPathExtension().lastPathComponent
    }

    var date: Date {
        (try? url.resourceValues(
            forKeys: [.creationDateKey]
        ).creationDate) ?? Date()
    }

    var duration: TimeInterval {

        let asset =
            AVURLAsset(url: url)

        return CMTimeGetSeconds(
            asset.duration
        )
    }
}


// MARK: - Voice Recorder

final class VoiceRecorder: NSObject, ObservableObject, AVAudioPlayerDelegate  {

    @Published var isMonitoring = false
    @Published var isRecording = false
    @Published var recordingDuration: TimeInterval = 0
    @Published var status = "Ready"
    @Published var recordings: [Recording] = []
    @Published var playingURL: URL?

    private let audioEngine = AVAudioEngine()

    private var recordingFile: AVAudioFile?

    private var lastActivity = Date()

    private var durationTimer: Timer?

    private var audioPlayer: AVAudioPlayer?


    // MARK: Settings

    // Lower = more sensitive.
    // We'll make this adjustable later.
    private let activityThreshold: Float = -35


    // MARK: Start Monitoring

    func startMonitoring() {

        Task {

            let permission =
                await AVAudioApplication
                    .requestRecordPermission()

            guard permission else {

                await MainActor.run {
                    self.status =
                        "Microphone permission denied"
                }

                return
            }

            await MainActor.run {
                self.setupAudio()
            }
        }
    }


    // MARK: Setup Audio

    @MainActor
    private func setupAudio() {

        let session =
            AVAudioSession.sharedInstance()

        do {

            try session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [
                    .defaultToSpeaker,
                    .allowBluetoothHFP
                ]
            )

            try session.setActive(true)

            let input =
                audioEngine.inputNode

            let format =
                input.outputFormat(forBus: 0)

            guard format.sampleRate > 0 else {

                status =
                    "Microphone unavailable"

                return
            }

            input.removeTap(onBus: 0)

            input.installTap(
                onBus: 0,
                bufferSize: 1024,
                format: format
            ) { [weak self] buffer, _ in

                guard let self else {
                    return
                }

                // Calculate sound level.
                let level =
                    self.calculateLevel(buffer)

                // Write audio if currently recording.
                if self.isRecording {

                    do {
                        try self.recordingFile?
                            .write(from: buffer)
                    } catch {
                        print(
                            "Audio write error:",
                            error
                        )
                    }
                }

                DispatchQueue.main.async {
                    self.processLevel(level)
                }
            }

            audioEngine.prepare()

            try audioEngine.start()

            isMonitoring = true
            status = "Listening..."

        } catch {

            status =
                "Audio error: \(error.localizedDescription)"

            print(
                "Audio setup error:",
                error
            )
        }
    }


    // MARK: Audio Level

    private func calculateLevel(
        _ buffer: AVAudioPCMBuffer
    ) -> Float {

        guard
            let channel =
                buffer.floatChannelData?[0],
            buffer.frameLength > 0
        else {
            return -160
        }

        let count =
            Int(buffer.frameLength)

        var sum: Float = 0

        for i in 0..<count {

            let sample =
                channel[i]

            sum += sample * sample
        }

        let rms =
            sqrt(
                sum / Float(count)
            )

        guard rms > 0 else {
            return -160
        }

        return 20 * log10(rms)
    }


    // MARK: Detection

    private func processLevel(
        _ level: Float
    ) {

        guard isMonitoring else {
            return
        }

        let now = Date()

        if level > activityThreshold {

            lastActivity = now

            if !isRecording {
                beginRecording()
            }

        } else if isRecording {

            let silence =
                now.timeIntervalSince(
                    lastActivity
                )

            if silence >= 120 {
                stopRecording()
            }
        }
    }


    // MARK: Begin Recording

    private func beginRecording() {

        guard !isRecording else {
            return
        }

        let directory =
            FileManager.default.urls(
                for: .documentDirectory,
                in: .userDomainMask
            )[0]

        let filename =
            "Recording-\(timestamp()).m4a"

        let url =
            directory.appendingPathComponent(
                filename
            )

        let settings: [String: Any] = [

            AVFormatIDKey:
                Int(kAudioFormatMPEG4AAC),

            AVSampleRateKey:
                44_100,

            AVNumberOfChannelsKey:
                1,

            AVEncoderAudioQualityKey:
                AVAudioQuality.high.rawValue
        ]

        do {

            recordingFile =
                try AVAudioFile(
                    forWriting: url,
                    settings: settings
                )

            lastActivity = Date()

            isRecording = true

            recordingDuration = 0

            status = "Recording..."

            durationTimer?.invalidate()

            durationTimer =
                Timer.scheduledTimer(
                    withTimeInterval: 1,
                    repeats: true
                ) { [weak self] _ in

                    guard let self else {
                        return
                    }

                    self.recordingDuration += 1
                }

            print(
                "Recording started:",
                url.path
            )

        } catch {

            status =
                "Recording failed: \(error.localizedDescription)"

            print(
                "Recording creation error:",
                error
            )
        }
    }


    // MARK: Stop Recording

    private func stopRecording() {

        guard isRecording else {
            return
        }

        let finishedURL =
            recordingFile?.url

        // Closing the AVAudioFile finalizes it.
        recordingFile = nil

        durationTimer?.invalidate()
        durationTimer = nil

        isRecording = false
        recordingDuration = 0

        if let url = finishedURL {

            print(
                "Recording finished:",
                url.path
            )
        }

        status = "Listening..."

        loadRecordings()
    }


    // MARK: Stop Monitoring

    func stopMonitoring() {

        if isRecording {
            stopRecording()
        }

        audioEngine.stop()

        audioEngine.inputNode.removeTap(
            onBus: 0
        )

        recordingFile = nil

        durationTimer?.invalidate()
        durationTimer = nil

        isMonitoring = false
        isRecording = false

        recordingDuration = 0

        status = "Ready"

        try? AVAudioSession.sharedInstance()
            .setActive(
                false,
                options:
                    .notifyOthersOnDeactivation
            )
    }


    // MARK: Load Recordings

    func loadRecordings() {

        let directory =
            FileManager.default.urls(
                for: .documentDirectory,
                in: .userDomainMask
            )[0]

        do {

            let files =
                try FileManager.default
                    .contentsOfDirectory(
                        at: directory,
                        includingPropertiesForKeys:
                            [.creationDateKey],
                        options:
                            [.skipsHiddenFiles]
                    )

            recordings =
                files
                .filter {
                    $0.pathExtension.lowercased()
                        == "m4a"
                }
                .map {
                    Recording(url: $0)
                }
                .sorted {
                    $0.date > $1.date
                }

        } catch {

            print(
                "Could not load recordings:",
                error
            )
        }
    }


    // MARK: Delete

    func deleteRecordings(
        at offsets: IndexSet
    ) {

        for index in offsets {

            let recording =
                recordings[index]

            try? FileManager.default
                .removeItem(
                    at: recording.url
                )
        }

        loadRecordings()
    }


    // MARK: Playback

    func togglePlayback(
        _ recording: Recording
    ) {

        // Stop currently playing recording.
        if playingURL == recording.url {

            audioPlayer?.stop()
            audioPlayer = nil
            playingURL = nil

            return
        }

        // Stop anything else playing.
        audioPlayer?.stop()
        audioPlayer = nil
        playingURL = nil

        do {

            let session = AVAudioSession.sharedInstance()

            // Configure the session specifically for playback.
            try session.setCategory(
                .playback,
                mode: .default,
                options: []
            )

            try session.setActive(true)

            let player =
                try AVAudioPlayer(
                    contentsOf: recording.url
                )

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

            // Force the built-in speaker.
            try? session.overrideOutputAudioPort(.speaker)

        } catch {

            print(
                "Playback error:",
                error
            )

            audioPlayer = nil
            playingURL = nil
        }
    }

    // MARK: - Playback Finished
    func audioPlayerDidFinishPlaying(
        _ player: AVAudioPlayer,
        successfully flag: Bool
    ) {

        DispatchQueue.main.async {

            self.audioPlayer = nil
            self.playingURL = nil
        }
    }
    
    // MARK: Timestamp
    private func timestamp() -> String {

        let formatter =
            DateFormatter()

        formatter.dateFormat =
            "yyyy-MM-dd-HH-mm-ss"

        return formatter.string(
            from: Date()
        )
    }
}

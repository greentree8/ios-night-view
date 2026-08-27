import SwiftUI
import AVFoundation
import Combine

struct ContentView: View {
    @StateObject private var recorder = VoiceRecorder()

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {

                Image(systemName: recorder.isRecording
                      ? "record.circle.fill"
                      : recorder.isMonitoring
                      ? "waveform.circle.fill"
                      : "waveform.circle")
                    .font(.system(size: 85))
                    .foregroundStyle(
                        recorder.isRecording
                        ? .red
                        : recorder.isMonitoring
                        ? .orange
                        : .gray
                    )

                Text(recorder.status)
                    .font(.title2)
                    .multilineTextAlignment(.center)

                if recorder.isRecording {
                    Text(formatTime(recorder.recordingDuration))
                        .font(.system(size: 38, weight: .medium))
                        .monospacedDigit()
                }

                Button {
                    if recorder.isMonitoring {
                        recorder.stopMonitoring()
                    } else {
                        recorder.startMonitoring()
                    }
                } label: {
                    Text(recorder.isMonitoring
                         ? "Stop Monitoring"
                         : "Start Monitoring")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding()
                }
                .buttonStyle(.borderedProminent)

                Text("Silence timeout: 2 minutes")
                    .foregroundStyle(.secondary)

                Spacer()
            }
            .padding()
            .navigationTitle("Night Voice")
        }
    }

    private func formatTime(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let minutes = total / 60
        let seconds = total % 60

        return String(format: "%02d:%02d", minutes, seconds)
    }
}


final class VoiceRecorder: NSObject, ObservableObject {

    @Published var isMonitoring = false
    @Published var isRecording = false
    @Published var recordingDuration: TimeInterval = 0
    @Published var status = "Ready"

    private let audioEngine = AVAudioEngine()

    private var recordingFile: AVAudioFile?

    private var lastActivity = Date()

    private var durationTimer: Timer?

    // Lower number = more sensitive.
    // We'll make this configurable later.
    private let activityThreshold: Float = -35.0


    // MARK: - Start

    func startMonitoring() {

        Task {
            let permissionGranted =
                await AVAudioApplication.requestRecordPermission()

            guard permissionGranted else {

                await MainActor.run {
                    self.status = "Microphone permission denied"
                }

                return
            }

            await MainActor.run {
                self.setupAndStartAudio()
            }
        }
    }


    // MARK: - Audio Setup

    @MainActor
    private func setupAndStartAudio() {

        let session = AVAudioSession.sharedInstance()

        do {

            try session.setCategory(
                .record,
                mode: .measurement,
                options: [.allowBluetoothHFP]
            )

            try session.setActive(true)

            let input = audioEngine.inputNode

            let format = input.outputFormat(forBus: 0)

            guard format.sampleRate > 0 else {
                status = "Microphone is unavailable"
                return
            }

            input.removeTap(onBus: 0)

            input.installTap(
                onBus: 0,
                bufferSize: 1024,
                format: format
            ) { [weak self] buffer, _ in

                guard let self else { return }

                let level = self.calculateLevel(buffer)

                if self.isRecording {
                    do {
                        try self.recordingFile?.write(from: buffer)
                    } catch {
                        print("WRITE ERROR:", error)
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

            status = "Audio error: \(error.localizedDescription)"

            print("AUDIO ERROR:", error)
        }
    }


    // MARK: - Calculate Audio Level

    private func calculateLevel(
        _ buffer: AVAudioPCMBuffer
    ) -> Float {

        guard
            let channelData = buffer.floatChannelData?[0],
            buffer.frameLength > 0
        else {
            return -160
        }

        let frameCount = Int(buffer.frameLength)

        var sum: Float = 0

        for index in 0..<frameCount {

            let sample = channelData[index]

            sum += sample * sample
        }

        let rms =
            sqrt(sum / Float(frameCount))

        guard rms > 0 else {
            return -160
        }

        return 20 * log10(rms)
    }


    // MARK: - Activity Detection

    private func processLevel(_ level: Float) {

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
                now.timeIntervalSince(lastActivity)

            if silence >= 120 {

                stopRecording()
            }
        }
    }


    // MARK: - Begin Recording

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
            "Recording-\(timestamp()).caf"

        let url =
            directory.appendingPathComponent(filename)

        let format =
            audioEngine.inputNode.outputFormat(forBus: 0)

        do {

            recordingFile =
                try AVAudioFile(
                    forWriting: url,
                    settings: format.settings
                )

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

                    DispatchQueue.main.async {
                        self.recordingDuration += 1
                    }
                }

        } catch {

            status =
                "Could not create recording: \(error.localizedDescription)"

            print("FILE ERROR:", error)
        }
    }


    // MARK: - Stop Recording

    private func stopRecording() {

        guard isRecording else {
            return
        }

        recordingFile = nil

        durationTimer?.invalidate()
        durationTimer = nil

        isRecording = false

        recordingDuration = 0

        status = "Listening..."
    }


    // MARK: - Stop Everything

    func stopMonitoring() {

        durationTimer?.invalidate()
        durationTimer = nil

        audioEngine.stop()

        audioEngine.inputNode.removeTap(onBus: 0)

        recordingFile = nil

        isMonitoring = false

        isRecording = false

        recordingDuration = 0

        status = "Ready"

        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
    }


    // MARK: - Timestamp

    private func timestamp() -> String {

        let formatter = DateFormatter()

        formatter.dateFormat =
            "yyyy-MM-dd-HH-mm-ss"

        return formatter.string(from: Date())
    }
}

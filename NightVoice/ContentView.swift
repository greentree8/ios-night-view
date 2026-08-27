//
//  ContentView.swift
//  NightVoice
//
//  Created by Dav Go on 8/27/26.
//
import SwiftUI
import AVFoundation
import Combine

struct ContentView: View {
    @StateObject private var recorder = VoiceRecorder()

    var body: some View {
        NavigationStack {
            VStack(spacing: 25) {

                Image(systemName: recorder.isMonitoring
                      ? "waveform.circle.fill"
                      : "waveform.circle")
                    .font(.system(size: 90))
                    .foregroundStyle(
                        recorder.isMonitoring ? .red : .gray
                    )

                Text(recorder.status)
                    .font(.title2)
                    .multilineTextAlignment(.center)

                if recorder.isRecording {
                    Text("RECORDING")
                        .font(.headline)
                        .foregroundStyle(.red)

                    Text(formatDuration(recorder.recordingDuration))
                        .font(.system(size: 40, weight: .medium))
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
                .tint(recorder.isMonitoring ? .gray : .red)

                Spacer()
            }
            .padding()
            .navigationTitle("Night Voice")
        }
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

final class VoiceRecorder: NSObject, ObservableObject {

    @Published var isMonitoring = false
    @Published var isRecording = false
    @Published var status = "Ready"
    @Published var recordingDuration: TimeInterval = 0

    private let audioEngine = AVAudioEngine()
    private var audioFile: AVAudioFile?

    private var silenceTimer: Timer?
    private var durationTimer: Timer?

    private var lastVoiceTime = Date()

    // Change this later to tune sensitivity.
    // Lower = more sensitive.
    private let silenceThreshold: Float = -35

    func startMonitoring() {

        AVAudioSession.sharedInstance().requestRecordPermission { [weak self] allowed in

            DispatchQueue.main.async {

                guard allowed else {
                    self?.status = "Microphone permission denied"
                    return
                }

                self?.configureAudioSession()
                self?.beginListening()
            }
        }
    }

    private func configureAudioSession() {

        let session = AVAudioSession.sharedInstance()

        do {
            try session.setCategory(
                .record,
                mode: .measurement,
                options: [.allowBluetooth]
            )

            try session.setActive(true)

        } catch {
            status = "Audio setup failed: \(error.localizedDescription)"
        }
    }

    private func beginListening() {

        let input = audioEngine.inputNode

        let format = input.inputFormat(forBus: 0)

        input.removeTap(onBus: 0)

        input.installTap(
            onBus: 0,
            bufferSize: 1024,
            format: format
        ) { [weak self] buffer, _ in

            guard let self else { return }

            let level = self.audioLevel(buffer)

            DispatchQueue.main.async {
                self.processAudioLevel(level)
            }
        }

        do {

            audioEngine.prepare()
            try audioEngine.start()

            isMonitoring = true
            status = "Listening for voices..."

        } catch {

            status = "Could not start microphone: \(error.localizedDescription)"
        }
    }

    private func audioLevel(_ buffer: AVAudioPCMBuffer) -> Float {

        guard let channelData = buffer.floatChannelData?[0] else {
            return -160
        }

        let frameLength = Int(buffer.frameLength)

        var sum: Float = 0

        for i in 0..<frameLength {
            let sample = channelData[i]
            sum += sample * sample
        }

        let rms = sqrt(sum / Float(frameLength))

        if rms <= 0 {
            return -160
        }

        return 20 * log10(rms)
    }

    private func processAudioLevel(_ level: Float) {

        guard isMonitoring else { return }

        let now = Date()

        if level > silenceThreshold {

            lastVoiceTime = now

            if !isRecording {
                startRecording()
            }

        } else if isRecording {

            let silenceDuration = now.timeIntervalSince(lastVoiceTime)

            if silenceDuration >= 120 {
                stopRecording()
            }
        }
    }

    private func startRecording() {

        guard !isRecording else { return }

        let recordingsDirectory =
            FileManager.default.urls(
                for: .documentDirectory,
                in: .userDomainMask
            )[0]

        let filename = recordingsDirectory
            .appendingPathComponent(
                "Recording-\(timestamp()).m4a"
            )

        let settings = audioEngine.inputNode.outputFormat(forBus: 0).settings

        do {

            audioFile = try AVAudioFile(
                forWriting: filename,
                settings: settings
            )

            isRecording = true
            recordingDuration = 0
            status = "Recording..."

            durationTimer?.invalidate()

            durationTimer = Timer.scheduledTimer(
                withTimeInterval: 1,
                repeats: true
            ) { [weak self] _ in

                guard let self else { return }

                self.recordingDuration += 1
            }

            // Add a second tap specifically for writing audio.
            let input = audioEngine.inputNode

            input.removeTap(onBus: 0)

            input.installTap(
                onBus: 0,
                bufferSize: 1024,
                format: input.inputFormat(forBus: 0)
            ) { [weak self] buffer, _ in

                guard let self else { return }

                do {
                    try self.audioFile?.write(from: buffer)
                } catch {
                    print("Recording error:", error)
                }
            }

        } catch {

            status = "Recording failed: \(error.localizedDescription)"
        }
    }

    private func stopRecording() {

        guard isRecording else { return }

        audioEngine.inputNode.removeTap(onBus: 0)

        audioFile = nil

        durationTimer?.invalidate()
        durationTimer = nil

        isRecording = false
        recordingDuration = 0

        status = "Listening for voices..."

        // Reinstall the monitoring tap.
        beginListening()
    }

    func stopMonitoring() {

        silenceTimer?.invalidate()
        durationTimer?.invalidate()

        silenceTimer = nil
        durationTimer = nil

        audioEngine.stop()

        audioEngine.inputNode.removeTap(onBus: 0)

        audioFile = nil

        isMonitoring = false
        isRecording = false

        recordingDuration = 0

        status = "Ready"

        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
    }

    private func timestamp() -> String {

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HH-mm-ss"

        return formatter.string(from: Date())
    }
}

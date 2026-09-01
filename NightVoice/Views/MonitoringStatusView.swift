import SwiftUI

struct MonitoringStatusView: View {
    @ObservedObject var recorder: VoiceRecorder

    var body: some View {
        Button(action: controlTapped) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(recorder.isMonitoring ? 0.14 : 0.08))

                if recorder.isRecording {
                    Circle()
                        .stroke(.red.opacity(0.22), lineWidth: 8)

                    Circle()
                        .trim(from: 0, to: timeoutProgress)
                        .stroke(
                            .red,
                            style: StrokeStyle(lineWidth: 8, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 0.25), value: recorder.silenceTimeRemaining)

                    Image(systemName: "stop.fill")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(.red)
                } else {
                    Image(systemName: statusImageName)
                        .font(.system(size: 75))
                        .foregroundStyle(statusColor)
                }
            }
            .frame(width: 104, height: 104)
        }
        .buttonStyle(.plain)
        .disabled(!recorder.isMonitoring)
        .accessibilityLabel(controlAccessibilityLabel)

        Text(recorder.status)
            .font(.title2)

        if recorder.isRecording {
            Text(DurationFormatter.string(from: recorder.recordingDuration))
                .font(.system(size: 36, weight: .medium))
                .monospacedDigit()

            Text("Quiet-time limit: \(DurationFormatter.string(from: recorder.silenceTimeRemaining))")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Text("Detected sound resets the timer")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var statusImageName: String {
        recorder.isRecording ? "record.circle.fill" : recorder.isMonitoring ? "waveform.circle.fill" : "waveform.circle"
    }

    private var statusColor: Color {
        recorder.isRecording ? .red : recorder.isMonitoring ? .orange : .gray
    }

    private var timeoutProgress: CGFloat {
        CGFloat(recorder.silenceTimeRemaining / VoiceRecorder.silenceTimeout)
    }

    private var controlAccessibilityLabel: String {
        if recorder.isRecording {
            return "Stop recording and continue monitoring"
        }

        if recorder.isMonitoring {
            return "Start recording now"
        }

        return "Start monitoring to enable manual recording"
    }

    private func controlTapped() {
        if recorder.isRecording {
            recorder.stopRecordingAndResumeMonitoring()
        } else {
            recorder.startRecordingManually()
        }
    }
}

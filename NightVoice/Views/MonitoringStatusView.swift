import SwiftUI

struct MonitoringStatusView: View {
    @ObservedObject var recorder: VoiceRecorder

    var body: some View {
        Image(systemName: statusImageName)
            .font(.system(size: 75))
            .foregroundStyle(statusColor)

        Text(recorder.status)
            .font(.title2)

        if recorder.isRecording {
            Text(DurationFormatter.string(from: recorder.recordingDuration))
                .font(.system(size: 36, weight: .medium))
                .monospacedDigit()
        }
    }

    private var statusImageName: String {
        recorder.isRecording ? "record.circle.fill" : recorder.isMonitoring ? "waveform.circle.fill" : "waveform.circle"
    }

    private var statusColor: Color {
        recorder.isRecording ? .red : recorder.isMonitoring ? .orange : .gray
    }
}

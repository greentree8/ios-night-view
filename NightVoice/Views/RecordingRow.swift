import SwiftUI

struct RecordingRow: View {
    let recording: Recording
    @ObservedObject var recorder: VoiceRecorder

    var body: some View {
        HStack {
            Button { recorder.togglePlayback(recording) } label: {
                Image(systemName: recorder.playingURL == recording.url ? "stop.circle.fill" : "play.circle.fill")
                    .font(.system(size: 32))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 4) {
                Text(recording.name).font(.headline)
                Text(recording.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Spacer()

            Text(DurationFormatter.string(from: recording.duration))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

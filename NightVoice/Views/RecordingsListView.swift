import SwiftUI

struct RecordingsListView: View {
    @ObservedObject var recorder: VoiceRecorder

    var body: some View {
        HStack {
            Text("Recordings").font(.title3.bold())
            Spacer()
            Text("\(recorder.recordings.count)").foregroundStyle(.secondary)
        }

        if recorder.recordings.isEmpty {
            ContentUnavailableView(
                "No Recordings",
                systemImage: "waveform",
                description: Text("Detected recordings will appear here.")
            )
        } else {
            List {
                ForEach(recorder.recordings) { recording in
                    RecordingRow(recording: recording, recorder: recorder)
                }
                .onDelete { recorder.deleteRecordings(at: $0) }
            }
            .listStyle(.plain)
        }
    }
}

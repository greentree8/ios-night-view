import SwiftUI

struct ContentView: View {
    @StateObject private var recorder = VoiceRecorder()

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                MonitoringStatusView(recorder: recorder)
                Button {
                    recorder.isMonitoring ? recorder.stopMonitoring() : recorder.startMonitoring()
                } label: {
                    Text(recorder.isMonitoring ? "Stop Monitoring" : "Start Monitoring")
                        .font(.headline).frame(maxWidth: .infinity).padding()
                }
                .buttonStyle(.borderedProminent)

                SensitivityControl(sensitivity: $recorder.sensitivity)
                Divider()
                RecordingsListView(recorder: recorder)
                Spacer()
            }
            .padding()
            .navigationTitle("Night Voice")
            .onAppear { recorder.loadRecordings() }
        }
    }
}

#Preview {
    ContentView()
}

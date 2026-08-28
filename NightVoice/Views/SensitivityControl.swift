import SwiftUI

struct SensitivityControl: View {
    @Binding var sensitivity: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sensitivity")
                .font(.headline)

            Slider(value: $sensitivity, in: 0...1)
                .accessibilityValue("\(Int(sensitivity * 100)) percent")

            HStack {
                Text("Less sensitive")
                Spacer()
                Text("More sensitive")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

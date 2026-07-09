import SwiftUI

extension Color {
    static func battery(_ pct: Int) -> Color {
        if pct > 50 { return .green }
        if pct > 20 { return .yellow }
        return .red
    }
}

// MARK: - Shared chart pod toggle

struct PodToggleButton: View {
    let label: String
    let color: Color
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Text(label)
                .font(.caption.bold())
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(isOn ? color.opacity(0.12) : Color.clear)
                .foregroundStyle(isOn ? color : Color.secondary)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(isOn ? color.opacity(0.4) : Color.secondary.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

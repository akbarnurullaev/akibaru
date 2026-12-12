import SharedKit
import SwiftUI

/// Lightweight, static native iOS status dot (zero continuous animations).
struct StatusDot: View {
    let color: Color
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
    }
}

/// Calm, native iOS status badge for tmux sessions.
struct StatusBadge: View {
    let status: AgentStatus

    var body: some View {
        HStack(spacing: 5) {
            StatusDot(color: color, size: 7)
            Text(status.displayName)
                .font(.caption.weight(.medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
    }

    var color: Color {
        switch status {
        case .running: return .blue
        case .waitingForInput: return .orange
        case .done: return .green
        case .error: return .red
        case .idle: return Color(uiColor: .secondaryLabel)
        }
    }
}

import SwiftUI

struct StatusDot: View {
    let status: StoplightStatus
    var size: CGFloat = 12

    var body: some View {
        Circle()
            .fill(status.color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Circle().stroke(.white.opacity(0.28), lineWidth: 1)
            }
            .shadow(color: status.color.opacity(0.32), radius: status == .unknown ? 0 : 4)
            .accessibilityLabel(status.label)
    }
}

struct StatusBadge: View {
    let status: StoplightStatus

    var body: some View {
        HStack(spacing: 7) {
            StatusDot(status: status, size: 10)
            Text(status.label)
                .font(.callout.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(status.color.opacity(0.11), in: Capsule())
        .foregroundStyle(status == .unknown ? .secondary : .primary)
    }
}

struct IntegrationBadge: View {
    let integration: IntegrationResult

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: integration.kind.symbol)
                .font(.caption.weight(.semibold))
            Text(integration.kind.rawValue)
                .font(.caption.weight(.medium))
            StatusDot(status: integration.status, size: 7)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.7), in: Capsule())
        .help(integration.detail.isEmpty ? integration.title : integration.detail)
    }
}

struct SummaryTile: View {
    let status: StoplightStatus
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            StatusDot(status: status, size: 15)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(count)")
                    .font(.title2.weight(.bold))
                    .contentTransition(.numericText())
                Text(status.label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(status.color.opacity(0.16), lineWidth: 1)
        }
    }
}

extension Date {
    var repoWatchRelative: String {
        if self == .distantPast { return "Never" }
        return formatted(.relative(presentation: .named))
    }
}

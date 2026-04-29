import SwiftUI

enum GraphiteTheme {
    static let graphite = Color(red: 0.08, green: 0.09, blue: 0.105)
    static let graphite2 = Color(red: 0.13, green: 0.145, blue: 0.16)
    static let panel = Color(red: 0.96, green: 0.975, blue: 0.98)
    static let ink = Color(red: 0.08, green: 0.095, blue: 0.11)
    static let cyan = Color(red: 0.0, green: 0.82, blue: 0.92)
    static let lime = Color(red: 0.68, green: 0.95, blue: 0.39)
    static let coral = Color(red: 1.0, green: 0.43, blue: 0.36)
    static let violet = Color(red: 0.48, green: 0.43, blue: 1.0)

    static var appBackground: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.965, green: 0.978, blue: 0.985),
                Color(red: 0.985, green: 0.985, blue: 0.955),
                Color(red: 0.965, green: 0.975, blue: 0.97)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

struct LogoMark: View {
    var size: CGFloat
    var progress: Double = 1

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.18)
                .fill(GraphiteTheme.graphite)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.18)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                )

            Path { path in
                let w = size
                path.move(to: CGPoint(x: w * 0.24, y: w * 0.68))
                path.addLine(to: CGPoint(x: w * 0.40, y: w * 0.45))
                path.addLine(to: CGPoint(x: w * 0.54, y: w * 0.56))
                path.addLine(to: CGPoint(x: w * 0.74, y: w * 0.30))
            }
            .trim(from: 0, to: progress)
            .stroke(GraphiteTheme.cyan, style: StrokeStyle(lineWidth: size * 0.055, lineCap: .round, lineJoin: .round))

            ForEach(0..<4, id: \.self) { index in
                Circle()
                    .fill(index == 3 ? GraphiteTheme.lime : GraphiteTheme.cyan)
                    .frame(width: size * 0.105, height: size * 0.105)
                    .position(node(index, size: size))
                    .scaleEffect(progress)
            }

            RoundedRectangle(cornerRadius: 1)
                .fill(.white.opacity(0.22))
                .frame(width: size * 0.50, height: 1)
                .offset(y: size * 0.22)
        }
        .frame(width: size, height: size)
        .shadow(color: GraphiteTheme.cyan.opacity(0.22), radius: size * 0.18, y: size * 0.08)
    }

    private func node(_ index: Int, size: CGFloat) -> CGPoint {
        let points = [
            CGPoint(x: size * 0.24, y: size * 0.68),
            CGPoint(x: size * 0.40, y: size * 0.45),
            CGPoint(x: size * 0.54, y: size * 0.56),
            CGPoint(x: size * 0.74, y: size * 0.30)
        ]
        return points[index]
    }
}

struct StatusBadge: View {
    var status: ProcessingStatus

    var body: some View {
        HStack(spacing: 8) {
            if case .running = status {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: icon)
                    .foregroundStyle(color)
            }
            Text(status.message)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(color.opacity(0.1), in: Capsule())
    }

    private var color: Color {
        switch status {
        case .failure: return .red
        case .success: return .green
        case .running: return .cyan
        case .idle: return .secondary
        }
    }

    private var icon: String {
        switch status {
        case .failure: return "xmark.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .running: return "hourglass"
        case .idle: return "circle.dotted"
        }
    }
}

struct Panel<Content: View>: View {
    var title: String
    var icon: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: icon)
                .font(.headline)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.68), in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.black.opacity(0.08))
        )
    }
}

struct EmptyStateView: View {
    var title: String
    var systemImage: String
    var message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 46, weight: .semibold))
                .foregroundStyle(GraphiteTheme.cyan)
            Text(title)
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(28)
    }
}

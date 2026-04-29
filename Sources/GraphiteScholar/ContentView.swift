import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var store: ScholarStore

    var body: some View {
        ZStack {
            if store.hasEnteredWorkspace {
                WorkspaceView()
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            } else {
                LaunchView {
                    withAnimation(.spring(response: 0.7, dampingFraction: 0.86)) {
                        store.hasEnteredWorkspace = true
                    }
                }
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
    }
}

private struct LaunchView: View {
    var enter: () -> Void
    @State private var progress = 0.0
    @State private var showControls = false

    var body: some View {
        ZStack {
            GraphiteTheme.graphite
                .ignoresSafeArea()

            GeometryReader { geometry in
                Path { path in
                    let h = geometry.size.height
                    let w = geometry.size.width
                    for index in 0..<9 {
                        let y = h * (0.2 + CGFloat(index) * 0.075)
                        path.move(to: CGPoint(x: w * 0.08, y: y))
                        path.addCurve(
                            to: CGPoint(x: w * 0.92, y: y + CGFloat(index % 3 - 1) * 12),
                            control1: CGPoint(x: w * 0.32, y: y - 36),
                            control2: CGPoint(x: w * 0.66, y: y + 36)
                        )
                    }
                }
                .trim(from: 0, to: progress)
                .stroke(.white.opacity(0.06), lineWidth: 1)
            }

            VStack(spacing: 24) {
                LogoMark(size: 128, progress: progress)
                    .scaleEffect(0.82 + progress * 0.18)

                VStack(spacing: 10) {
                    Text("Graphite Scholar")
                        .font(.system(size: 58, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("Research paper retrieval, figure triage, and chart digitization.")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.70))
                }
                .opacity(progress)
                .offset(y: (1 - progress) * 18)

                HStack(spacing: 12) {
                    launchChip("Semantic Scholar")
                    launchChip("arXiv")
                    launchChip("Crossref")
                    launchChip("OpenAlex")
                    launchChip("Unpaywall")
                }
                .opacity(showControls ? 1 : 0)

                Button(action: enter) {
                    Label("Enter Workspace", systemImage: "arrow.right")
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(GraphiteTheme.cyan)
                .opacity(showControls ? 1 : 0)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.15)) {
                progress = 1
            }
            withAnimation(.easeOut(duration: 0.45).delay(0.72)) {
                showControls = true
            }
        }
    }

    private func launchChip(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.82))
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.white.opacity(0.08), in: Capsule())
    }
}

private struct WorkspaceView: View {
    @EnvironmentObject private var store: ScholarStore

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ZStack {
                GraphiteTheme.appBackground
                    .ignoresSafeArea()
                currentView
                    .padding(24)
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                LogoMark(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Graphite")
                        .font(.headline)
                    Text("Scholar")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)

            VStack(spacing: 6) {
                ForEach(WorkspaceTab.allCases) { tab in
                    Button {
                        withAnimation(.snappy(duration: 0.2)) {
                            store.selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tab.icon)
                                .frame(width: 24)
                            Text(tab.title)
                            Spacer()
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .background(store.selectedTab == tab ? GraphiteTheme.cyan.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)

            Spacer()

            VStack(alignment: .leading, spacing: 9) {
                Text("\(store.papers.count) papers")
                Text("\(store.figures.count) figures")
                Text("\(store.digitizerFigures.count) digitizer-ready")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(16)
        }
        .frame(width: 210)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private var currentView: some View {
        switch store.selectedTab {
        case .search:
            SearchView()
        case .library:
            LibraryView()
        case .figures:
            FiguresView()
        case .digitizer:
            DigitizerView()
        case .access:
            CampusAccessView()
        }
    }
}

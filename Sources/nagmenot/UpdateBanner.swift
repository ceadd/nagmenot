import SwiftUI

/// Thin bar above the drop zone for update news.
struct UpdateBanner: View {
    @EnvironmentObject var updater: UpdateManager

    var body: some View {
        switch updater.state {
        case .ready(let v):
            bar(icon: "arrow.down.circle.fill", text: "NagMeNot \(v) is ready to install.") {
                Button("Restart Now") { updater.restartNow() }
                    .help("Install the update and reopen NagMeNot")
            }
        case .downloading(let v):
            bar(icon: "arrow.down.circle", text: "Downloading NagMeNot \(v)…") { ProgressView().controlSize(.small) }
        case .checking:
            bar(icon: "arrow.triangle.2.circlepath", text: "Checking for updates…") { ProgressView().controlSize(.small) }
        case .upToDate, .unavailable, .failed:
            bar(icon: "info.circle", text: updater.statusText) {
                Button { updater.dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("Dismiss")
            }
        case .idle:
            EmptyView()
        }
    }

    private func bar<Trailing: View>(icon: String, text: String, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Color.accentColor)
            Text(text).font(.callout.weight(.medium))
            Spacer()
            trailing()
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.1))
    }
}

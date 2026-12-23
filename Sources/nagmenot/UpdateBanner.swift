import SwiftUI
import NagMeNotCore

/// Thin bar above the drop zone for update news.
struct UpdateBanner: View {
    @EnvironmentObject var updater: UpdateManager
    @EnvironmentObject var list: ItemList

    var body: some View {
        switch updater.state {
        case .ready(let v):
            bar(icon: "arrow.down.circle.fill", text: "NagMeNot \(v) is ready to install.") {
                Button("Restart Now") { updater.restartNow() }
                    .disabled(list.isBusy)   // apps still being cleared
                    .help("Install the update and reopen NagMeNot")
            }
        case .downloading(let v):
            bar(icon: "arrow.down.circle", text: "Downloading NagMeNot \(v)…") { ProgressView().controlSize(.small) }
        case .checking:
            bar(icon: "arrow.triangle.2.circlepath", text: "Checking for updates…") { ProgressView().controlSize(.small) }
        case .unavailable:
            bar(icon: "info.circle", text: updater.statusText) {
                if let page = updater.releasePage {
                    Button("Download") { NSWorkspace.shared.open(page) }
                        .help("Open the release page on GitHub")
                }
                dismissButton
            }
        case .upToDate, .failed:
            bar(icon: "info.circle", text: updater.statusText) {
                dismissButton
            }
        case .idle:
            EmptyView()
        }
    }

    private var dismissButton: some View {
        Button { updater.dismiss() } label: { Image(systemName: "xmark") }
            .buttonStyle(.borderless)
            .help("Dismiss")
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

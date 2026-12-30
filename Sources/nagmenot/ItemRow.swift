import SwiftUI
import NagMeNotCore

struct ItemRow: View {
    @EnvironmentObject var list: ItemList
    @ObservedObject var item: Item

    static let appManagementSettings =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if item.result == nil {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: icon).foregroundStyle(iconColor)
                }
                Text(item.url.lastPathComponent)
                    .lineLimit(1).truncationMode(.middle)
                    .font(.body.weight(.medium))
                Spacer()
                actions
            }
            Text(status)
                .font(.caption)
                .foregroundStyle(isError ? .red : .secondary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var actions: some View {
        switch item.result {
        case .cleared:
            Button("Open") {
                NSWorkspace.shared.openApplication(at: item.url, configuration: .init()) { _, _ in }
            }
        case .notPermitted:
            Button("Open Settings") { NSWorkspace.shared.open(Self.appManagementSettings) }
        case nil:
            Button { list.stop(item) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Stop")
        default:
            Button { list.remove(item) } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Remove from list")
        }
    }

    private var status: String {
        switch item.result {
        case nil: return "Clearing…"
        case .cleared: return "Done, it'll open without the warning now"
        case .notAnApp: return "Not an app, skipped"
        case .cancelled: return "Cancelled, your password is needed to change this app"
        case .stopped: return "Stopped before it finished"
        case .notPermitted:
            return "macOS blocked this. Allow NagMeNot in System Settings → Privacy & Security → App Management, then drop it again."
        case .readOnlyDisk:
            return "This disk is read-only. Copy the app to Applications first, then drop that copy here."
        case .locked(let name):
            return "“\(name)” is locked. In Finder, choose File → Get Info, untick Locked, then drop the app again."
        case .permissionDenied: return "Your account can't change this app"
        case .failed(let message): return "Failed: \(message)"
        }
    }

    private var isError: Bool {
        switch item.result {
        case .failed, .permissionDenied: return true
        default: return false
        }
    }

    private var icon: String {
        switch item.result {
        case .cleared: return "checkmark.circle.fill"
        case .notAnApp: return "info.circle"
        case .cancelled, .stopped: return "xmark.circle"
        default: return "exclamationmark.triangle.fill"
        }
    }

    private var iconColor: Color {
        switch item.result {
        case .cleared: return .green
        case .notAnApp, .cancelled, .stopped: return .secondary
        case .notPermitted, .readOnlyDisk, .locked: return .orange
        default: return .red
        }
    }
}

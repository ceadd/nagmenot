import SwiftUI
import NagMeNotCore

struct AboutView: View {
    @EnvironmentObject var updater: UpdateManager
    @EnvironmentObject var list: ItemList

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 80, height: 80)
            Text("NagMeNot").font(.title.weight(.semibold))
            Text("Version \(Bundle.main.shortVersion)").foregroundStyle(.secondary)
            Text("Stop the nag. Drop an app from GitHub on the window\nand it opens without the “can't verify” warning.")
                .font(.callout).multilineTextAlignment(.center).padding(.top, 4)
            Text("Made by CEADD (Chad L)")
                .font(.callout.weight(.medium)).padding(.top, 4)
            Link("github.com/ceadd/nagmenot", destination: URL(string: "https://github.com/ceadd/nagmenot")!)
                .font(.callout)
            Text("Free and open source under the MIT License.")
                .font(.caption).foregroundStyle(.secondary)

            Divider().padding(.vertical, 8)

            HStack {
                Text(updater.statusText).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if case .ready = updater.state {
                    Button("Restart Now") { updater.restartNow() }
                        .disabled(list.isBusy)   // apps still being cleared
                } else {
                    Button("Check for Updates") { Task { await updater.check(userInitiated: true) } }
                        .disabled(updater.isBusy)
                }
            }
        }
        .padding(24)
        .frame(width: 420)
    }
}

extension Bundle {
    var shortVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev" }
}

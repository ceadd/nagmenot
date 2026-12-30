import SwiftUI
import UniformTypeIdentifiers
import NagMeNotCore

struct ContentView: View {
    @EnvironmentObject var list: ItemList
    @EnvironmentObject var appDelegate: AppDelegate
    @State private var isTargeted = false
    @State private var showImporter = false

    var body: some View {
        VStack(spacing: 0) {
            if appDelegate.isFinishing { finishingBanner }
            UpdateBanner()
            dropZone
                .padding(20)

            if !list.items.isEmpty {
                Divider()
                List {
                    ForEach(list.items) { item in
                        ItemRow(item: item)
                    }
                }
                .listStyle(.inset)
                HStack {
                    Spacer()
                    Button("Clear List") { list.clearFinished() }
                        .disabled(list.items.allSatisfy { $0.result == nil })
                }
                .padding(10)
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.applicationBundle],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { list.add(urls) }
        }
        .fileDialogDefaultDirectory(URL(fileURLWithPath: "/Applications"))
    }

    /// Shown when the user quits while apps are still waiting.
    private var finishingBanner: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("Finishing your apps, then quitting…").font(.callout.weight(.medium))
            Spacer()
            Button("Quit Now") { appDelegate.quitNow() }
                .help("Quit without clearing the apps still waiting")
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.1))
    }

    private var dropZone: some View {
        VStack(spacing: 10) {
            Image(systemName: "bell.slash")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text("Drop apps here")
                .font(.title3.weight(.medium))
            Button("Choose Apps…") { showImporter = true }
                .controlSize(.large)
            Text("Clears the “can't verify” warning so the app opens normally.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: list.items.isEmpty ? .infinity : 150)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                .foregroundStyle(isTargeted ? Color.accentColor : Color.secondary.opacity(0.4))
                .background(RoundedRectangle(cornerRadius: 14).fill(isTargeted ? Color.accentColor.opacity(0.08) : .clear))
        )
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            list.add(files)
            return !files.isEmpty
        } isTargeted: { isTargeted = $0 }
    }
}

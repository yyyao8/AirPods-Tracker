import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var usage = UsageModel()
    @StateObject private var healthKit = HealthKitSync()
    @State private var showFilePicker = false

    var body: some View {
        AirPodsRootView(model: usage, showPicker: $showFilePicker)
            .environmentObject(healthKit)
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: [.xml]
            ) { result in
                switch result {
                case .success(let url):
                    usage.load(url)
                case .failure(let error):
                    usage.errorMessage = error.localizedDescription
                }
            }
            .task {
                // 首次打开时在展示系统授权后读取耳机音频暴露记录。
                await healthKit.refresh(model: usage)
            }
    }
}

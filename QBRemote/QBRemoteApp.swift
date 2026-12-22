import QBKit
import SwiftUI

@main
struct QBRemoteApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { model.open($0) }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active: model.store?.start()
                    case .background: model.store?.stop()
                    default: break
                    }
                }
        }
    }
}

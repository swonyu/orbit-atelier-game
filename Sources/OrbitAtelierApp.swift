import SwiftUI

@main
struct OrbitAtelierApp: App {
    @State private var model = AtelierModel()
    var body: some Scene {
        WindowGroup {
            AtelierView(model: model)
                .preferredColorScheme(.dark)
        }
    }
}

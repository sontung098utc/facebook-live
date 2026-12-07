import SwiftUI

@main
struct FBLiveBeautyApp: App {
    var body: some Scene {
        WindowGroup {
            LiveStudioView()
                .preferredColorScheme(.dark)
        }
    }
}

import SwiftUI

@main
struct MJRCloudFlowApp: App {
    @StateObject private var auth = DriveAuth()
    @StateObject private var store: UploadStore

    init() {
        let auth = DriveAuth()
        _auth = StateObject(wrappedValue: auth)
        _store = StateObject(wrappedValue: UploadStore(auth: auth))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(auth)
                .environmentObject(store)
        }
    }
}

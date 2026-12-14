#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// In-memory header fixture. No pairing, authorization, account or recording mutation.
struct DebugConnectionsHarness: View {
    static var garminStatus: GarminConnectionStatus {
        let arguments = ProcessInfo.processInfo.arguments
        let linked = arguments.firstIndex(of: "-OutboundDebugConnectionsCount").map { index in
            arguments.indices.contains(index + 1) && arguments[index + 1] == "2"
        } ?? false
        var status = GarminConnectionStatus(available: true, connected: linked,
            activityImportEnabled: linked, lastImportedAt: linked ? "2026-12-12T16:42:00Z" : nil)
        status.exportEnabled = true
        return status
    }

    var body: some View {
        NavigationStack {
            List {
                NavigationLink("Open pushed page") {
                    List { Text("Existing content") }
                        .navigationTitle("Details")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Save") {} } }
                }
                Text("Connection focus never changes workout settings")
                TextField("Example input", text: .constant(""))
            }
            .navigationTitle("Connections preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ConnectionsButton()
                    Button {} label: { Image(systemName: "bell") }
                }
            }
        }
    }
}
#endif

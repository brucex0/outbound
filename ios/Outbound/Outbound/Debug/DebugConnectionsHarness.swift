#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// In-memory header fixture. No pairing, authorization, account or recording mutation.
struct DebugConnectionsHarness: View {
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

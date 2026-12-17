import SwiftUI
import PhotosUI
import ImageIO
import UIKit

/// Setup choices are explicit so discovery never implies automatic membership.
struct GroupSetupAccessFields: View {
    @Binding var visibility: String?
    @Binding var joinPolicy: String?
    var showsJoinPolicy = true

    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            Text(String(localized: "Who can find this Group?", table: "GroupSetup")).font(.headline)
            choice(String(localized: "Listed", table: "GroupSetup"), detail: String(localized: "People can find it in community search.", table: "GroupSetup"), value: "public", selection: $visibility)
            choice(String(localized: "Unlisted", table: "GroupSetup"), detail: String(localized: "People need your Group link to find it.", table: "GroupSetup"), value: "unlisted", selection: $visibility)
            if showsJoinPolicy {
            Text(String(localized: "How can people join?", table: "GroupSetup")).font(.headline)
            choice(String(localized: "Open", table: "GroupSetup"), detail: String(localized: "People join after choosing Join.", table: "GroupSetup"), value: "open", selection: $joinPolicy)
            choice(String(localized: "Approval required", table: "GroupSetup"), detail: String(localized: "An owner or admin reviews each request.", table: "GroupSetup"), value: "request", selection: $joinPolicy)
            }
            Text(String(localized: "Members’ personal workouts stay private.", table: "GroupSetup"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func choice(_ title: String, detail: String, value: String, selection: Binding<String?>) -> some View {
        Button { selection.wrappedValue = value } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if selection.wrappedValue == value { Image(systemName: "checkmark") }
            }.outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.choice(isSelected: selection.wrappedValue == value)))
        .accessibilityIdentifier("group.setup.\(value)")
    }
}

enum GroupSetupLabels {
    static func interest(_ value: String) -> String {
        switch value {
        case "running": String(localized: "Running", table: "GroupSetup")
        case "walking": String(localized: "Walking", table: "GroupSetup")
        case "hiking": String(localized: "Hiking", table: "GroupSetup")
        case "cycling": String(localized: "Cycling", table: "GroupSetup")
        case "swimming": String(localized: "Swimming", table: "GroupSetup")
        case "strength": String(localized: "Strength", table: "GroupSetup")
        default: String(localized: "Mixed", table: "GroupSetup")
        }
    }
}

struct CommunityGroupPreviewContent: View {
    let preview: CommunityGroupPreviewDTO
    var body: some View {
        VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
            if let image = preview.imageUrl.flatMap(URL.init(string:)) {
                AsyncImage(url: image) { image in image.resizable().scaledToFit() } placeholder: { Color.clear }
                    .frame(maxHeight: 200).clipShape(RoundedRectangle(cornerRadius: OutboundRadius.control))
            }
            Text(preview.name).font(.title2.bold())
            if let city = preview.city, !city.isEmpty { Label(city, systemImage: "mappin.and.ellipse").foregroundStyle(.secondary) }
            if let description = preview.description, !description.isEmpty { Text(description) }
            Text(preview.joinPolicy == "open"
                ? String(localized: "Open membership", table: "GroupSetup")
                : String(localized: "Approval required", table: "GroupSetup"))
                .font(.subheadline).foregroundStyle(.secondary)
            if let event = preview.nextEvent {
                Text(String(localized: "Next activity", table: "GroupSetup")).font(.headline)
                Text(event.title)
                Text(event.startsAt.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                Text(GroupSetupLabels.interest(event.activityType)).font(.subheadline)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CommunityGroupShareView: View {
    @EnvironmentObject private var groupStore: GroupStore
    let group: GroupDTO
    @State private var preview: CommunityGroupPreviewDTO?
    var body: some View {
        SocialInvitationQRCodeView(subject: group.name, communityPreview: preview, source: "community") {
            guard let share = await groupStore.shareCommunity(group) else { return nil }
            preview = share.preview
            return URL(string: share.url)
        }
        .navigationTitle(String(localized: "Share Group", table: "GroupSetup"))
    }
}

/// The preview is read-only; only the primary button can mutate membership.
struct CommunityGroupLinkReviewView: View {
    @EnvironmentObject private var groupStore: GroupStore
    @Environment(\.analyticsManager) private var analyticsManager
    let token: String
    let close: () -> Void
    @State private var preview: CommunityGroupPreviewDTO?
    @State private var loading = true
    @State private var submitting = false
    @State private var status: CommunityGroupMembershipStatus? = nil
    @State private var feedback: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: OutboundSpacing.standard) {
                    if let preview {
                        CommunityGroupPreviewContent(preview: preview)
                        if let status {
                            Text(status == .pending
                                ? String(localized: "Your request was sent. Waiting for membership approval.", table: "GroupSetup")
                                : String(localized: "You joined the Group.", table: "GroupSetup"))
                                .font(.headline).accessibilityIdentifier("group.share.result")
                        } else {
                            Button(preview.joinPolicy == "open"
                                ? String(localized: "Join Group", table: "GroupSetup")
                                : String(localized: "Request to join", table: "GroupSetup")) {
                                submitting = true
                                Task {
                                    let result = await groupStore.joinCommunity(token: token)
                                    guard !Task.isCancelled else { return }
                                    submitting = false
                                    if let result {
                                        status = result
                                        await analyticsManager?.track(.init(.groupMembershipChanged, properties: [.entrySource: .string("community_link"), .result: .string(result.rawValue)]))
                                    } else { feedback = String(localized: "This Group couldn’t be updated. Try again.", table: "GroupSetup") }
                                }
                            }
                            .buttonStyle(OutboundButtonStyle(.primary))
                            .disabled(submitting).accessibilityIdentifier("group.share.join")
                            if submitting { ProgressView() }
                        }
                    } else if loading { ProgressView() }
                    else {
                        Text(String(localized: "This Group link is unavailable. It may have expired or been revoked.", table: "GroupSetup"))
                        Button(String(localized: "Try again", table: "GroupSetup")) { Task { await load() } }
                            .buttonStyle(OutboundButtonStyle(.primary))
                    }
                }.padding(OutboundSpacing.screen)
            }
            .navigationTitle(String(localized: "Community Group", table: "GroupSetup"))
            .toolbar { ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Done", table: "GroupSetup"), action: close)
            } }
        }
        .task { await load() }
        .overlay(alignment: .top) {
            if let feedback { Text(feedback).padding().background(.regularMaterial, in: Capsule()).allowsHitTesting(false) }
        }
        .task(id: feedback) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            feedback = nil
        }
    }
    private func load() async {
        loading = true
        preview = await groupStore.communityPreview(token: token)
        status = preview?.membershipStatus
        loading = false
    }
}

/// Reuse the importer’s orientation/mirroring transform; publish pixels only,
/// intentionally excluding library location and capture metadata from group photos.
enum GroupProfilePhoto {
    static func load(_ item: PhotosPickerItem) async -> Data? {
        do {
            guard let file = try await item.loadTransferable(type: PickedPhotoFile.self) else { return nil }
            return await Task.detached(priority: .userInitiated) {
                defer {
                    do { try FileManager.default.removeItem(at: file.url) }
                    catch { ActivityDiagnosticLog.error(.persistence, "Group photo cleanup failed error=\(ActivityDiagnosticLog.errorCategory(error))") }
                }
                guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
                      let image = ActivityPhotoImporter.downsampledImage(from: source) else {
                    ActivityDiagnosticLog.error(.persistence, "Group photo preparation failed reason=decode_or_size")
                    return nil
                }
                for quality in [0.82, 0.65, 0.45, 0.25] {
                    if let jpeg = image.jpegData(compressionQuality: quality), jpeg.count <= 2 * 1024 * 1024 { return jpeg }
                }
                ActivityDiagnosticLog.error(.persistence, "Group photo preparation failed reason=size_limit")
                return nil
            }.value
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return nil }
            ActivityDiagnosticLog.error(.persistence, "Group photo import failed error=\(ActivityDiagnosticLog.errorCategory(error))")
            return nil
        }
    }
}

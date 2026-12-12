import SwiftUI
import UIKit

/// A link belongs to this presentation only; reopening requests a current invitation.
struct SocialInvitationQRCodeView: View {
    @Environment(\.analyticsManager) private var analyticsManager
    let subject: String
    var startsAt: Date? = nil
    var membersOnly = false
    let source: String
    let loadInvitation: @MainActor () async -> URL?
    @State private var invitationURL: URL?
    @State private var isLoading = false
    @State private var didFail = false
    @State private var showsCopied = false

    var body: some View {
        ScrollView {
            VStack(spacing: OutboundSpacing.standard) {
                Text(subject).outboundTextStyle(.title)
                if let startsAt {
                    Text(startsAt.formatted(date: .abbreviated, time: .shortened))
                        .outboundTextStyle(.supporting)
                }
                Text(String(localized: "Scan to review this invitation before joining.", table: "SocialInvitationQR"))
                    .outboundTextStyle(.supporting)
                if membersOnly {
                    Text(String(localized: "This activity invitation is for existing Group members.", table: "SocialInvitationQR"))
                        .outboundTextStyle(.caption).foregroundStyle(.secondary)
                }
                if let invitationURL, let image = QRCodeRenderer.image(for: invitationURL) {
                    Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                        .frame(maxWidth: 280)
                        .accessibilityLabel(String(localized: "Invitation QR code", table: "SocialInvitationQR"))
                        .accessibilityIdentifier("social.invite.qr.image")
                    Button {
                        track("shared")
                        Task { await SystemSharePresenter.present(activityItems: [invitationURL]) }
                    } label: {
                        Label(String(localized: "Share invite link", table: "SocialInvitationQR"), systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(OutboundButtonStyle(.primary))
                    Button {
                        UIPasteboard.general.url = invitationURL
                        showsCopied = true
                        track("copied")
                    } label: {
                        Label(String(localized: "Copy invite link", table: "SocialInvitationQR"), systemImage: "doc.on.doc")
                    }
                    .buttonStyle(OutboundButtonStyle(.secondary))
                } else if isLoading {
                    ProgressView(String(localized: "Loading invitation…", table: "SocialInvitationQR"))
                } else if didFail {
                    Text(String(localized: "Invitation unavailable. Try again.", table: "SocialInvitationQR"))
                        .outboundTextStyle(.supporting).foregroundStyle(.secondary)
                    Button(String(localized: "Try again", table: "SocialInvitationQR")) { Task { await load() } }
                        .buttonStyle(OutboundButtonStyle(.primary))
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(OutboundSpacing.standard)
        }
        .connectionsToolbar()
        .navigationTitle(String(localized: "Show QR code", table: "SocialInvitationQR"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .top) {
            if showsCopied {
                Text(String(localized: "Invite link copied", table: "SocialInvitationQR"))
                    .padding().background(.regularMaterial, in: Capsule())
                    .accessibilityIdentifier("social.invite.qr.copied")
            }
        }
        .task { await load() }
        .task(id: showsCopied) {
            guard showsCopied else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            showsCopied = false
        }
    }

    @MainActor private func load() async {
        guard !isLoading, invitationURL == nil else { return }
        isLoading = true
        didFail = false
        let url = await loadInvitation()
        guard !Task.isCancelled else { isLoading = false; return }
        if let url { invitationURL = PlainstrideLinks.reviewableInvitation(url) }
        didFail = invitationURL == nil
        isLoading = false
        track(didFail ? "failed" : "opened")
    }

    private func track(_ result: String) {
        Task { await analyticsManager?.track(.init(.featureExposed, properties: [
            .feature: .string("social_invitation_qr_" + source), .result: .string(result)
        ])) }
    }
}

import Photos
import SwiftUI
import UIKit

struct ActivitySharePreview: View {
    enum Source: String {
        case activityDetail = "activity_detail"
        case postSave = "post_save"
    }

    let activity: SavedActivity
    let unitSystem: MeasurementUnitSystem
    let source: Source
    var indoorArea: SocialIndoorAreaDTO? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @AppStorage("activityShareCardStyle") private var preferredStyle: Style = .photo
    @State private var photo: UIImage?
    @State private var routes: ActivityShareRoute.Variants?
    @State private var indoorMap: UIImage?
    @State private var selectedStyle: Style?
    @State private var routeVisibility: ActivityShareRoute.Visibility = .full
    @State private var showsApproximateArea = false
    @State private var invitation = Invitation(url: PlainstrideLinks.appInvitation, qrCode: ActivityShareCardRenderer.invitationQRCode)
    @State private var avatarImage: UIImage?
    @State private var shareImage: ShareImage?
    @State private var isSaving = false
    @State private var toast: Toast?
    @State private var hasTrackedPreview = false

    private enum Style: String {
        case photo
        case route
        case stats
    }

    private struct ShareImage: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    private struct Toast: Identifiable {
        let id = UUID()
        let message: String
    }

    private struct Invitation {
        let url: URL
        let qrCode: UIImage?
    }

    private var fallbackStyle: Style { routes == nil ? .stats : .route }

    private var routeVisibilityTitle: String {
        String(localized: "activity.share.route_visibility", defaultValue: "Route Visibility")
    }

    private var hasNoTrimmedRoute: Bool {
        routeVisibility == .hideEndpoints && routes?.route(for: .hideEndpoints) == nil
    }

    private var noTrimmedRouteMessage: String {
        String(localized: "activity.share.no_trimmed_route", defaultValue: "No route remains after hiding the start and finish.")
    }

    private var artworkDescription: String {
        switch selectedStyle {
        case .none:
            String(localized: "activity.share.preparing", defaultValue: "Preparing activity to share")
        case .photo:
            String(localized: "activity.share.artwork_photo", defaultValue: "Activity photo")
        case .route where hasNoTrimmedRoute:
            noTrimmedRouteMessage
        case .route where routeVisibility == .hidden:
            String(localized: "activity.share.artwork_route_hidden", defaultValue: "Route hidden")
        case .route where routeVisibility == .hideEndpoints:
            String(localized: "activity.share.artwork_route", defaultValue: "Trimmed route schematic")
        case .route:
            String(localized: "activity.share.artwork_full_route", defaultValue: "Full route schematic")
        case .stats where showsApproximateArea:
            String(localized: "activity.share.artwork_area", defaultValue: "Approximate area map")
        case .stats:
            String(localized: "activity.share.artwork_stats", defaultValue: "Statistics card")
        }
    }

    private var card: ActivityShareCardView {
        ActivityShareCardView(
            activity: activity,
            unitSystem: unitSystem,
            photo: selectedStyle == .photo ? photo : nil,
            route: selectedStyle == .route ? routes?.route(for: routeVisibility) : nil,
            mapImage: selectedStyle == .stats && showsApproximateArea ? indoorMap : nil,
            avatarImage: avatarImage,
            qrCodeImage: invitation.qrCode,
            appLogoImage: ActivityShareCardRenderer.appLogoImage
        )
    }

    private var captionSummary: String {
        let distance = unitSystem.distanceString(meters: activity.distanceM)
        let time = activity.durationSecs.formatted()
        return String(localized: "activity.share.caption_summary", defaultValue: "\(activity.title) · \(distance) · \(time)")
    }

    var body: some View {
        // The button closures capture the same immutable card and link as this preview.
        let displayedCard = card
        let caption = captionSummary + "\n" + invitation.url.absoluteString
        NavigationStack {
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: OutboundSpacing.compact) {
                        if photo != nil { styleChoices }
                        preview(displayedCard, availableSize: geometry.size)
                        if selectedStyle == .route { routeVisibilityControl }
                        if selectedStyle == .stats, indoorMap != nil {
                            Toggle(isOn: $showsApproximateArea) {
                                Text(String(localized: "activity.share.show_area", defaultValue: "Show Approximate Area"))
                            }
                            .frame(minHeight: 44)
                            .onChange(of: showsApproximateArea) { _, shown in
                                trackAction(shown ? "approximate_area_shown" : "approximate_area_hidden")
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, OutboundSpacing.screen)
                    .padding(.vertical, OutboundSpacing.standard)
                }
            }
            .background(OutboundPalette.surface.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                actions(for: displayedCard, caption: caption)
                    .padding(.horizontal, OutboundSpacing.screen)
                    .padding(.vertical, OutboundSpacing.compact)
                    .background(.bar)
            }
            .overlay(alignment: .top) {
                if let toast {
                    Text(toast.message)
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, OutboundSpacing.standard)
                        .padding(.vertical, OutboundSpacing.compact)
                        .background(.regularMaterial, in: Capsule())
                        .shadow(radius: 8)
                        .padding(.top, OutboundSpacing.compact)
                        .padding(.horizontal, OutboundSpacing.screen)
                        .allowsHitTesting(false)
                }
            }
            .navigationTitle(String(localized: "activity.share.preview", defaultValue: "Share Preview"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(String(localized: "common.close", defaultValue: "Close")) { dismiss() }
                }
            }
            .sheet(item: $shareImage) { item in
                SystemShareSheet(activityItems: [item.image])
            }
            .task(id: toast?.id) {
                guard let toast else { return }
                do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
                if self.toast?.id == toast.id { self.toast = nil }
            }
        }
        .task { await prepareStyles() }
        .task {
            guard activity.indoor?.isIndoor == true, let indoorArea else { return }
            let image = await ActivityShareCardRenderer.loadIndoorArea(indoorArea)
            guard !Task.isCancelled else { return }
            indoorMap = image
        }
        .task {
            guard let url = await ActivityShareCardRenderer.loadReferralURL(), !Task.isCancelled else { return }
            if let code = ActivityShareCardRenderer.makeQRCode(for: url) {
                invitation = Invitation(url: url, qrCode: code)
            }
        }
        .task {
            let image = await ActivityShareCardRenderer.loadCurrentUserAvatar()
            guard !Task.isCancelled else { return }
            avatarImage = image
        }
    }

    private func prepareStyles() async {
        guard selectedStyle == nil else { return }
        let savedActivity = activity
        let computation = Task.detached(priority: .userInitiated) {
            ActivityShareRoute.Variants(coordinateSegments: savedActivity.routeCoordinateSegments)
        }
        async let localPhoto = ActivityShareCardRenderer.prepareLocalPhoto(for: savedActivity)
        let projection = await withTaskCancellationHandler {
            await computation.value
        } onCancel: {
            computation.cancel()
        }
        let prepared = await localPhoto
        guard !Task.isCancelled else { return }
        routes = projection
        photo = prepared.image
        selectedStyle = if prepared.image == nil {
            fallbackStyle
        } else if preferredStyle == fallbackStyle {
            fallbackStyle
        } else {
            .photo
        }
        trackPreview()

        guard !prepared.remaining.isEmpty else { return }
        let image = await ActivityShareCardRenderer.loadPhoto(from: prepared.remaining)
        guard !Task.isCancelled else { return }
        // A late photo adds a choice while the already visible style stays selected.
        photo = image
    }

    private var styleChoices: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: OutboundSpacing.compact) { styleButtons }
            VStack(spacing: OutboundSpacing.compact) { styleButtons }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var styleButtons: some View {
        styleButton(.photo, title: String(localized: "activity.share.style_photo", defaultValue: "Photo"))
        if routes != nil {
            styleButton(.route, title: String(localized: "activity.share.style_route", defaultValue: "Route"))
        } else {
            styleButton(.stats, title: String(localized: "activity.share.style_stats", defaultValue: "Stats"))
        }
    }

    private func styleButton(_ choice: Style, title: String) -> some View {
        Button {
            guard selectedStyle != choice else { return }
            selectedStyle = choice
            preferredStyle = choice
            trackAction("\(choice.rawValue)_selected")
        } label: {
            Text(title)
                .outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.choice(isSelected: selectedStyle == choice)))
        .accessibilityAddTraits(selectedStyle == choice ? .isSelected : [])
    }

    private var routeVisibilityControl: some View {
        VStack(spacing: OutboundSpacing.compact) {
            StableActionMenu(
                accessibilityLabel: routeVisibilityTitle,
                accessibilityValue: title(for: routeVisibility),
                accessibilityIdentifier: "ActivityShareRouteVisibility",
                preservesItemOrder: true,
                items: ActivityShareRoute.Visibility.allCases.map { visibility in
                    StableLaunchMenuItem(
                        id: visibility.rawValue,
                        title: title(for: visibility),
                        selected: routeVisibility == visibility
                    )
                },
                onAction: selectRouteVisibility
            ) {
                HStack(spacing: OutboundSpacing.compact) {
                    Text(title(for: routeVisibility))
                    Image(systemName: "chevron.up.chevron.down")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
                .outboundTapTarget()
            }
            .buttonStyle(OutboundButtonStyle(.secondary))

            if hasNoTrimmedRoute {
                Text(noTrimmedRouteMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func selectRouteVisibility(_ id: String) {
        guard let visibility = ActivityShareRoute.Visibility(rawValue: id), routeVisibility != visibility else { return }
        routeVisibility = visibility
        switch visibility {
        case .full: trackAction("route_shown")
        case .hideEndpoints: trackAction("route_endpoints_hidden")
        case .hidden: trackAction("route_hidden")
        }
    }

    private func title(for visibility: ActivityShareRoute.Visibility) -> String {
        switch visibility {
        case .full:
            String(localized: "activity.share.show_full_route", defaultValue: "Show Full Route")
        case .hideEndpoints:
            String(localized: "activity.share.hide_route_endpoints", defaultValue: "Hide Start and Finish")
        case .hidden:
            String(localized: "activity.share.hide_route", defaultValue: "Hide Route")
        }
    }

    private func preview(_ card: ActivityShareCardView, availableSize: CGSize) -> some View {
        let size = ActivityShareCardRenderer.cardSize
        let showsPrivacyControl = selectedStyle == .route || (selectedStyle == .stats && indoorMap != nil)
        let controlHeight: CGFloat = 24 + (photo != nil ? 64 : 0) + (showsPrivacyControl ? 52 : 0)
        let height = max(280, availableSize.height - controlHeight)
        let scale = max(0, min((availableSize.width - 2 * OutboundSpacing.screen) / size.width, height / size.height, 0.34))
        return card
            .frame(width: size.width, height: size.height)
            .dynamicTypeSize(.large)
            .scaleEffect(scale)
            .frame(width: size.width * scale, height: size.height * scale)
            .clipShape(.rect(cornerRadius: OutboundRadius.card))
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: captionSummary))
            .accessibilityValue(Text(verbatim: artworkDescription))
            .accessibilityAddTraits(.isImage)
            .accessibilityIdentifier("ActivityShareCardPreview")
    }

    private func actions(for card: ActivityShareCardView, caption: String) -> some View {
        VStack(spacing: OutboundSpacing.compact) {
            Button { share(card) } label: {
                Label(String(localized: "activity.share.more", defaultValue: "Share…"), systemImage: "square.and.arrow.up")
                    .opacity(selectedStyle == nil ? 0 : 1)
                    .overlay {
                        if selectedStyle == nil { ProgressView() }
                    }
                    .frame(maxWidth: .infinity)
                    .outboundTapTarget()
            }
            .buttonStyle(OutboundButtonStyle(.primary))
            .accessibilityLabel(selectedStyle == nil
                                ? String(localized: "activity.share.preparing", defaultValue: "Preparing activity to share")
                                : String(localized: "activity.share.more", defaultValue: "Share…"))

            ViewThatFits(in: .horizontal) {
                HStack(spacing: OutboundSpacing.compact) { fallbackButtons(for: card, caption: caption) }
                VStack(spacing: OutboundSpacing.compact) { fallbackButtons(for: card, caption: caption) }
            }

            Text(String(localized: "activity.share.wechat_help", defaultValue: "Choose WeChat if it appears in Share. For Moments, save the image."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(selectedStyle == nil)
    }

    @ViewBuilder
    private func fallbackButtons(for card: ActivityShareCardView, caption: String) -> some View {
        Button { saveImage(card) } label: {
            Text(isSaving
                 ? String(localized: "activity.share.saving", defaultValue: "Saving…")
                 : String(localized: "activity.share.save_image", defaultValue: "Save Image"))
                .outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.secondary))
        .disabled(isSaving)

        Button { copyCaption(caption) } label: {
            Text(String(localized: "activity.share.copy_caption", defaultValue: "Copy Caption"))
                .outboundTapTarget()
        }
        .buttonStyle(OutboundButtonStyle(.secondary))
    }

    private func share(_ card: ActivityShareCardView) {
        guard let image = exportImage(card) else { return }
        trackAction("share_sheet_opened")
        shareImage = ShareImage(image: image)
    }

    private func saveImage(_ card: ActivityShareCardView) {
        guard !isSaving, let image = exportImage(card) else { return }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                showToast(String(localized: "activity.share.saved", defaultValue: "Saved to Photos"))
                trackAction("saved_to_photos")
            } catch {
                ActivityShareCardRenderer.logFailure("Save share card to Photos", error: error)
                showToast(String(localized: "activity.share.save_failed", defaultValue: "Couldn’t save image"))
                trackAction("save_failed")
            }
        }
    }

    private func copyCaption(_ caption: String) {
        UIPasteboard.general.string = caption
        showToast(String(localized: "activity.share.caption_copied", defaultValue: "Caption copied"))
        trackAction("caption_copied")
    }

    private func exportImage(_ card: ActivityShareCardView) -> UIImage? {
        guard selectedStyle != nil else { return nil }
        do {
            return try ActivityShareCardRenderer.renderImage(card)
        } catch {
            ActivityShareCardRenderer.logFailure("Render share card", error: error)
            showToast(String(localized: "activity.post_save.share_failed", defaultValue: "Couldn’t prepare activity to share. Try again."))
            trackAction("prepare_failed")
            return nil
        }
    }

    private func showToast(_ message: String) {
        toast = Toast(message: message)
        AccessibilityNotification.Announcement(message).post()
    }

    private func trackPreview() {
        guard !hasTrackedPreview else { return }
        hasTrackedPreview = true
        track(.init(.activitySharePreviewed, properties: [.sourceType: .string(source.rawValue)]))
    }

    private func trackAction(_ result: String) {
        track(.init(.activityShareAction, properties: [
            .sourceType: .string(source.rawValue),
            .result: .string(result),
        ]))
    }

    private func track(_ event: ProductAnalyticsEvent) {
        guard let analyticsManager else { return }
        Task { await analyticsManager.track(event) }
    }
}

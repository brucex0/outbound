import AVFoundation
import SwiftUI
import UIKit
import Vision
import VisionKit

struct SocialConnectionQRCodeView: View {
    var body: some View {
        InvitationCodeView(entrySource: "connections")
    }
}

struct SocialConnectionQRScannerView: View {
    var onGroupInvite: ((String) -> Void)? = nil
    private enum CameraState {
        case requesting
        case ready
        case denied
        case unavailable
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.analyticsManager) private var analyticsManager
    @EnvironmentObject private var socialStore: TogetherStore
    @State private var cameraState: CameraState = .requesting
    @State private var isProcessing = false
    @State private var scannerMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                switch cameraState {
                case .requesting:
                    ProgressView()
                        .tint(.white)
                case .ready:
                    ConnectionCodeScanner(isScanning: !isProcessing, onPayload: handlePayload)
                        .ignoresSafeArea()
                    scannerOverlay
                case .denied:
                    unavailableView(
                        title: String(localized: "Camera access needed", table: "ConnectionQRCode"),
                        description: onGroupInvite == nil ? String(localized: "Allow camera access in Settings to scan a Plainstride connection code.", table: "ConnectionQRCode") : String(localized: "run_together.camera_permission", defaultValue: "Allow camera access in Settings to scan a run invitation."),
                        showsSettingsButton: true
                    )
                case .unavailable:
                    unavailableView(
                        title: String(localized: "Scanner unavailable", table: "ConnectionQRCode"),
                        description: onGroupInvite == nil ? String(localized: "This device can’t scan connection codes.", table: "ConnectionQRCode") : String(localized: "run_together.scanner_unavailable", defaultValue: "This device can’t scan codes. Paste an invite link instead."),
                        showsSettingsButton: false
                    )
                }
            }
            .connectionsToolbar()
            .navigationTitle(String(localized: "Scan QR Code", table: "ConnectionQRCode"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.black.opacity(0.72), for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Close")) { dismiss() }
                }
            }
        }
        .task { await prepareCamera() }
        .task(id: scannerMessage) {
            guard scannerMessage != nil else { return }
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            scannerMessage = nil
        }
    }

    private var scannerOverlay: some View {
        VStack(spacing: 0) {
            Text(onGroupInvite == nil ? String(localized: "Scan a friend’s Plainstride QR code.", table: "ConnectionQRCode") : String(localized: "run_together.scan_help_camera", defaultValue: "Scan a Plainstride run invitation."))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.black.opacity(0.68), in: Capsule())
                .padding(.top, 28)

            Spacer()

            if isProcessing {
                ProgressView(String(localized: "Sending connection request…", table: "ConnectionQRCode"))
                    .tint(.white)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.black.opacity(0.72), in: Capsule())
            } else if let scannerMessage {
                Label(scannerMessage, systemImage: "exclamationmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.black.opacity(0.72), in: Capsule())
            }
        }
        .padding(OutboundSpacing.screen)
    }

    @ViewBuilder
    private func unavailableView(title: String, description: String, showsSettingsButton: Bool) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: "camera.viewfinder")
                .foregroundStyle(.white)
        } description: {
            Text(description)
                .foregroundStyle(.white.opacity(0.75))
        } actions: {
            if showsSettingsButton {
                Button(String(localized: "Open Settings", table: "ConnectionQRCode")) {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(OutboundButtonStyle(.primary))
            }
        }
    }

    private func prepareCamera() async {
        await analyticsManager?.track(.init(.featureExposed, properties: [
            .feature: .string(onGroupInvite == nil ? "connection_qr_scanner" : "run_together_scanner")
        ]))

        guard DataScannerViewController.isSupported,
              DataScannerViewController.isAvailable else {
            cameraState = .unavailable
            return
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraState = .ready
        case .notDetermined:
            cameraState = await AVCaptureDevice.requestAccess(for: .video) ? .ready : .denied
        case .denied, .restricted:
            cameraState = .denied
        @unknown default:
            cameraState = .unavailable
        }
    }

    private func handlePayload(_ payload: String) {
        guard !isProcessing else { return }
        if let onGroupInvite {
            guard let url = URL(string: payload), PlainstrideLinks.activityEventToken(from: url) != nil else {
                scannerMessage = String(localized: "run_together.invalid_code", defaultValue: "This isn’t a Plainstride run invitation.")
                return
            }
            isProcessing = true
            onGroupInvite(payload)
            return
        }
        guard let url = URL(string: payload),
              let code = PlainstrideLinks.personalInvitationCode(from: url) else {
            scannerMessage = String(localized: "Not a Plainstride connection code", table: "ConnectionQRCode")
            return
        }

        isProcessing = true
        Task {
            let outcome = await socialStore.consumeConnectionLink(code: code)
            await analyticsManager?.track(.init(.connectionQRCodeRequestResult, properties: [
                .result: .string(outcome.analyticsResult)
            ]))
            if outcome.shouldClearPendingURL {
                dismiss()
            } else {
                isProcessing = false
            }
        }
    }
}

private struct ConnectionCodeScanner: UIViewControllerRepresentable {
    let isScanning: Bool
    let onPayload: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPayload: onPayload)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isPinchToZoomEnabled: true,
            isGuidanceEnabled: true,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        context.coordinator.onPayload = onPayload
        if isScanning, !controller.isScanning {
            try? controller.startScanning()
        } else if !isScanning, controller.isScanning {
            controller.stopScanning()
        }
    }

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onPayload: (String) -> Void

        init(onPayload: @escaping (String) -> Void) {
            self.onPayload = onPayload
        }

        func dataScanner(
            _ dataScanner: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            guard case let .barcode(barcode) = addedItems.first,
                  let payload = barcode.payloadStringValue else { return }
            onPayload(payload)
        }
    }
}

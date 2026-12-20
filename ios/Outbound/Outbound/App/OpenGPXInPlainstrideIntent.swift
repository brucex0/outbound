import AppIntents
import Foundation

struct OpenGPXInPlainstrideIntent: AppIntent {
    static let title: LocalizedStringResource = "Open GPX in Plainstride"
    static let description = IntentDescription("Open a shared GPX file in Plainstride to preview the route.")
    static let openAppWhenRun = true // Foreground execution on iOS 18.

    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .foreground(.immediate)

    @available(iOS 27.0, *)
    static let allowedExecutionTargets: ExecutionTargets = .main

    // Shortcuts can hand us a generic Files input. Validate its name and GPX bytes in the inbox pipeline.
    @Parameter(title: "GPX File")
    var file: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$file) in Plainstride")
    }

    func perform() async throws -> some IntentResult {
        do {
            try await GPXShareImportCoordinator.shared.openShortcut(file)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let failure = GPXShortcutFailure(cause: error as? GPXShareError)
            if #available(iOS 27.0, *) { throw AppIntentError(wrapping: failure) }
            throw failure
        }
        return .result()
    }
}

private nonisolated struct GPXShortcutFailure: LocalizedError, CustomLocalizedStringResourceConvertible {
    let cause: GPXShareError?

    var localizedStringResource: LocalizedStringResource {
        switch cause {
        case .unsupported:
            "Choose a GPX route file."
        case .invalid:
            "This file does not contain a valid route."
        case .tooLarge:
            "Choose a GPX file no larger than 12 MiB with at most 50,000 route points."
        case .inboxFull:
            .init("gpx.share.pending", defaultValue: "Open the previous route, then share this file again.")
        case .accountChanged, .inboxUnavailable, nil:
            .init("gpx.share.failed", defaultValue: "Couldn’t import this GPX route. Share the file again.")
        }
    }

    var errorDescription: String? { String(localized: localizedStringResource) }
}

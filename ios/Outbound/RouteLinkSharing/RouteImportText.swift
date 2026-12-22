import Foundation

enum RouteImportText {
    static var importRoute: String { String(localized: "import_route", defaultValue: "Import", table: "RouteImport") }
    static var link: String { String(localized: "link", defaultValue: "Google Maps or Apple Maps link", table: "RouteImport") }
    static var importInstructions: String {
        String(localized: "import_instructions", defaultValue: "Copy a directions or place link from Google Maps or Apple Maps, then paste it here.", table: "RouteImport")
    }
    static var chooseFile: String { String(localized: "choose_file", defaultValue: "Choose GPX or GeoJSON file", table: "RouteImport") }
    static var aiPromptHelp: String {
        String(localized: "ai_prompt_help", defaultValue: "Paste the prompt into your AI tool and fill in the brackets. Save the GPX to Files, then import it here.", table: "RouteImport")
    }
    static var copyPrompt: String { String(localized: "copy_prompt", defaultValue: "Copy AI prompt", table: "RouteImport") }
    static var promptCopied: String { String(localized: "prompt_copied", defaultValue: "Prompt copied", table: "RouteImport") }
    static var aiPrompt: String {
        String(localized: "ai_prompt", defaultValue: "Plan a [distance] running loop from [start location] along mapped paths. If you can verify the route on a map, give me a downloadable GPX track. Otherwise, suggest stops I can check in a map app.", table: "RouteImport")
    }
    static var editLink: String { String(localized: "edit_link", defaultValue: "Edit link", table: "RouteImport") }
    static var preview: String { String(localized: "preview", defaultValue: "Preview", table: "RouteImport") }
    static var badLink: String { String(localized: "bad_link", defaultValue: "Choose a Google Maps or Apple Maps directions or place link.", table: "RouteImport") }
    static var loadingLink: String { String(localized: "loading_link", defaultValue: "Reading map link…", table: "RouteImport") }
    static var loadingSharedLink: String { String(localized: "share_loading_link", defaultValue: "Reading map link…", table: "RouteImport") }
    static var unsupportedShare: String { String(localized: "share_unsupported_link", defaultValue: "Share a directions or place link from Apple Maps or Google Maps.", table: "RouteImport") }
    static var loadingFile: String { String(localized: "loading_file", defaultValue: "Reading route file…", table: "RouteImport") }
    static var unavailable: String { String(localized: "unavailable", defaultValue: "Route preview unavailable", table: "RouteImport") }
    static var rebuilt: String { String(localized: "rebuilt", defaultValue: "Rebuilt from your Google Maps stops. The path may differ from Google’s route.", table: "RouteImport") }
    static func rebuilt(for provider: MapsShareProvider) -> String {
        if provider == .appleMaps {
            return String(localized: "apple_rebuilt", defaultValue: "Rebuilt from your Apple Maps stops. The path may differ from the shared route.", table: "RouteImport")
        }
        return rebuilt
    }

    static var driving: String { String(localized: "driving", defaultValue: "This driving route was rebuilt for walking.", table: "RouteImport") }
    static var rebuilding: String { String(localized: "rebuilding", defaultValue: "Rebuilding route…", table: "RouteImport") }
    static var retry: String { String(localized: "Retry") }
    static var close: String { String(localized: "Close") }
    static var done: String { String(localized: "Done") }
    static var track: String { String(localized: "track", defaultValue: "Track", table: "RouteImport") }
    static var stops: String { String(localized: "stops", defaultValue: "Stops", table: "RouteImport") }
    static var editStop: String { String(localized: "edit_stop", defaultValue: "Edit stop", table: "RouteImport") }
    static var stopOptions: String { String(localized: "stop_options", defaultValue: "Stop options", table: "RouteImport") }
    static var moveUp: String { String(localized: "move_up", defaultValue: "Move up", table: "RouteImport") }
    static var moveDown: String { String(localized: "move_down", defaultValue: "Move down", table: "RouteImport") }
    static var remove: String { String(localized: "Remove") }
    static var saved: String { String(localized: "saved", defaultValue: "Saved to My Routes", table: "RouteImport") }
    static var export: String { String(localized: "export", defaultValue: "Export GPX", table: "RouteImport") }
    static var guidanceGap: String { String(localized: "guidance_gap", defaultValue: "This route has gaps between segments, so route guidance is unavailable.", table: "RouteImport") }
    static var exportFailed: String { String(localized: "export_failed", defaultValue: "This route couldn’t be exported. Try again.", table: "RouteImport") }
    static func stop(_ number: Int) -> String {
        String(format: String(localized: "numbered_stop", defaultValue: "Stop %d", table: "RouteImport"), number)
    }

    static func shareError(for error: Error, provider: MapsShareProvider) -> String {
        guard provider == .appleMaps, let routeError = error as? GoogleMapsRouteError else { return googleError(for: error) }
        switch routeError {
        case .invalidLink, .unsupportedLink:
            return String(localized: "apple_bad_link", defaultValue: "Choose an Apple Maps directions or place link.", table: "RouteImport")
        case .redirectFailed:
            return String(localized: "apple_redirect_failed", defaultValue: "This short link couldn’t be opened. Try sharing it again from Apple Maps.", table: "RouteImport")
        case .unsupportedTransit:
            return String(localized: "apple_transit", defaultValue: "Public transit routes can’t be imported. Switch to walking or cycling in Apple Maps.", table: "RouteImport")
        case .tooManyStops:
            return String(localized: "apple_too_many_stops", defaultValue: "This link has too many stops. Remove some stops in Apple Maps and share it again.", table: "RouteImport")
        default:
            return googleError(for: error)
        }
    }

    static func googleError(for error: Error) -> String {
        switch error as? GoogleMapsRouteError {
        case .invalidLink, .unsupportedLink:
            RouteImportText.badLink
        case .redirectFailed:
            String(localized: "redirect_failed", defaultValue: "This short link couldn’t be opened. Try sharing the route again from Google Maps.", table: "RouteImport")
        case .unsupportedTransit:
            String(localized: "transit", defaultValue: "Public transit routes can’t be imported. Switch to walking or cycling in Google Maps.", table: "RouteImport")
        case .unsupportedTravelMode:
            String(localized: "unsupported_mode", defaultValue: "This travel mode isn’t supported. Share a walking, cycling, or driving route.", table: "RouteImport")
        case .tooManyStops:
            String(localized: "too_many_stops", defaultValue: "This link has too many stops. Remove some stops in Google Maps and share it again.", table: "RouteImport")
        case .offline:
            String(localized: "offline", defaultValue: "Connect to the internet to rebuild this route, then try again.", table: "RouteImport")
        case .rateLimited:
            String(localized: "rate_limited", defaultValue: "Directions are temporarily limited. Wait a minute, then try again.", table: "RouteImport")
        default:
            String(localized: "route_unavailable", defaultValue: "A route could not be built between these stops. Check the stops and try again.", table: "RouteImport")
        }
    }
    nonisolated static var untitled: String { String(localized: "untitled", defaultValue: "Imported route", table: "RouteImport") }
}

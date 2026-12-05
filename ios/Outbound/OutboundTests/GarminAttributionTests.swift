import Foundation
import Testing
@testable import Outbound

struct GarminAttributionTests {
    @Test func providerDeviceNamesHaveOneGarminPrefixAndUnknownFallback() {
        func source(_ name: String?, kind: ActivitySourceMetadata.Kind = .garmin) -> ActivitySourceMetadata {
            .init(kind: kind, displayName: "Garmin Connect", deviceName: name, externalID: nil, importedAt: nil)
        }
        #expect(source("Forerunner 910XT").garminDataAttribution == "Garmin Forerunner 910XT")
        #expect(source(" Garmin fenix 8 ").garminDataAttribution == "Garmin fenix 8")
        for name in [nil, "", "  ", "unknown", "UNKNOWN", "Garmin", "n/a", "bad\nname"] {
            #expect(source(name).garminDataAttribution == "Garmin")
        }
        #expect(source("Forerunner", kind: .outbound).garminDataAttribution == nil)
        #expect(source("Garmin Connect", kind: .garminViaHealth).garminDataAttribution == nil)
    }
}

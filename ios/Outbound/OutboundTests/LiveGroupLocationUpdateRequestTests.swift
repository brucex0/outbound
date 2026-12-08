import Foundation
import Testing
@testable import Outbound

struct LiveGroupLocationUpdateRequestTests {
    @Test func consentGenerationPreservesEveryServerMillisecond() throws {
        // Exercise the production encoder's strategy: synthesized Date encoding
        // previously truncated the exact server consent generation to seconds.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        for millisecond in 0..<1000 {
            let timestamp = String(format: "2026-12-07T12:34:56.%03dZ", millisecond)
            let joinedAt = try #require(LiveLocationTimestamp.date(from: timestamp))
            let request = request(sharingStartedAt: joinedAt, recordedAt: joinedAt)
            let json = try #require(JSONSerialization.jsonObject(with: encoder.encode(request)) as? [String: Any])
            #expect(json["sharingStartedAt"] as? String == timestamp)
            #expect(json["recordedAt"] as? String == timestamp)
        }
    }

    @Test func measurementPrecisionAndOptionalPayloadRemainIndependent() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let joinedAt = try #require(LiveLocationTimestamp.date(from: "2026-12-07T12:34:56.123Z"))
        let measuredAt = try #require(LiveLocationTimestamp.date(from: "2026-12-07T12:35:10.987Z"))
        let json = try #require(JSONSerialization.jsonObject(with: encoder.encode(request(sharingStartedAt: joinedAt, recordedAt: measuredAt))) as? [String: Any])
        #expect(json["sharingStartedAt"] as? String == "2026-12-07T12:34:56.123Z")
        #expect(json["recordedAt"] as? String == "2026-12-07T12:35:10.987Z")
        #expect(json["latitude"] as? Double == 47.6)
        #expect(json["longitude"] as? Double == -122.3)
        #expect(json["elapsedSeconds"] as? Int == 30)
        #expect(json["distanceM"] as? Double == 80)
        #expect(json["altitudeM"] == nil && json["accuracyM"] == nil && json["paceSecondsPerKM"] == nil)
        let withoutGeneration = try #require(JSONSerialization.jsonObject(with: encoder.encode(request(sharingStartedAt: nil, recordedAt: measuredAt))) as? [String: Any])
        #expect(withoutGeneration["sharingStartedAt"] == nil)
        #expect(withoutGeneration["recordedAt"] as? String == "2026-12-07T12:35:10.987Z")
    }

    private func request(sharingStartedAt: Date?, recordedAt: Date) -> LiveGroupLocationUpdateRequest {
        LiveGroupLocationUpdateRequest(sharingStartedAt: sharingStartedAt, recordedAt: recordedAt,
                                      latitude: 47.6, longitude: -122.3, altitudeM: nil, accuracyM: nil,
                                      elapsedSeconds: 30, distanceM: 80, paceSecondsPerKM: nil)
    }
}

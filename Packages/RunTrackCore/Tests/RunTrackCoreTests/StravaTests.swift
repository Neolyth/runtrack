import XCTest
@testable import RunTrackCore

final class StravaTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_796_688_000) // 2026-12-08T00:00:00Z

    func testGPXContainsPointsTimesAndHeartRate() {
        let points = [
            TrackPoint(timestamp: t0, latitude: 50.1, longitude: 8.6, altitude: 112.34),
            TrackPoint(timestamp: t0.addingTimeInterval(5), latitude: 50.10001, longitude: 8.60002, altitude: 113),
            TrackPoint(timestamp: t0.addingTimeInterval(60), latitude: 50.2, longitude: 8.7, altitude: 114),
        ]
        let heart = [
            HeartRateSample(timestamp: t0.addingTimeInterval(-2), beatsPerMinute: 120.4),
            HeartRateSample(timestamp: t0.addingTimeInterval(4), beatsPerMinute: 131.6),
        ]
        let gpx = GPXWriter.document(name: "Run <1> & more", points: points, heartRates: heart)

        XCTAssertTrue(gpx.hasPrefix("<?xml version=\"1.0\""))
        XCTAssertTrue(gpx.contains("<name>Run &lt;1&gt; &amp; more</name>"))
        XCTAssertTrue(gpx.contains("<trkpt lat=\"50.100000\" lon=\"8.600000\"><ele>112.3</ele><time>2026-12-08T00:00:00Z</time><extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>120</gpxtpx:hr>"))
        XCTAssertTrue(gpx.contains("<time>2026-12-08T00:00:05Z</time><extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>132</gpxtpx:hr>"))
        // The last reading is 56 s old by the third point: too stale to attach.
        XCTAssertTrue(gpx.contains("<ele>114.0</ele><time>2026-12-08T00:01:00Z</time></trkpt>"))
        XCTAssertEqual(gpx.components(separatedBy: "<trkpt").count - 1, 3)
        XCTAssertTrue(gpx.hasSuffix("</gpx>\n"))
    }

    func testGPXWithoutHeartRate() {
        let gpx = GPXWriter.document(name: "Run", points: [TrackPoint(timestamp: t0, latitude: 1, longitude: 2)])
        XCTAssertFalse(gpx.contains("gpxtpx:hr"))
    }

    func testTokenDecodingAndRefresh() throws {
        let json = Data(#"{"token_type":"Bearer","expires_at":1796700000,"expires_in":21600,"refresh_token":"r1","access_token":"a1","athlete":{"id":1}}"#.utf8)
        let token = try StravaToken.decode(tokenResponse: json)
        XCTAssertEqual(token, StravaToken(accessToken: "a1", refreshToken: "r1", expiresAt: Date(timeIntervalSince1970: 1_796_700_000)))
        XCTAssertFalse(token.needsRefresh(at: Date(timeIntervalSince1970: 1_796_690_000)))
        XCTAssertTrue(token.needsRefresh(at: Date(timeIntervalSince1970: 1_796_699_800)))
        XCTAssertTrue(token.needsRefresh(at: Date(timeIntervalSince1970: 1_796_800_000)))
    }

    func testCredentials() {
        XCTAssertTrue(StravaCredentials(clientID: " 12345\n", clientSecret: "abc").isUsable)
        XCTAssertEqual(StravaCredentials(clientID: " 12345\n", clientSecret: "abc").clientID, "12345")
        XCTAssertFalse(StravaCredentials(clientID: "", clientSecret: "abc").isUsable)
        XCTAssertFalse(StravaCredentials(clientID: "$(STRAVA_CLIENT_ID)", clientSecret: "$(STRAVA_CLIENT_SECRET)").isUsable)
    }

    func testAuthorizationURL() throws {
        let url = try XCTUnwrap(StravaAPI.authorizationURL(clientID: "12345"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(url.host, "www.strava.com")
        XCTAssertEqual(url.path, "/oauth/mobile/authorize")
        XCTAssertEqual(items.first { $0.name == "client_id" }?.value, "12345")
        XCTAssertEqual(items.first { $0.name == "redirect_uri" }?.value, "runtrack://localhost/strava")
        XCTAssertEqual(items.first { $0.name == "scope" }?.value, "activity:write")
    }

    func testCallbackParsing() throws {
        let ok = URL(string: "runtrack://localhost/strava?state=&code=abc123&scope=read,activity:write")!
        XCTAssertEqual(try StravaAPI.authorizationCode(fromCallback: ok), "abc123")

        let denied = URL(string: "runtrack://localhost/strava?error=access_denied")!
        XCTAssertThrowsError(try StravaAPI.authorizationCode(fromCallback: denied)) { XCTAssertEqual($0 as? StravaAPI.CallbackError, .denied) }

        let readOnly = URL(string: "runtrack://localhost/strava?code=abc&scope=read")!
        XCTAssertThrowsError(try StravaAPI.authorizationCode(fromCallback: readOnly)) { XCTAssertEqual($0 as? StravaAPI.CallbackError, .missingWritePermission) }

        let empty = URL(string: "runtrack://localhost/strava")!
        XCTAssertThrowsError(try StravaAPI.authorizationCode(fromCallback: empty)) { XCTAssertEqual($0 as? StravaAPI.CallbackError, .malformed) }
    }

    func testFormBodyEncodesValues() {
        let body = StravaAPI.formBody([("client_id", "1"), ("code", "a b&c=d")])
        XCTAssertEqual(String(decoding: body, as: UTF8.self), "client_id=1&code=a%20b%26c%3Dd")
    }

    func testMultipartBody() {
        var form = MultipartForm(boundary: "B")
        form.addField(name: "data_type", value: "gpx")
        form.addFile(name: "file", filename: "run.gpx", mimeType: "application/gpx+xml", data: Data("<gpx/>".utf8))
        let expected = "--B\r\nContent-Disposition: form-data; name=\"data_type\"\r\n\r\ngpx\r\n"
            + "--B\r\nContent-Disposition: form-data; name=\"file\"; filename=\"run.gpx\"\r\nContent-Type: application/gpx+xml\r\n\r\n<gpx/>\r\n"
            + "--B--\r\n"
        XCTAssertEqual(String(decoding: form.data, as: UTF8.self), expected)
        XCTAssertEqual(form.contentType, "multipart/form-data; boundary=B")
    }
}

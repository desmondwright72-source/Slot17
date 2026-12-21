import XCTest

/// The same cases as the Android core's SupportTest, so both phones read the car computer alike.
final class SupportTests: XCTestCase {
    func testTheCarComputersDrivesAndProgressDecode() throws {
        let json = """
        {"boot":"b","seq":1,"server_mono_s":1,"state":{"snapshot_age_s":0,
         "detector":{"state":"running"},"channels":[],"matches":[],
         "drives":[{"session":"20261119-171847-301483Z_watch_382.5MHz","start":"2026-11-20T18:40:00+00:00",
         "minutes":72.4,"matches":37,"faults":2,"mb":8.1,"recordings":3}],
         "support":{"state":"uploading","sent":3100000,"total":8400000}}}
        """
        let m = try JSONDecoder().decode(ServerMessage.self, from: Data(json.utf8))
        let d = try XCTUnwrap(m.state?.drives?.first)
        XCTAssertEqual(SupportWords.drive(d, zone: TimeZone(identifier: "Europe/Amsterdam")!), "20 Nov 19:40, 72 min, 37 matches, 2 faults")
        XCTAssertEqual(SupportWords.progress(m.state?.support), "Uploading 3.1 MB of 8.4 MB…")
        XCTAssertNil(SupportWords.progress(nil))
    }

    func testTheServersListing() throws {
        let json = """
        {"packages":[{"name":"support-20261122-120000Z-aaaaaaaa.zip","size":812345,"age_s":12.5,"choice":"quick",
         "phone":["phone/app-log.txt"],"team_code":"S17-7K3Q9X"}]}
        """
        let p = try XCTUnwrap(try JSONDecoder().decode(SupportListing.self, from: Data(json.utf8)).packages.first)
        XCTAssertEqual(p.teamCode, "S17-7K3Q9X")
        XCTAssertEqual(SupportWords.size(p.size), "813 KB")
        XCTAssertEqual(SupportWords.choice(p.choice), "Quick check")
        XCTAssertFalse(p.withPlaces)
    }

    func testStraightToTheTeam() throws {
        let json = """
        {"code":"S17-7K3Q9X","upload_token":"u-token-1234567890123","delete_token":"d-token-1234567890123",
         "expires_utc":"2027-01-20T10:00:00Z","max_bytes":10000000000,"piece_bytes":8388608}
        """
        let r = try JSONDecoder().decode(TeamReservation.self, from: Data(json.utf8))
        var t = TeamTicket(r, at: Date(timeIntervalSince1970: 1_797_840_000), choice: "everything", places: false)
        XCTAssertEqual(SupportWords.ticket(t), "Waiting for the car computer to send it")
        t.apply(TeamStatus(state: "uploading", size: 2_500_000_000, total: 7_000_000_000, problem: nil))
        XCTAssertEqual(SupportWords.ticket(t), "Arriving: 2.50 GB of 7.00 GB (35 %)")
        XCTAssertFalse(t.finished)
        t.apply(TeamStatus(state: "done", size: 7_000_000_000, total: 7_000_000_000, problem: nil))
        XCTAssertEqual(SupportWords.ticket(t, zone: TimeZone(identifier: "Europe/Amsterdam")!),
                       "With the Slot17 team, 7.00 GB. Deleted on 20 Jan")
        XCTAssertTrue(t.finished)
        XCTAssertFalse(t.expired(now: Date(timeIntervalSince1970: 1_797_840_000)))
        XCTAssertTrue(t.expired(now: Date(timeIntervalSince1970: 1_801_000_000)))
        let saved = try JSONDecoder().decode(TeamTicket.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(saved, t)
        let progress = SupportProgress(state: "uploading", sent: 8_388_608, total: 3_000_000_000, to: "team", code: "S17-7K3Q9X")
        XCTAssertEqual(SupportWords.progress(progress), "Sending to the Slot17 team 8.4 MB of 3.00 GB…")
        XCTAssertEqual(SupportWords.progress(SupportProgress(state: "checking", to: "team")), "The Slot17 team's inbox is checking it…")
        XCTAssertEqual(SupportWords.teamMaxBytes, 10_000_000_000)
    }

    func testTheWindow() {
        XCTAssertEqual(SupportWords.window(" ", ""), .success(nil))
        XCTAssertEqual(SupportWords.window("30", "50"), .success([30, 50]))
        for (a, b) in [("50", "30"), ("x", "5"), ("0", "2000"), ("-1", "5")] {
            XCTAssertEqual(SupportWords.window(a, b), .failure(.invalid), "\(a)-\(b)")
        }
    }
}

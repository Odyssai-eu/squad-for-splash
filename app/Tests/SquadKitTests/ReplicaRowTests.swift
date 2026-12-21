@testable import SquadKit
import XCTest

final class ReplicaRowTests: XCTestCase {
    override func setUp() {
        Copy.setLanguage(.fr)
    }

    func testUnreachableIsAnError() {
        let row = ReplicaRow(ReplicaInfo(name: "r1", status: "unreachable", splashPhase: "ready", model: "m"))
        XCTAssertEqual(row.tone, .error)
        XCTAssertEqual(row.statusText, Copy.replicaUnreachable)
        XCTAssertEqual(row.detailText, "m")
    }

    func testReadyOnTheRecipeIsOk() {
        let row = ReplicaRow(ReplicaInfo(name: "r1", splashPhase: "ready", model: "m", recipeOk: true))
        XCTAssertEqual(row.tone, .ok)
        XCTAssertEqual(row.statusText, Copy.ready)
    }

    func testReadyOnAnotherRecipeIsInProgress() {
        let row = ReplicaRow(ReplicaInfo(name: "r1", splashPhase: "ready", recipeOk: false))
        XCTAssertEqual(row.tone, .progress)
    }

    func testDownloadingAndStopped() {
        XCTAssertEqual(ReplicaRow(ReplicaInfo(name: "r", splashPhase: "downloading")).statusText, Copy.splashDownloading)
        XCTAssertEqual(ReplicaRow(ReplicaInfo(name: "r", splashPhase: "absent")).tone, .warning)
    }

    func testErrorCarriesTheMessage() {
        let row = ReplicaRow(ReplicaInfo(name: "r", splashPhase: "error", error: "boom"))
        XCTAssertEqual(row.tone, .error)
        XCTAssertEqual(row.statusText, Copy.errorWith("boom"))
    }
}

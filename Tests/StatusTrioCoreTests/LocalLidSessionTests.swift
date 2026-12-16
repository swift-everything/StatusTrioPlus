import Foundation
import XCTest
@testable import StatusTrioCore

@MainActor
final class LocalLidSessionTests: XCTestCase {
    private final class Marker: SleepOwnershipStoring {
        var ownsDisableSleep = false
    }

    func testCancelDoesNotClaimSleepOrRetry() async throws {
        let marker = Marker()
        let request = expectation(description: "one user prompt")
        request.assertForOverFulfill = true
        let session = LocalLidSession(authorize: { _ in
            request.fulfill()
            throw LocalLidSession.Failure.cancelled
        }, read: { false })
        let controller = SleepControlController(localSession: session, ownership: marker)
        XCTAssertTrue(controller.canEnableLidSleep)
        controller.setLidSleep(true)
        await fulfillment(of: [request], timeout: 3)
        await controller.shutdown()
        XCTAssertFalse(marker.ownsDisableSleep)
        XCTAssertFalse(session.hasToken)
        XCTAssertFalse(controller.isPreventingLidSleep)
        XCTAssertNil(controller.lastError)
    }

    func testExternalSleepSettingIsNeverTakenOver() async throws {
        let marker = Marker()
        let session = LocalLidSession(authorize: { _ in XCTFail("No authorization expected") }, read: { true })
        let controller = SleepControlController(localSession: session, ownership: marker)
        controller.lidAssertionOwnerProvider = { [] }
        controller.setLidSleep(true)
        for _ in 0..<100 where controller.isApplyingLidSleep {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(controller.lidSleepExternalState, .managedExternally)
        XCTAssertFalse(marker.ownsDisableSleep)
        XCTAssertFalse(session.hasToken)
        await controller.shutdown()
    }

    func testLowBatteryBlocksNewSessionWithoutAnAuthorizationRequest() {
        let session = LocalLidSession(authorize: { _ in XCTFail("Unsolicited prompt") }, read: { false })
        let controller = SleepControlController(localSession: session, ownership: Marker())
        controller.updatePowerState(battery: BatteryStatus(
            rawPercentage: 10, isPresent: true, isCharging: false, isLowPowerMode: false, isConnectedToPower: false
        ))
        XCTAssertEqual(controller.lidUnavailableReason, .requiresPower)
        controller.setLidSleep(true)
        XCTAssertFalse(controller.isApplyingLidSleep)
    }

    func testWatcherResetsTheOnlySettingItChanges() {
        let command = LocalLidSession.command(pid: 12345)
        XCTAssertTrue(command.contains("/bin/kill -0 12345"))
        XCTAssertTrue(command.contains("/usr/bin/caffeinate -i -w 12345; exit 0"))
        XCTAssertTrue(command.contains("trap '/usr/bin/pmset -a disablesleep 0' EXIT;"))
        XCTAssertTrue(command.contains("/usr/bin/pmset -a disablesleep 1"))
        XCTAssertFalse(command.contains("sudo"))
        XCTAssertFalse(command.contains("launchctl"))
    }
}

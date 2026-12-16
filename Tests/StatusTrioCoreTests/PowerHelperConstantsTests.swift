// Modified by SwiftEverything for Status Trio Plus.
import PowerHelperProtocol
import XCTest

final class PowerHelperConstantsTests: XCTestCase {
    func testServiceBelongsToThisBuildOnly() {
        #if STATUS_TRIO_PERSONAL_TEAM
        let id = "com.lingsmbp.StatusTrio.dev.personal-actions"
        #else
        let id = "com.lingsmbp.StatusTrio"
        XCTAssertEqual(PowerHelperConstants.clientTeamIdentifier, "HCB7JKMQ2F")
        #endif
        XCTAssertEqual(PowerHelperConstants.clientBundleIdentifier, id)
        XCTAssertEqual(PowerHelperConstants.machServiceName, id + ".PowerHelper")
        XCTAssertEqual(PowerHelperConstants.launchDaemonPlistName, id + ".PowerHelper.plist")
        XCTAssertEqual(
            PowerHelperConstants.clientRequirementString(teamIdentifier: "TEAM123456"),
            "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"TEAM123456\""
        )
    }

    #if !STATUS_TRIO_PERSONAL_TEAM
    // An XCTest runner does not carry the personal app's signing identity.
    // verify-privileged-helper-bundle.sh checks the actual app and daemon.
    func testClientRequirementNamesTheIdentityTheAppChecksAgain() {
        let requirement = PowerHelperConstants.clientRequirement

        // The daemon enforces this string and the app compares its own
        // signature against the same constants, so the two must stay one value.
        XCTAssertTrue(requirement.contains(PowerHelperConstants.clientBundleIdentifier))
        XCTAssertTrue(requirement.contains(PowerHelperConstants.clientTeamIdentifier))
        XCTAssertEqual(
            requirement,
            PowerHelperConstants.clientRequirementString(
                bundleIdentifier: PowerHelperConstants.clientBundleIdentifier,
                teamIdentifier: PowerHelperConstants.clientTeamIdentifier
            )
        )
    }

    #endif

    func testInjectedIdentityIsReflectedInTheRequirement() {
        let requirement = PowerHelperConstants.clientRequirementString(
            bundleIdentifier: "com.example.StatusTrio.dev",
            teamIdentifier: "TEAM123456"
        )

        XCTAssertTrue(requirement.contains("com.example.StatusTrio.dev"))
        XCTAssertTrue(requirement.contains("TEAM123456"))
        XCTAssertTrue(requirement.hasPrefix("anchor apple generic"))
    }
}

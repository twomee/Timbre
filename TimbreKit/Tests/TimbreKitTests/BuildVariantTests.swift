import XCTest

@testable import TimbreKit

/// The package version the app shows and sends (derived from `control` at
/// build time), and the owner's AutoEq kill switch (`AUTOEQ_SEARCH=0`).
final class PackageVersionTests: XCTestCase {
    func testPrefersThePackageVersionKey() {
        let info: [String: Any] = [
            PackageVersion.infoKey: "1.0.0~beta1", "CFBundleShortVersionString": "1.0.0",
        ]
        XCTAssertEqual(PackageVersion.resolve(info: info), "1.0.0~beta1")
    }

    func testFallsBackToTheShortVersion() {
        XCTAssertEqual(
            PackageVersion.resolve(info: ["CFBundleShortVersionString": "1.0.0"]), "1.0.0")
        XCTAssertEqual(
            PackageVersion.resolve(info: [
                PackageVersion.infoKey: "", "CFBundleShortVersionString": "1.0.0",
            ]),
            "1.0.0")
        XCTAssertNil(PackageVersion.resolve(info: [:]))
        XCTAssertNil(PackageVersion.resolve(info: [PackageVersion.infoKey: 7]))
    }

    func testUserAgentCarriesThePackageVersion() {
        XCTAssertEqual(
            URLSessionFetcher.userAgent(info: [PackageVersion.infoKey: "1.0.0~beta1"]),
            "Timbre/1.0.0~beta1")
        XCTAssertEqual(URLSessionFetcher.userAgent(info: [:]), "Timbre")
    }
}

final class AutoEqKillSwitchTests: XCTestCase {
    func testDisabledSettingStaysOff() {
        let setting = DisabledSearchSetting()
        XCTAssertFalse(setting.isEnabled)
        setting.isEnabled = true
        XCTAssertFalse(setting.isEnabled)
    }

    func testDisabledLoaderOffersNothing() async {
        let loader = DisabledAutoEqLoader()
        let state = await loader.entries(refreshIfOlderThan: 0, ignoringBackOff: true)
        XCTAssertEqual(state, .failed(DisabledAutoEqLoader.message))
        let cached = await loader.cachedEntries()
        XCTAssertEqual(cached, [])
        let entry = AutoEqEntry(name: "A", source: "S", rig: nil, path: ["S", "A"])
        do {
            _ = try await loader.correction(for: entry)
            XCTFail("a disabled build downloads nothing")
        } catch {
            XCTAssertEqual(error as? AutoEqError, .disabled)
        }
    }

    /// The model reads the setting back, so a switch that refuses "on" keeps
    /// search off and asks for nothing.
    @MainActor
    func testFindModelCannotTurnSearchOnInADisabledBuild() async {
        let loader = FakeAutoEqLoader(.ready([]))
        let model = FindModel(
            loader: loader, setting: DisabledSearchSetting(), executor: ManualExecutor(),
            scheduler: ManualClock())
        XCTAssertFalse(model.searchEnabled)
        model.setSearchEnabled(true)
        XCTAssertFalse(model.searchEnabled)
        XCTAssertNil(model.open())
        XCTAssertNil(model.retry())
        await Task.yield()
        XCTAssertEqual(loader.entriesCalls, 0)
    }
}

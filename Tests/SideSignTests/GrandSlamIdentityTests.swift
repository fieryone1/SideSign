import Foundation
import Testing
@testable import SideSign

@Suite("GrandSlam client identity")
struct GrandSlamIdentityTests {
    private func anisette(serial: String, clientInfo: String = "<MacBookPro18,3> <macOS;26.6;25F84> <x>") -> AnisetteData {
        AnisetteData(machineID: "m", oneTimePassword: "o", localUserID: "l", routingInfo: "r", deviceID: "d",
                     serialNumber: serial, clientInfo: clientInfo, userAgent: "u", clientTime: "t",
                     locale: "en_US", timeZone: "UTC")
    }

    @Test
    func placeholderSerialIsReplaced() {
        #expect(anisette(serial: "0").grandSlamSerialNumber == "C02000000000")
        #expect(anisette(serial: " ").grandSlamSerialNumber == "C02000000000")
        #expect(anisette(serial: "C02ABC").grandSlamSerialNumber == "C02ABC")
    }

    @Test
    func clientInfoUsesAcceptedSpelling() {
        #expect(anisette(serial: "0").grandSlamClientInfo == "<MacBookPro18,3> <Mac OS X;26.6;25F84> <x>")
    }

    @Test
    func configSavedBeforeIdentityFieldsStillDecodes() throws {
        let json = #"{"service":"iCloud","headerVersion":"1.0.1","authApp":"a","userAgent":"custom"}"#
        let config = try JSONDecoder().decode(SideSignHeaders.GrandSlam.self, from: Data(json.utf8))
        #expect(config.userAgent == "custom")
        #expect(config.clientAppName == "Xcode")
        #expect(config.clientBundleID == "com.apple.dt.Xcode")
    }
}

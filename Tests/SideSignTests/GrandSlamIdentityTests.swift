import AnisetteKit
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

    @Test
    func registrationReplacesPlaceholders() {
        let id = UUID()
        let headers = AnisetteRequestHeaders().completed(for: id)
        #expect(headers.serialNumber == "C02000000000")
        #expect(headers.clientInfo?.contains("<Mac OS X;") == true)
        #expect(headers.localUserID?.count == 64)
        #expect(headers.localUserID != AnisetteRequestHeaders().completed(for: UUID()).localUserID)

        let custom = AnisetteRequestHeaders().with { $0.serialNumber = "C02ABC"; $0.localUserID = "mine" }.completed(for: id)
        #expect(custom.serialNumber == "C02ABC")
        #expect(custom.localUserID == "mine")
    }

    @Test
    func resyncIsOnlyReadFromStatus434() {
        let sim = Data([1, 2, 3])
        #expect(anisetteResyncSIM(from: ["hsc": 434, "X-Apple-I-MD-DATA": sim]) == "AQID")
        #expect(anisetteResyncSIM(from: ["hsc": 434, "X-Apple-I-MD-DATA": "AQID"]) == "AQID")
        #expect(anisetteResyncSIM(from: ["hsc": 409, "X-Apple-I-MD-DATA": sim]) == nil)
        #expect(anisetteResyncSIM(from: ["hsc": 434]) == nil)
    }

    @Test
    func clientProvidedDataMatchesReference() {
        let data = DeveloperPortal.clientProvidedData(anisette(serial: "0"), service: "iCloud", appName: "Xcode")
        #expect(Set(data.keys) == ["bootstrap", "icscrec", "pbe", "prkgen", "svct", "capp", "loc",
                                   "X-Apple-I-MD", "X-Apple-I-MD-M", "X-Mme-Device-Id"])
        #expect(data["bootstrap"] as? String == "true")
        #expect(data["capp"] as? String == "Xcode")
    }
}

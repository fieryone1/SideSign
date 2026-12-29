//
//  AnisetteRegistration.swift
//  SideSign
//

import AnisetteKit
import Crypto
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Registers a new anisette identity with Apple.
///
/// AnisetteKit can do this too, but it has no way to send the application identity headers that
/// GrandSlam now expects. Apple refuses identities made by the Android ADI library (on-device and
/// older servers) whatever the headers are, with HTTP 401 and -29003.
struct AnisetteRegistration {
    let provider: any AnisetteDataProvider
    let libDir: String
    let provisioningDir: String
    let identifier: UUID
    let headers: AnisetteRequestHeaders

    private var identifierBytes: [UInt8] { withUnsafeBytes(of: identifier.uuid) { Array($0) } }

    /// Returns the new adi.pb, and the routing info if Apple sent one.
    func run() async throws -> (adiPb: Data, routingInfo: String?) {
        let lookup = try await send(Constants.Anisette.URLs.grandSlamLookup, name: "lookup")
        guard let urls = lookup.plist["urls"] as? [String: String],
              let startURL = urls["midStartProvisioning"].flatMap(URL.init(string:)),
              let finishURL = urls["midFinishProvisioning"].flatMap(URL.init(string:)) else {
            throw AnisetteKit.AnisetteError.invalidResponse(reason: "Missing provisioning URLs")
        }

        let start = try await send(startURL, name: "start", request: [:])
        let spim = try start.data("spim")
        let session = try await provider.startProvision(
            libDir: libDir,
            provisioningDir: provisioningDir,
            identifier: identifierBytes,
            spim: [UInt8](spim)
        )

        let finish = try await send(finishURL, name: "finish", request: ["cpim": session.cpim.base64EncodedString()])
        let adiPb = try await provider.endProvision(
            libDir: libDir,
            provisioningDir: provisioningDir,
            identifier: identifierBytes,
            session: session.session,
            ptm: [UInt8](finish.data("ptm")),
            tk: [UInt8](finish.data("tk"))
        )
        return (adiPb, finish.routingInfo ?? start.routingInfo)
    }

    func httpHeaders() -> [String: String] {
        var result = AnisetteHeadersDTO.toDictionary(from: headers)
        result["Content-Type"] = "text/x-xml-plist"
        result["Accept"] = "text/x-xml-plist"
        result["X-Apple-Client-App-Name"] = Constants.GrandSlam.clientAppName
        result["X-Apple-I-Client-Bundle-Id"] = Constants.GrandSlam.clientBundleID
        result["X-Apple-App-Info"] = Constants.GrandSlam.authApp
        result["X-Xcode-Version"] = Constants.GrandSlam.registrationXcodeVersion
        return result
    }

    private struct Response {
        let plist: [String: Any]
        private var body: [String: Any] { plist["Response"] as? [String: Any] ?? [:] }

        var routingInfo: String? {
            (body["routing-info"] as? String) ?? (body["routing-info"] as? NSNumber)?.stringValue
        }

        func data(_ key: String) throws -> Data {
            guard let data = (body[key] as? String).flatMap({ Data(base64Encoded: $0) }) else {
                throw AnisetteKit.AnisetteError.invalidResponse(reason: "Missing \(key)")
            }
            return data
        }
    }

    private func send(_ url: URL, name: String, request body: [String: Any]? = nil) async throws -> Response {
        var request = URLRequest(url: url)
        httpHeaders().forEach { request.setValue($1, forHTTPHeaderField: $0) }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try PropertyListSerialization.data(
                fromPropertyList: ["Header": [String: Any](), "Request": body], format: .xml, options: 0
            )
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        debugLog("[AnisetteRegistration] \(name) HTTP \(status)")
        guard status == 200 else {
            throw AnisetteKit.AnisetteError.httpError(statusCode: status, message: "Apple refused the anisette \(name) request")
        }
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw AnisetteKit.AnisetteError.invalidResponse(reason: "Unreadable \(name) response")
        }
        return Response(plist: plist)
    }
}

extension AnisetteRequestHeaders {
    /// Fills in what a registered Mac would send. Values the user set are kept.
    func completed(for identifier: UUID) -> AnisetteRequestHeaders {
        AnisetteRequestHeaders.defaultHeaders.applyingOverrides(self).with {
            if self.clientInfo == nil { $0.clientInfo = Constants.Anisette.defaultClientInfo }
            if self.userAgent == nil { $0.userAgent = Constants.Anisette.defaultUserAgent }
            $0.clientInfo = $0.clientInfo?.replacingOccurrences(of: "<macOS;", with: "<Mac OS X;")
            if ["", "0"].contains($0.serialNumber ?? "") { $0.serialNumber = Constants.GrandSlam.fallbackSerialNumber }
            // AnisetteKit's default local user ID is one constant shared by every install.
            if ["", AnisetteConstants.defaultLocalUserID].contains($0.localUserID ?? "") {
                let digest = withUnsafeBytes(of: identifier.uuid) { SHA256.hash(data: Data($0)) }
                $0.localUserID = digest.map { String(format: "%02x", $0) }.joined()
            }
            if $0.deviceID == nil { $0.deviceID = identifier.uuidString }
        }
    }
}

/// The base64 data to resync with, if a GrandSlam status asks for that (hsc 434).
func anisetteResyncSIM(from status: [String: any Sendable]) -> String? {
    guard status["hsc"] as? Int == 434 else { return nil }
    if let data = status["X-Apple-I-MD-DATA"] as? Data { return data.base64EncodedString() }
    return status["X-Apple-I-MD-DATA"] as? String
}

public extension AnisetteDataManager {
    /// Has a v3 server resync an identity, returning `current` with a new one-time password.
    func resync(server: URL, identifier: UUID, adiBlob: Data, sim: String, current: AnisetteData) async throws -> AnisetteData {
        var request = URLRequest(url: server.appendingPathComponent(Constants.URLs.v3GetHeaders))
        request.httpMethod = "POST"
        request.timeoutInterval = Constants.Anisette.remoteRequestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "identifier": withUnsafeBytes(of: identifier.uuid) { $0.map { String(format: "%02x", $0) }.joined() },
            "adi_pb": adiBlob.base64EncodedString(),
            "sim": sim,
            "device_id": current.deviceID,
            "md_lu": current.localUserID
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard status == 200, let json = try JSONSerialization.jsonObject(with: data) as? [String: String] else {
            throw AnisetteError.badServerResponse(statusCode: status, payload: "Resync failed")
        }
        let fresh = try AnisetteDataResponse(from: json)
        clearCache()
        var result = current
        result.oneTimePassword = fresh.oneTimePassword
        result.machineID = fresh.machineID
        return result
    }
}

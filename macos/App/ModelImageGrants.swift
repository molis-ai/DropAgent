import Foundation
import CryptoKit

/// Lives for one operation. No image bytes or paths cross into the script.
struct ModelImageGrants {
    private struct Grant {
        let ticket = UUID().uuidString
        let stage = UUID().uuidString
        let data: Data
        var claimed = false
    }
    private var grants: [Grant]
    private let expiry: Date
    private var consumed = false
    var tickets: [String] { grants.map(\.ticket) }

    init(_ images: [Data], now: Date = Date()) {
        grants = images.map { Grant(data:$0) }
        expiry = now.addingTimeInterval(180)
    }

    mutating func claim(_ ticket: String, now: Date = Date()) throws -> [String:Any] {
        guard !consumed, now < expiry, let i = grants.firstIndex(where: { $0.ticket == ticket }),
              !grants[i].claimed else { throw ModelFailure.refused }
        let grant = grants[i]
        grants[i].claimed = true
        let digest = SHA256.hash(data:grant.data).map { String(format:"%02x", $0) }.joined()
        return ["stageId":grant.stage, "mediaType":"image/png", "byteLength":grant.data.count,
                "digest":digest, "expiresAtMs":Int(expiry.timeIntervalSince1970 * 1000)]
    }

    mutating func revoke(_ stage: String) {
        if grants.contains(where: { $0.stage == stage }) { consumed = true; grants.removeAll() }
    }

    mutating func consume(_ substitutions: [[String:String]], body: String, now: Date = Date()) throws -> Data {
        guard !consumed, substitutions.count == grants.count, grants.isEmpty || now < expiry else {
            throw ModelFailure.refused
        }
        consumed = true
        defer { grants.removeAll() }
        var result = body
        for (index,grant) in grants.enumerated() {
            let sub = substitutions[index]
            guard grant.claimed, sub["stageId"] == grant.stage, let token = sub["placeholder"],
                  token.hasPrefix("PROLOGUE-ATTACHMENT-"), token.hasSuffix("-\(index)-END"), token.count < 180,
                  result.components(separatedBy:token).count == 2,
                  result.contains("\"data:image/png;base64,\(token)\"") || result.contains("\"data\":\"\(token)\"")
            else { throw ModelFailure.refused }
            result = result.replacingOccurrences(of:token,with:grant.data.base64EncodedString())
        }
        return Data(result.utf8)
    }
}

import Foundation
import Security

/// Offline only. No peer keys, saved logins or sockets.
@main struct PublicKeyReplyRules {
    struct Index: Decodable {
        struct Item: Decodable { let kind, path: String }
        let fixtures: [Item]
    }
    struct Profile: Decodable {
        struct Rules: Decodable {
            let spki2048Prefix: String
            let accept, reject, mismatch: [String]
        }
        let publicKeyReply: Rules
    }

    private static func key(_ bits: Int = 2048) throws -> Data {
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: bits] as CFDictionary
        guard let pair = SecKeyCreateRandomKey(attributes, nil), let key = SecKeyCopyPublicKey(pair),
              let der = SecKeyCopyExternalRepresentation(key, nil) else { throw DesktopKeyFailure.invalidRSA }
        return der as Data
    }

    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let decoder = JSONDecoder()
        let index = try decoder.decode(Index.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        let files = index.fixtures.filter { $0.kind == "directScreenSharing.iosHighPerformance.v1" }
        precondition(files.count == 1)
        let data = try Data(contentsOf: folder.appendingPathComponent(files[0].path))
        let rules = try decoder.decode(Profile.self, from: data).publicKeyReply
        var header = Data()
        var hex = rules.spki2048Prefix[...]
        while !hex.isEmpty {
            guard hex.count >= 2, let byte = UInt8(hex.prefix(2), radix: 16) else { fatalError("invalid prefix") }
            header.append(byte)
            hex = hex.dropFirst(2)
        }
        let bare = try key()
        let wrapped = header + bare
        precondition(wrapped.count == 294 && rules.accept.count == 2 && rules.reject.count == 13 && rules.mismatch.count == 2)
        func length(_ size: Int) -> Data { withUnsafeBytes(of: UInt32(size).bigEndian) { Data($0) } }
        func read(_ name: String) throws -> DesktopPublicKey {
            var bytes = wrapped
            var version = Data([0, 1])
            switch name {
            case "spki", "trailer", "outerLength", "innerLength": break
            case "bare", "sameKeyDifferentEncoding": version = Data([1, 0]); bytes = bare
            case "differentKey": bytes = header + (try key())
            case "weakKey": version = Data([1, 0]); bytes = try key(1024)
            case "unknownVersion": version = Data([0, 2])
            case "spkiWithBareVersion": version = Data([1, 0])
            case "bareWithSPKIVersion": bytes = bare
            case "otherAlgorithm": bytes[16] ^= 1
            case "missingNull": bytes.removeSubrange(17..<19); bytes[3] -= 2; bytes[5] -= 2
            case "unusedBits": bytes[23] = 1
            case "wrongSequenceLength": bytes[3] -= 1
            case "extraByte": bytes.append(0)
            case "shortKey": bytes.removeLast()
            default: fatalError(name)
            }
            let size = length(bytes.count + (name == "innerLength" ? 1 : 0))
            let body = version + size + bytes + Data([name == "trailer" ? 1 : 0])
            let prefix = length(body.count + (name == "outerLength" ? 1 : 0))
            return try DesktopPublicKey(prefix: Array(prefix), body: Array(body))
        }
        for name in rules.accept {
            let record = try read(name)
            precondition(record.der == (name == "spki" ? wrapped : bare))
            let stream = NSObject()
            let check = DesktopKeyComparison(reference: record, stream: stream)
            precondition(check.consume(record.der, on: stream))
            precondition(!check.consume(record.der, on: stream))
        }
        for name in rules.reject {
            do { _ = try read(name); fatalError("unexpected acceptance: " + name) }
            catch DesktopKeyFailure.framing, DesktopKeyFailure.invalidRSA {}
        }
        for name in rules.mismatch {
            let stream = NSObject()
            let check = DesktopKeyComparison(reference: try read("spki"), stream: stream)
            let direct = try read(name)
            precondition(!check.consume(direct.der, on: stream))
            precondition(!check.consume(wrapped, on: stream))
        }
        print("Passed both key encodings, 13 invalid replies, two mismatches and one-use comparison checks.")
    }
}

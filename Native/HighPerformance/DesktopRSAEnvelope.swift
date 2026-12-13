#if HP_ROUTE_ENGINE_QA || (os(iOS) && MACCOMPANION_HIGH_PERFORMANCE_DEVELOPMENT && MACCOMPANION_VNC_DEVELOPMENT)
import Foundation
import Security

/// Used by the forwarded reader and the direct transport. Recreate the
/// expected wire encoding from the imported key, never strip a prefix
/// from untrusted bytes or compare just the inner modulus.
enum DesktopRSAEnvelope {
    static func matches(_ bytes: Data, version: UInt16, key: SecKey) -> Bool {
        guard (1...8185).contains(bytes.count),
              let attrs = SecKeyCopyAttributes(key) as? [String: Any],
              let bits = attrs[kSecAttrKeySizeInBits as String] as? Int, bits >= 2048,
              let exported = SecKeyCopyExternalRepresentation(key, nil) else { return false }
        let bare = exported as Data
        switch version {
        case 0x0100: return bytes == bare
        case 0x0001:
            // Even the minimum supported RSA key needs two DER length octets.
            guard (256...8185).contains(bare.count) else { return false }
            func header(_ tag: UInt8, _ size: Int) -> Data {
                Data([tag, 0x82, UInt8(size >> 8), UInt8(size & 0xff)])
            }
            let rsa = Data([0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86,
                            0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00])
            let contents = rsa + header(0x03, bare.count + 1) + Data([0]) + bare
            return bytes == header(0x30, contents.count) + contents
        default: return false
        }
    }
}
#endif

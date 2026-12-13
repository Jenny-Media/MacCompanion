import Foundation
import Security
import CryptoKit
import UIKit

/// Only the experimental app's private Keychain item. No shared group or cloud access.
@MainActor
enum ProbeLoginStore {
    static var available: Bool {
        UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable
    }

    static var binding: Data {
        let fields = [LocalTarget.address, "22", "5900"] + LocalTarget.pins.sorted()
        return Data(SHA256.hash(data: Data(fields.joined(separator: "\n").utf8)))
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "dev.maccompanion.experiment.hproute.verified-direct.v1",
         kSecAttrAccount as String: "test-login",
         kSecAttrSynchronizable as String: false]
    }

    static func containsLogin() throws -> Bool {
        guard available else { throw ProbeError.unavailable }
        switch SecItemCopyMatching(query as CFDictionary, nil) {
        case errSecSuccess: return true
        case errSecItemNotFound: return false
        default: throw ProbeError.unavailable
        }
    }

    static func read(verifiedDirect: Bool) throws -> ProbeLogin {
        guard verifiedDirect, available else { throw ProbeError.denied }
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
              let bytes = result as? Data else { throw ProbeError.unavailable }
        let login = try JSONDecoder().decode(ProbeLogin.self, from: bytes)
        guard login.permitsUse(verifiedDirect: verifiedDirect, active: available, binding: binding)
        else { throw ProbeError.denied }
        return login
    }

    static func remember(_ login: ProbeLogin, proof: Proof) throws {
        guard proof.canRemember,
              login.permitsUse(verifiedDirect: proof.verifiedDirectTrial, active: available, binding: binding)
        else { throw ProbeError.denied }
        var item = query
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = try JSONEncoder().encode(login)
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw ProbeError.unavailable }
    }

    static func forget() throws {
        guard available else { throw ProbeError.unavailable }
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw ProbeError.unavailable }
    }
}

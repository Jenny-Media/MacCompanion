#if (os(iOS) || os(macOS) || os(visionOS)) && MACCOMPANION_VNC_DEVELOPMENT
import Foundation
import Security
import CryptoKit

enum TerminalSecretStore {
    struct Login: Codable { var username: String; var password: String }
    struct HostIdentity: Equatable, Sendable {
        let keyType: String
        let fingerprint: String

        init?(key: String) {
            guard let type = key.split(separator: " ").first, let fingerprint = TerminalSecretStore.fingerprint(key) else { return nil }
            self.keyType = String(type)
            self.fingerprint = fingerprint
        }
    }
    struct HostKeyMismatch: Error {
        let presented: HostIdentity?
        init(key: String) { presented = HostIdentity(key: key) }
    }
    private static func query(_ id: UUID, _ kind: String) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "media.jenny.maccompanion.ssh-\(kind).v1",
         kSecAttrAccount as String: id.uuidString.lowercased(), kSecAttrSynchronizable as String: false]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
    static func read(_ id: UUID, kind: String) throws -> Data? {
        var q = query(id, kind); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?; let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure.storage }
        return data
    }
    /// Read account identifiers only; migration reads each payload through the
    /// ordinary validated loader and never logs or removes its source record.
    static func accounts(kind: String) throws -> [UUID] {
        var q = query(UUID(), kind)
        q.removeValue(forKey: kSecAttrAccount as String)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let rows = result as? [[String: Any]] else { throw Failure.storage }
        return try rows.map {
            guard let account = $0[kSecAttrAccount as String] as? String, let id = UUID(uuidString: account) else { throw Failure.storage }
            return id
        }.sorted { $0.uuidString < $1.uuidString }
    }
    static func write(_ data: Data, id: UUID, kind: String) throws {
        _ = try read(id, kind: kind)
        let fields: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query(id, kind) as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            guard SecItemAdd(query(id, kind).merging(fields) { _, new in new } as CFDictionary, nil) == errSecSuccess else { throw Failure.storage }
        } else if status != errSecSuccess { throw Failure.storage }
    }
    @MainActor static func login(_ id: UUID) throws -> Login? {
        guard DirectAppLockV1.shared.canAccess else { throw Failure.locked }
        #if os(iOS)
        return try DirectMacAccessStore.load(id).passwordLogin.map { .init(username: $0.username, password: $0.password) }
        #else
        return try read(id, kind: "login").map { try JSONDecoder().decode(Login.self, from: $0) }
        #endif
    }
    @MainActor static func save(_ login: Login, id: UUID) throws {
        #if os(iOS)
        try DirectMacAccessStore.setSSHPassword(.init(username: login.username, password: login.password), id: id)
        #else
        try write(JSONEncoder().encode(login), id: id, kind: "login")
        #if os(macOS)
        passwordRevisions.removeObject(forKey: id as NSUUID)
        #endif
        #endif
    }
    #if os(macOS)
    // A Forget on an empty record is still an edit. The weak revision is shared
    // only while a connection is waiting to save a password for this Mac.
    @MainActor private static let passwordRevisions = NSMapTable<NSUUID, NSObject>.strongToWeakObjects()
    struct PendingPasswordSave {
        fileprivate let macID: UUID
        fileprivate let revision: NSObject
        fileprivate let originalDigest: SHA256.Digest?

        @MainActor func save(_ login: Login) throws -> Bool {
            guard passwordRevisions.object(forKey: macID as NSUUID) === revision,
                  try passwordDigest(macID) == originalDigest else {
                // Another window may already have saved this exact SSH login.
                // Report its retention without writing over the newer decision.
                guard let retained = try? TerminalSecretStore.login(macID) else { return false }
                return retained.username.utf8.elementsEqual(login.username.utf8) &&
                    retained.password.utf8.elementsEqual(login.password.utf8)
            }
            try TerminalSecretStore.save(login, id: macID)
            return true
        }
    }
    private static func passwordDigest(_ id: UUID) throws -> SHA256.Digest? {
        try read(id, kind: "login").map { SHA256.hash(data: $0) }
    }
    @MainActor static func pendingPasswordSave(_ id: UUID) throws -> PendingPasswordSave {
        let digest = try passwordDigest(id)
        let revision = passwordRevisions.object(forKey: id as NSUUID) ?? NSObject()
        passwordRevisions.setObject(revision, forKey: id as NSUUID)
        return .init(macID: id, revision: revision, originalDigest: digest)
    }
    #endif
    static func hostKey(_ id: UUID) throws -> String? {
        guard let data = try read(id, kind: "host-key") else { return nil }
        guard let key = String(data: data, encoding: .utf8), fingerprint(key) != nil else { throw Failure.storage }
        return key
    }
    static func matchesTrustedHostKey(_ key: String, id: UUID) throws -> Bool {
        guard let saved = try hostKey(id) else { return false }
        guard saved == key else { throw HostKeyMismatch(key: key) }
        return true
    }
    /// Approval may have waited while another session established shared trust.
    /// Add atomically: never update a pin belonging to another approval.
    static func approveHostKey(_ key: String, id: UUID) throws {
        guard fingerprint(key) != nil else { throw Failure.rejectedKey }
        if let saved = try hostKey(id) {
            guard saved == key else { throw Failure.changedKey }; return
        }
        let fields: [String: Any] = [kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemAdd(query(id, "host-key").merging(fields) { _, new in new } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard try hostKey(id) == key else { throw Failure.changedKey }
        } else if status != errSecSuccess { throw Failure.storage }
    }
    static func fingerprint(_ key: String) -> String? {
        let fields = key.split(separator: " ")
        guard fields.count >= 2, let data = Data(base64Encoded: String(fields[1])) else { return nil }
        return "SHA256:" + Data(SHA256.hash(data: data)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }
    @discardableResult private static func remove(_ id: UUID, kind: String) throws -> Bool {
        let result = SecItemDelete(query(id, kind) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw Failure.storage }
        return result == errSecSuccess
    }
    @MainActor static func forgetLogin(_ id: UUID) throws {
        #if os(iOS)
        try DirectMacAccessStore.setSSHPassword(nil, id: id)
        #else
        try remove(id, kind: "login")
        #if os(macOS)
        passwordRevisions.removeObject(forKey: id as NSUUID)
        #endif
        #endif
    }
    static func removeLegacyLogin(_ id: UUID) throws { try remove(id, kind: "login") }
    @discardableResult @MainActor static func forgetHostKey(_ id: UUID) throws -> Bool {
        #if os(iOS)
        guard !DirectMacConnections.shared.isActive(id) else { throw DirectMacAccessStore.Failure.busy }
        #endif
        return try remove(id, kind: "host-key")
    }
    @MainActor static func sshKey(_ id: UUID) throws -> TerminalSSHKey? {
        try TerminalKeyLibraryStore.selected(id)?.key
    }
    @MainActor static func saveKey(_ key: TerminalSSHKey, id: UUID) throws {
        guard DirectAppLockV1.shared.canAccess else { throw Failure.locked }
        try TerminalKeyLibraryStore.saveCompatible(key, macID: id)
    }
    static func removeLegacyKey(_ id: UUID) throws { try remove(id, kind: "private-key") }
    @MainActor static func forgetKey(_ id: UUID) throws {
        try TerminalKeyLibraryStore.forgetAssociation(id)
        #if os(macOS)
        try MacSSHKeyFileStore.forgetSelection(id)
        #endif
    }
    #if os(iOS)
    /// A never-saved identity has no migration authority to preserve. Delete its
    /// legacy inputs first, then the canonical profile; retries are idempotent.
    /// The caller journals the ID and waits for all scoped connection owners.
    @MainActor static func removeTemporaryIdentity(_ id: UUID) throws {
        guard !DirectMacConnections.shared.isActive(id) else { throw DirectMacAccessStore.Failure.busy }
        try DesktopCredentialStoreV1.removeLegacy(id)
        try removeLegacyLogin(id)
        try removeLegacyKey(id)
        try remove(id, kind: "host-key")
        try remove(id, kind: "terminal-keyboard-v1")
        try remove(id, kind: DirectMacAccessStore.kind)
    }
    #endif
    @MainActor static func remove(_ id: UUID) throws {
        #if os(iOS)
        // Mac removal has its own persisted-library invalidation; it is not an
        // editable login change. Preserve shared private keys.
        try DirectMacAccessStore.write(.init(), id: id)
        try remove(id, kind: "host-key"); try removeLegacyLogin(id); try removeLegacyKey(id)
        #else
        try forgetLogin(id); try forgetHostKey(id); try forgetKey(id)
        #endif
    }
    enum Failure: Error { case storage, locked, changedKey, rejectedKey, network }
}
#endif

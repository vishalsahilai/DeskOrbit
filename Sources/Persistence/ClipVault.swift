import CryptoKit
import Foundation
import Security

/// Encrypts saved clipboard items with AES-GCM. The key lives in the login keychain.
public final class ClipVault {
    private let key: SymmetricKey
    public init(key: SymmetricKey) { self.key = key }

    private static let service = "com.vishalsahilai.deskorbit.clipboard"

    public static func keychain() throws -> ClipVault {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "history-key"]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data { return ClipVault(key: SymmetricKey(data: data)) }
        guard status == errSecItemNotFound else { throw DatabaseError(message: "Keychain access was not allowed.") }
        // History saved under the app's previous name needs its old key. macOS may ask the user to allow this.
        var old: CFTypeRef?
        let oldStatus = SecItemCopyMatching([kSecClass: kSecClassGenericPassword, kSecAttrService: LegacyImport.clipboardService,
                                             kSecAttrAccount: "history-key", kSecReturnData: true] as CFDictionary, &old)
        guard oldStatus == errSecSuccess || oldStatus == errSecItemNotFound else {
            throw DatabaseError(message: "The key for your earlier clipboard history was not allowed.")
        }
        let key = (old as? Data).map { SymmetricKey(data: $0) } ?? SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let added = SecItemAdd(query.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil)
        guard added == errSecSuccess else { throw DatabaseError(message: "The encryption key could not be saved in the Keychain.") }
        return ClipVault(key: key)
    }

    public static func deleteKey() {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary)
    }

    public func seal(_ item: ClipItem) throws -> Data {
        guard let data = try AES.GCM.seal(JSONEncoder().encode(item), using: key).combined else {
            throw DatabaseError(message: "Encryption failed")
        }
        return data
    }

    public func open(_ data: Data) throws -> ClipItem {
        try JSONDecoder().decode(ClipItem.self, from: AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key))
    }
}

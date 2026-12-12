import Foundation
import Security

/// Typed Keychain failures. Never carries a token value: the
/// OSStatus is a status code only, and no case holds credential
/// material. The user-facing descriptions deliberately omit
/// the raw OSStatus number (SN-2f): the number is kept on the
/// case for diagnostics, never shown to the user.
enum PelotonKeychainError: Error, LocalizedError {
    case saveFailed(OSStatus)
    case loadFailed(OSStatus)
    case encodingFailed
    case decodingFailed

    var errorDescription: String? {
        switch self {
        case .saveFailed:
            return "Could not save the Peloton sign-in."
        case .loadFailed:
            return "Could not read the Peloton sign-in."
        case .encodingFailed:
            return "Could not encode the Peloton sign-in."
        case .decodingFailed:
            return "Could not decode the Peloton sign-in."
        }
    }
}

/// The token bundle held in the Keychain. Only the service
/// layer reads it; callers never receive token values from
/// `PelotonService`, and this bundle is never logged, printed,
/// or written anywhere else.
struct PelotonStoredTokens: Codable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
}

/// Peloton OAuth tokens in the Keychain, and nowhere else.
///
/// One generic-password item, one service identifier, one
/// fixed account: the access token, refresh token, and expiry
/// date are stored together as a single JSON blob so a save
/// can never leave a half-updated pair behind. The password
/// is never stored here (or anywhere): it is used once for the
/// sign-in call and then discarded. Tokens are not synced
/// (no `kSecAttrSynchronizable`), matching the app's
/// on-device-only data rule, and are readable only while the
/// device is unlocked.
enum PelotonKeychain {
    private static let service = "com.platon.app.peloton"
    private static let account = "peloton-tokens"

    /// Whether a usable access token is stored, with a
    /// genuine Keychain failure kept distinct from "no
    /// tokens stored" (Patch 155, G16). `hasTokens` collapses
    /// `.unreadable` into false, so callers that report the
    /// connection state to the user must read this instead:
    /// a failed read must not present as "Not connected"
    /// while tokens exist.
    enum TokenPresence {
        /// A non-empty access token is stored.
        case present
        /// Nothing has been stored yet (or the stored
        /// access token is empty).
        case absent
        /// The Keychain read itself failed; whether tokens
        /// exist is unknown.
        case unreadable
    }

    static var tokenPresence: TokenPresence {
        do {
            guard let tokens = try load() else { return .absent }
            return tokens.accessToken.isEmpty ? .absent : .present
        } catch {
            return .unreadable
        }
    }

    /// True when a non-empty access token is stored. Synchronous
    /// Keychain read; safe to call from the UI thread on appear.
    /// A failed read also returns false here — callers that
    /// surface the state to the user should use
    /// `tokenPresence` instead (see above).
    static var hasTokens: Bool {
        tokenPresence == .present
    }

    static func save(accessToken: String, refreshToken: String?, expiresAt: Date?) throws {
        let tokens = PelotonStoredTokens(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: expiresAt
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let data = try? encoder.encode(tokens) else {
            throw PelotonKeychainError.encodingFailed
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked,
        ]
        var status = SecItemAdd(query as CFDictionary, nil)
        if status == errSecDuplicateItem {
            // The update query identifies the item only (class /
            // service / account): including the new value data
            // in it would match nothing, since the stored data
            // is the old value.
            let updateQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account,
            ]
            let attributesToUpdate: [String: Any] = [kSecValueData as String: data]
            status = SecItemUpdate(updateQuery as CFDictionary, attributesToUpdate as CFDictionary)
        }
        guard status == errSecSuccess else {
            throw PelotonKeychainError.saveFailed(status)
        }
    }

    /// The stored bundle, or nil when nothing has been saved
    /// yet. Throws only on a genuine Keychain failure (as
    /// distinct from "no item"), so callers can tell "not
    /// signed in" apart from "could not read the sign-in".
    static func load() throws -> PelotonStoredTokens? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else {
            throw PelotonKeychainError.loadFailed(status)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let tokens = try? decoder.decode(PelotonStoredTokens.self, from: data) else {
            throw PelotonKeychainError.decodingFailed
        }
        return tokens
    }

    /// Removes the stored bundle. Best effort and non-throwing:
    /// sign-out must succeed even if the item is already gone
    /// or the Keychain reports a failure, and "item not found"
    /// is the expected state after a previous sign-out.
    /// Returns true when the item is gone afterwards
    /// (deleted, or already absent), false when the delete
    /// itself failed — callers that need a clean state (the
    /// sign-in validation path) observe this result instead
    /// of assuming the delete worked (SM-10).
    @discardableResult
    static func delete() -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

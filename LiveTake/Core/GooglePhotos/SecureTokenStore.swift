import Foundation
import Security

enum TokenStorageBackend: String, Sendable {
    case keychain = "系统钥匙串 (Keychain)"
    case protectedSandboxFile = "沙盒受保护文件 (LC-SS 兼容回退)"
}

struct GoogleOAuthCredentials: Codable, Sendable {
    var clientId: String
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date
    var accountEmail: String?

    var isExpired: Bool {
        Date().addingTimeInterval(60) >= expiresAt
    }
}

final class SecureTokenStore: @unchecked Sendable {
    static let shared = SecureTokenStore()

    private let service = "com.kslengyu.livetake.googlephotos"
    private let account = "oauth_credentials"
    private let lock = NSLock()

    private init() {}

    var activeBackend: TokenStorageBackend {
        lock.lock()
        defer { lock.unlock() }
        if readKeychainData() != nil {
            return .keychain
        }
        if FileManager.default.fileExists(atPath: fallbackFileURL.path) {
            return .protectedSandboxFile
        }
        return canWriteKeychainProbe() ? .keychain : .protectedSandboxFile
    }

    func loadCredentials() -> GoogleOAuthCredentials? {
        lock.lock()
        defer { lock.unlock() }
        if let data = readKeychainData(),
           let decoded = try? JSONDecoder().decode(GoogleOAuthCredentials.self, from: data) {
            return decoded
        }
        if let data = try? Data(contentsOf: fallbackFileURL),
           let decoded = try? JSONDecoder().decode(GoogleOAuthCredentials.self, from: data) {
            return decoded
        }
        return nil
    }

    @discardableResult
    func saveCredentials(_ credentials: GoogleOAuthCredentials) -> TokenStorageBackend {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? JSONEncoder().encode(credentials) else {
            return .protectedSandboxFile
        }
        if writeKeychainData(data) {
            try? FileManager.default.removeItem(at: fallbackFileURL)
            return .keychain
        }
        writeFallbackFile(data)
        return .protectedSandboxFile
    }

    func clearCredentials() {
        lock.lock()
        defer { lock.unlock() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        try? FileManager.default.removeItem(at: fallbackFileURL)
    }

    // MARK: - Keychain

    private func readKeychainData() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return data
    }

    private func writeKeychainData(_ data: Data) -> Bool {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            attributes.forEach { addQuery[$0.key] = $0.value }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            return addStatus == errSecSuccess
        }
        return false
    }

    private func canWriteKeychainProbe() -> Bool {
        let probeAccount = "probe_check"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: probeAccount
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data("ok".utf8)
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecSuccess {
            SecItemDelete(query as CFDictionary)
            return true
        }
        return false
    }

    // MARK: - Sandbox Fallback (for LC-SS / missing entitlements)

    private var fallbackFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("LiveTake", isDirectory: true)
            .appendingPathComponent("oauth_store.json")
    }

    private func writeFallbackFile(_ data: Data) {
        let dir = fallbackFileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        var mutableDir = dir
        try? mutableDir.setResourceValues(resourceValues)
        try? data.write(to: fallbackFileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

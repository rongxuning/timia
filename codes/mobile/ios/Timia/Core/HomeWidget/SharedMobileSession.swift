import CryptoKit
import Foundation
import Security

/// Serializes refresh across CredentialManager and HomeWidgetAPI in one process.
/// Actor methods only acquire/release so awaiting the refresh body cannot re-enter.
private actor RefreshMutex {
    private var isLocked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func withLock<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        await acquire()
        do {
            let value = try await body()
            release()
            return value
        } catch {
            release()
            throw error
        }
    }

    private func acquire() async {
        if !isLocked {
            isLocked = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            isLocked = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

enum SharedMobileSession {
    private static let refreshMutex = RefreshMutex()
    static let keychainService = "online.timia.ios"
    static let accessTokenAccount = "mobile-access-token"
    static let accessTokenExpiryAccount = "mobile-access-token-expires-at"

    static func accessTokenIfFresh(now: Date = Date()) -> String? {
        guard let token = readString(accessTokenAccount),
              let rawExpiry = readString(accessTokenExpiryAccount),
              let expiry = ISO8601DateFormatter().date(from: rawExpiry),
              expiry.timeIntervalSince(now) > 30 else {
            return nil
        }
        return token
    }

    static func saveAccessToken(_ token: String, expiresAt: Date) {
        let expiry = ISO8601DateFormatter().string(from: expiresAt)
        try? writeString(token, account: accessTokenAccount)
        try? writeString(expiry, account: accessTokenExpiryAccount)
    }

    static func clearAccessToken() {
        delete(accessTokenAccount)
        delete(accessTokenExpiryAccount)
    }

    static func readString(_ account: String) -> String? {
        if let value = copyString(account, accessGroup: sharedAccessGroup()) {
            return value
        }
        return copyString(account, accessGroup: nil)
    }

    /// Shared-group blob used when the App Group container is unavailable.
    static func readSharedData(_ account: String) -> Data? {
        if let data = copyData(account, accessGroup: sharedAccessGroup()) {
            return data
        }
        return copyData(account, accessGroup: nil)
    }

    static func writeSharedData(_ data: Data, account: String) {
        if let group = sharedAccessGroup(), write(data, account: account, accessGroup: group) {
            return
        }
        _ = write(data, account: account, accessGroup: nil)
    }

    static func deleteSharedData(_ account: String) {
        delete(account, accessGroup: sharedAccessGroup())
        delete(account, accessGroup: nil)
    }

    static func writeString(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        if let group = sharedAccessGroup(), write(data, account: account, accessGroup: group) {
            return
        }
        guard write(data, account: account, accessGroup: nil) else {
            throw APIError.transport("无法安全保存登录信息")
        }
    }

    static func delete(_ account: String) {
        delete(account, accessGroup: sharedAccessGroup())
        delete(account, accessGroup: legacyAccessGroup())
        delete(account, accessGroup: nil)
    }

    /// Copies pre-sharing keychain items into the shared group. Safe to call on every launch.
    static func migrateLegacyKeychainIfNeeded() {
        guard let shared = sharedAccessGroup(), let legacy = legacyAccessGroup() else { return }
        let accounts = [
            KeychainStore.Account.legacyAccessToken,
            KeychainStore.Account.installationID,
            KeychainStore.Account.devicePrivateKey,
            KeychainStore.Account.refreshToken,
            KeychainStore.Account.sessionID,
            KeychainStore.Account.pendingRefreshRequestID,
        ]
        for account in accounts {
            if copyData(account, accessGroup: shared) != nil {
                delete(account, accessGroup: legacy)
                continue
            }
            guard let data = copyData(account, accessGroup: legacy) ?? copyData(account, accessGroup: nil) else {
                continue
            }
            if write(data, account: account, accessGroup: shared) {
                delete(account, accessGroup: legacy)
            }
        }
    }

    static func withRefreshLock<T: Sendable>(
        _ body: @Sendable () async throws -> T
    ) async throws -> T {
        try await refreshMutex.withLock {
            try await withFileLock(body)
        }
    }

    /// App Group container when entitlements include it; otherwise a process-local
    /// caches directory so flock still serializes refreshes inside this process.
    private static func refreshLockDirectory() -> URL? {
        if let group = HomeWidgetSnapshotStore.containerURL() {
            return group
        }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    }

    private static func withFileLock<T: Sendable>(
        _ body: @Sendable () async throws -> T
    ) async throws -> T {
        guard let directory = refreshLockDirectory() else {
            return try await body()
        }
        let url = directory.appendingPathComponent("refresh.lock")
        let fd = open(url.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { return try await body() }
        flock(fd, LOCK_EX)
        defer {
            flock(fd, LOCK_UN)
            close(fd)
        }
        return try await body()
    }

    /// Refreshes the mobile session when the stored access token is missing or about to expire.
    static func refreshIfNeeded(baseURL: URL, now: Date = Date()) async throws -> String {
        try await withRefreshLock {
            if let token = accessTokenIfFresh(now: now) { return token }
            return try await performRefresh(baseURL: baseURL)
        }
    }

    static func sharedAccessGroup() -> String? {
        guard let prefix = teamPrefix() else { return nil }
        return prefix + "online.timia.ios.shared"
    }

    static func legacyAccessGroup() -> String? {
        guard let prefix = teamPrefix() else { return nil }
        return prefix + "online.timia.ios"
    }

    private static func teamPrefix() -> String? {
        let account = "timia.team-prefix-probe"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            var add = query
            add[kSecReturnAttributes as String] = nil
            add[kSecValueData as String] = Data("probe".utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
            if status == errSecSuccess || status == errSecDuplicateItem {
                status = SecItemCopyMatching(query as CFDictionary, &result)
            }
        }
        guard status == errSecSuccess,
              let attributes = result as? [String: Any],
              let group = attributes[kSecAttrAccessGroup as String] as? String,
              let prefix = group.split(separator: ".").first else {
            return nil
        }
        return String(prefix) + "."
    }

    private static func performRefresh(baseURL: URL) async throws -> String {
        guard let installationID = readString(KeychainStore.Account.installationID),
              let refreshToken = readString(KeychainStore.Account.refreshToken),
              let sessionID = readString(KeychainStore.Account.sessionID),
              let keyData = readData(KeychainStore.Account.devicePrivateKey) else {
            throw APIError.unauthorized
        }
        let requestID = readString(KeychainStore.Account.pendingRefreshRequestID) ?? UUID().uuidString.lowercased()
        try writeString(requestID, account: KeychainStore.Account.pendingRefreshRequestID)

        let challenge: MobileChallengeResponse = try await post(
            baseURL: baseURL,
            path: "/auth/mobile/token/refresh/challenge",
            body: MobileRefreshChallengeRequest(installationId: installationID, sessionId: sessionID)
        )
        let message = [
            "timia-mobile-refresh",
            challenge.challengeId,
            challenge.nonce,
            installationID,
            sessionID,
            requestID,
            sha256(refreshToken),
        ].joined(separator: "\n")
        let key = try P256.Signing.PrivateKey(rawRepresentation: keyData)
        let signature = try key.signature(for: Data(message.utf8)).derRepresentation.base64EncodedString()
        let response: MobileTokenResponse = try await post(
            baseURL: baseURL,
            path: "/auth/mobile/token/refresh",
            body: MobileRefreshRequest(
                sessionId: sessionID,
                installationId: installationID,
                refreshToken: refreshToken,
                requestId: requestID,
                challengeId: challenge.challengeId,
                nonce: challenge.nonce,
                signature: signature
            )
        )
        try writeString(response.refreshToken, account: KeychainStore.Account.refreshToken)
        try writeString(response.sessionId, account: KeychainStore.Account.sessionID)
        saveAccessToken(
            response.accessToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expiresIn))
        )
        delete(KeychainStore.Account.pendingRefreshRequestID)
        return response.accessToken
    }

    private static func post<Body: Encodable, Response: Decodable>(
        baseURL: URL,
        path: String,
        body: Body
    ) async throws -> Response {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        request.httpBody = try encoder.encode(body)
        let (data, raw) = try await URLSession.shared.data(for: request)
        guard let http = raw as? HTTPURLResponse else { throw APIError.invalidResponse }
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.server(status: http.statusCode, message: "refresh_failed")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Response.self, from: data)
    }

    private static func sha256(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func readData(_ account: String) -> Data? {
        if let data = copyData(account, accessGroup: sharedAccessGroup()) { return data }
        return copyData(account, accessGroup: nil)
    }

    private static func copyString(_ account: String, accessGroup: String?) -> String? {
        guard let data = copyData(account, accessGroup: accessGroup) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func copyData(_ account: String, accessGroup: String?) -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    @discardableResult
    private static func write(_ data: Data, account: String, accessGroup: String?) -> Bool {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        let updates: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updated = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    private static func delete(_ account: String, accessGroup: String?) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        SecItemDelete(query as CFDictionary)
    }
}

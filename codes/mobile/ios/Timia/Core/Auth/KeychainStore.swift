import CryptoKit
import Foundation
import Security

final class KeychainStore: @unchecked Sendable {
    private let service = "online.timia.ios"

    enum Account {
        static let legacyAccessToken = "access-token"
        static let installationID = "mobile-installation-id"
        static let devicePrivateKey = "mobile-device-private-key"
        static let refreshToken = "mobile-refresh-token"
        static let sessionID = "mobile-session-id"
        static let pendingRefreshRequestID = "mobile-refresh-request-id"
    }

    func readString(_ account: String) -> String? {
        guard let data = readData(account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func readData(_ account: String) -> Data? {
        readDataResult(account).data
    }

    func readDataResult(_ account: String) -> (data: Data?, status: OSStatus) {
        if let group = SharedMobileSession.sharedAccessGroup() {
            let shared = readDataResult(account, accessGroup: group)
            if shared.status == errSecSuccess { return shared }
        }
        return readDataResult(account, accessGroup: nil)
    }

    private func readDataResult(_ account: String, accessGroup: String?) -> (data: Data?, status: OSStatus) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return (nil, status) }
        return (result as? Data, status)
    }

    func saveString(
        _ value: String,
        account: String,
        accessibility: CFString = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    ) throws {
        try saveData(Data(value.utf8), account: account, accessibility: accessibility)
    }

    func saveData(
        _ data: Data,
        account: String,
        accessibility: CFString
    ) throws {
        if let group = SharedMobileSession.sharedAccessGroup(),
           saveData(data, account: account, accessibility: accessibility, accessGroup: group) {
            return
        }
        guard saveData(data, account: account, accessibility: accessibility, accessGroup: nil) else {
            throw APIError.transport("无法安全保存登录信息")
        }
    }

    @discardableResult
    private func saveData(
        _ data: Data,
        account: String,
        accessibility: CFString,
        accessGroup: String?
    ) -> Bool {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        let updates: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessibility
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updates as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = accessibility
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    func delete(_ account: String) {
        delete(account, accessGroup: SharedMobileSession.sharedAccessGroup())
        delete(account, accessGroup: SharedMobileSession.legacyAccessGroup())
        delete(account, accessGroup: nil)
    }

    private func delete(_ account: String, accessGroup: String?) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let accessGroup { query[kSecAttrAccessGroup as String] = accessGroup }
        SecItemDelete(query as CFDictionary)
    }

    func deleteAuthentication() {
        delete(Account.legacyAccessToken)
        delete(Account.refreshToken)
        delete(Account.sessionID)
        delete(Account.pendingRefreshRequestID)
        SharedMobileSession.clearAccessToken()
    }
}

actor CredentialManager {
    private struct RefreshSnapshot: Sendable {
        let baseURL: URL
        let installationID: String
        let privateKeyData: Data
        let refreshToken: String
        let sessionID: String
        let requestID: String
    }

    private let baseURL: URL
    private let session: URLSession
    private let keychain: KeychainStore
    private let installationID: String
    private static let deviceKeyMigratedDefaultsKey = "timia.auth.deviceKeyAfterFirstUnlock.v1"

    private var privateKey: P256.Signing.PrivateKey
    /// Set when the signing key exists but could not be read (typically the device is locked
    /// and the key is still `WhenUnlocked`). Do not mint a replacement key in that case.
    private var deviceKeyNeedsReload = false
    private let initializationErrorMessage: String?
    private var accessToken: String?
    private var accessTokenExpiresAt: Date?
    private var refreshToken: String?
    private var sessionID: String?
    private var legacyAccessToken: String?
    private var pendingRefreshRequestID: String?
    private var refreshTask: Task<MobileTokenResponse, Error>?

    init(baseURL: URL, session: URLSession = .shared, keychain: KeychainStore) {
        self.baseURL = baseURL
        self.session = session
        self.keychain = keychain

        var initializationErrorMessage: String?
        if let stored = keychain.readString(KeychainStore.Account.installationID) {
            installationID = stored
        } else {
            let generated = UUID().uuidString.lowercased()
            do {
                try keychain.saveString(generated, account: KeychainStore.Account.installationID)
            } catch {
                initializationErrorMessage = "无法保存设备标识"
            }
            installationID = generated
        }

        // AfterFirstUnlockThisDeviceOnly: a locked-device HealthKit wake must still sign a refresh.
        let keyAccount = KeychainStore.Account.devicePrivateKey
        let keyResult = keychain.readDataResult(keyAccount)
        if keyResult.status == errSecSuccess,
           let rawKey = keyResult.data,
           let storedKey = try? P256.Signing.PrivateKey(rawRepresentation: rawKey) {
            privateKey = storedKey
            if !UserDefaults.standard.bool(forKey: Self.deviceKeyMigratedDefaultsKey) {
                do {
                    try keychain.saveData(
                        storedKey.rawRepresentation,
                        account: keyAccount,
                        accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                    )
                    UserDefaults.standard.set(true, forKey: Self.deviceKeyMigratedDefaultsKey)
                } catch {
                    // Readable for this launch. The next unlocked launch retries the migration.
                }
            }
        } else if keyResult.status == errSecItemNotFound {
            let generated = P256.Signing.PrivateKey()
            do {
                try keychain.saveData(
                    generated.rawRepresentation,
                    account: keyAccount,
                    accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                )
                UserDefaults.standard.set(true, forKey: Self.deviceKeyMigratedDefaultsKey)
            } catch {
                initializationErrorMessage = "无法保存设备密钥"
            }
            privateKey = generated
        } else {
            // Includes errSecInteractionNotAllowed. The existing key must stay put.
            deviceKeyNeedsReload = true
            privateKey = P256.Signing.PrivateKey()
        }
        self.initializationErrorMessage = initializationErrorMessage

        refreshToken = keychain.readString(KeychainStore.Account.refreshToken)
        sessionID = keychain.readString(KeychainStore.Account.sessionID)
        legacyAccessToken = keychain.readString(KeychainStore.Account.legacyAccessToken)
        pendingRefreshRequestID = keychain.readString(KeychainStore.Account.pendingRefreshRequestID)
    }

    var hasRestorableCredential: Bool {
        (refreshToken != nil && sessionID != nil) || legacyAccessToken != nil
    }

    var needsLegacyExchange: Bool {
        refreshToken == nil && legacyAccessToken != nil
    }

    func tokenForRequest() async throws -> String? {
        try requireReady()
        if let accessToken,
           let accessTokenExpiresAt,
           accessTokenExpiresAt.timeIntervalSinceNow > 30 {
            return accessToken
        }
        if refreshToken != nil, sessionID != nil {
            return try await refresh().accessToken
        }
        return legacyAccessToken
    }

    func passwordLogin(email: String, password: String) async throws {
        try requireReady()
        try await registerDeviceIfNeeded()
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let challenge = try await challenge(purpose: "login")
        let message = [
            "timia-mobile-login",
            challenge.challengeId,
            challenge.nonce,
            installationID,
            Self.sha256(normalizedEmail)
        ].joined(separator: "\n")
        let response: MobileTokenResponse = try await post(
            "/auth/mobile/login/password",
            body: MobilePasswordLoginRequest(
                email: normalizedEmail,
                password: password,
                installationId: installationID,
                challengeId: challenge.challengeId,
                nonce: challenge.nonce,
                signature: try signature(for: message)
            )
        )
        try install(response)
    }

    func sendPhoneCode(_ rawPhone: String) async throws -> PhoneCodeResponse {
        try requireReady()
        try await registerDeviceIfNeeded()
        let phone = try PhoneDisplay.normalize(rawPhone)
        return try await post(
            "/auth/mobile/login/phone/code",
            body: PhoneCodeRequest(phone: phone, installationId: installationID)
        )
    }

    func verifyPhoneLogin(
        phone: String,
        code: String,
        challengeId: String,
        nonce: String,
        stepUp: IdentityStepUp? = nil
    ) async throws {
        try requireReady()
        try await registerDeviceIfNeeded()
        let normalized = try PhoneDisplay.normalize(phone)
        let message = [
            "timia-mobile-phone",
            challengeId,
            nonce,
            installationID,
            Self.sha256(normalized),
            Self.sha256(code)
        ].joined(separator: "\n")
        let response: MobileTokenResponse = try await post(
            "/auth/mobile/login/phone/verify",
            body: PhoneLoginRequest(
                phone: normalized,
                code: code,
                installationId: installationID,
                challengeId: challengeId,
                nonce: nonce,
                signature: try signature(for: message)
            ).applying(stepUp)
        )
        try install(response)
    }

    func linkPhoneIdentity(
        phone: String,
        code: String,
        challengeId: String,
        nonce: String,
        stepUp: IdentityStepUp
    ) async throws {
        try requireReady()
        guard let accessToken else { throw APIError.unauthorized }
        try await registerDeviceIfNeeded()
        let normalized = try PhoneDisplay.normalize(phone)
        let message = [
            "timia-mobile-phone",
            challengeId,
            nonce,
            installationID,
            Self.sha256(normalized),
            Self.sha256(code)
        ].joined(separator: "\n")
        let response: MobileTokenResponse = try await post(
            "/auth/mobile/identities/phone",
            body: PhoneLoginRequest(
                phone: normalized,
                code: code,
                installationId: installationID,
                challengeId: challengeId,
                nonce: nonce,
                signature: try signature(for: message)
            ).applying(stepUp),
            bearerToken: accessToken
        )
        try install(response)
    }

    func oauthLogin(
        provider: String,
        code: String,
        redirectURI: String?,
        codeVerifier: String?,
        stepUp: IdentityStepUp? = nil
    ) async throws {
        try requireReady()
        guard provider == "google" || provider == "wechat" else {
            throw APIError.transport("不支持的登录方式")
        }
        try await registerDeviceIfNeeded()
        let challenge = try await challenge(purpose: "oauth")
        let message = [
            "timia-mobile-oauth",
            challenge.challengeId,
            challenge.nonce,
            installationID,
            provider,
            Self.sha256(code)
        ].joined(separator: "\n")
        let response: MobileTokenResponse = try await post(
            "/auth/mobile/login/\(provider)",
            body: OAuthLoginRequest(
                installationId: installationID,
                challengeId: challenge.challengeId,
                nonce: challenge.nonce,
                signature: try signature(for: message),
                idToken: nil,
                code: code,
                redirectUri: redirectURI,
                codeVerifier: codeVerifier
            ).applying(stepUp)
        )
        try install(response)
    }

    func linkOAuthIdentity(
        provider: String,
        code: String,
        redirectURI: String?,
        codeVerifier: String?,
        stepUp: IdentityStepUp
    ) async throws {
        try requireReady()
        guard provider == "google" || provider == "wechat" else {
            throw APIError.transport("不支持的登录方式")
        }
        guard let accessToken else { throw APIError.unauthorized }
        try await registerDeviceIfNeeded()
        let challenge = try await challenge(purpose: "oauth")
        let message = [
            "timia-mobile-oauth",
            challenge.challengeId,
            challenge.nonce,
            installationID,
            provider,
            Self.sha256(code)
        ].joined(separator: "\n")
        let response: MobileTokenResponse = try await post(
            "/auth/mobile/identities/\(provider)",
            body: OAuthLoginRequest(
                installationId: installationID,
                challengeId: challenge.challengeId,
                nonce: challenge.nonce,
                signature: try signature(for: message),
                idToken: nil,
                code: code,
                redirectUri: redirectURI,
                codeVerifier: codeVerifier
            ).applying(stepUp),
            bearerToken: accessToken
        )
        try install(response)
    }

    func exchangeLegacyToken(userID: String) async throws {
        try requireReady()
        guard let legacyAccessToken else { throw APIError.unauthorized }
        try await registerDeviceIfNeeded()
        let challenge = try await challenge(purpose: "exchange")
        let message = [
            "timia-mobile-exchange",
            challenge.challengeId,
            challenge.nonce,
            installationID,
            userID
        ].joined(separator: "\n")
        let response: MobileTokenResponse = try await post(
            "/auth/mobile/token/exchange",
            body: MobileTokenExchangeRequest(
                installationId: installationID,
                challengeId: challenge.challengeId,
                nonce: challenge.nonce,
                signature: try signature(for: message)
            ),
            bearerToken: legacyAccessToken
        )
        try install(response)
    }

    func refresh(force: Bool = false) async throws -> MobileTokenResponse {
        try await SharedMobileSession.withRefreshLock { [self] in
            try await self.refreshLocked(force: force)
        }
    }

    private func refreshLocked(force: Bool) async throws -> MobileTokenResponse {
        try requireReady()
        refreshToken = keychain.readString(KeychainStore.Account.refreshToken)
        sessionID = keychain.readString(KeychainStore.Account.sessionID)
        pendingRefreshRequestID = keychain.readString(KeychainStore.Account.pendingRefreshRequestID)
        if !force, let shared = SharedMobileSession.accessTokenIfFresh(),
           let refreshToken, let sessionID {
            accessToken = shared
            accessTokenExpiresAt = Date().addingTimeInterval(60)
            return MobileTokenResponse(
                accessToken: shared,
                expiresIn: 60,
                refreshToken: refreshToken,
                sessionId: sessionID
            )
        }
        if !force,
           let accessToken,
           let accessTokenExpiresAt,
           accessTokenExpiresAt.timeIntervalSinceNow > 30,
           let refreshToken,
           let sessionID {
            return MobileTokenResponse(
                accessToken: accessToken,
                expiresIn: Int(accessTokenExpiresAt.timeIntervalSinceNow),
                refreshToken: refreshToken,
                sessionId: sessionID
            )
        }
        if let refreshTask { return try await refreshTask.value }
        guard let refreshToken, let sessionID else { throw APIError.unauthorized }

        let requestID = pendingRefreshRequestID ?? UUID().uuidString.lowercased()
        if pendingRefreshRequestID == nil {
            try keychain.saveString(
                requestID,
                account: KeychainStore.Account.pendingRefreshRequestID
            )
            pendingRefreshRequestID = requestID
        }
        let snapshot = RefreshSnapshot(
            baseURL: baseURL,
            installationID: installationID,
            privateKeyData: privateKey.rawRepresentation,
            refreshToken: refreshToken,
            sessionID: sessionID,
            requestID: requestID
        )
        let urlSession = session
        let task = Task {
            try await Self.performRefresh(snapshot: snapshot, session: urlSession)
        }
        refreshTask = task
        do {
            let response = try await task.value
            refreshTask = nil
            try install(response)
            keychain.delete(KeychainStore.Account.pendingRefreshRequestID)
            pendingRefreshRequestID = nil
            return response
        } catch {
            refreshTask = nil
            if case APIError.unauthorized = error {
                clearSession()
            }
            throw error
        }
    }

    func clearSession() {
        accessToken = nil
        accessTokenExpiresAt = nil
        refreshToken = nil
        sessionID = nil
        legacyAccessToken = nil
        pendingRefreshRequestID = nil
        keychain.deleteAuthentication()
    }

    func takeAccessTokenAndClearSession() -> String? {
        let token = accessToken ?? legacyAccessToken
        clearSession()
        return token
    }

    private func registerDeviceIfNeeded() async throws {
        let challenge = try await challenge(purpose: "register")
        let publicKey = privateKey.publicKey.x963Representation.base64EncodedString()
        let message = [
            "timia-device-register",
            challenge.challengeId,
            challenge.nonce,
            installationID,
            Self.sha256(privateKey.publicKey.x963Representation)
        ].joined(separator: "\n")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let _: MobileDeviceResponse = try await post(
            "/auth/mobile/devices/register",
            body: MobileDeviceRegisterRequest(
                installationId: installationID,
                challengeId: challenge.challengeId,
                nonce: challenge.nonce,
                publicKey: publicKey,
                signature: try signature(for: message),
                deviceName: "iOS device",
                osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                appVersion: version
            )
        )
    }

    private func ensureDeviceKeyLoaded() throws {
        guard deviceKeyNeedsReload else { return }
        let account = KeychainStore.Account.devicePrivateKey
        let result = keychain.readDataResult(account)
        if result.status == errSecInteractionNotAllowed {
            throw APIError.transport("设备已锁定，暂时无法刷新登录")
        }
        if result.status == errSecItemNotFound {
            throw APIError.unauthorized
        }
        guard result.status == errSecSuccess,
              let rawKey = result.data,
              let storedKey = try? P256.Signing.PrivateKey(rawRepresentation: rawKey)
        else {
            throw APIError.transport("无法读取设备密钥")
        }
        privateKey = storedKey
        deviceKeyNeedsReload = false
        do {
            try keychain.saveData(
                storedKey.rawRepresentation,
                account: account,
                accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            )
            UserDefaults.standard.set(true, forKey: Self.deviceKeyMigratedDefaultsKey)
        } catch {
            // The in-memory key can sign for this unlock. Migration retries next launch.
        }
    }

    private func requireReady() throws {
        try ensureDeviceKeyLoaded()
        if let initializationErrorMessage {
            throw APIError.transport(initializationErrorMessage)
        }
    }

    private func challenge(purpose: String) async throws -> MobileChallengeResponse {
        try await post(
            "/auth/mobile/devices/challenge",
            body: MobileChallengeRequest(installationId: installationID, purpose: purpose)
        )
    }

    private func signature(for message: String) throws -> String {
        try privateKey.signature(for: Data(message.utf8)).derRepresentation.base64EncodedString()
    }

    private func install(_ response: MobileTokenResponse) throws {
        try keychain.saveString(response.refreshToken, account: KeychainStore.Account.refreshToken)
        do {
            try keychain.saveString(response.sessionId, account: KeychainStore.Account.sessionID)
        } catch {
            keychain.delete(KeychainStore.Account.refreshToken)
            throw error
        }
        keychain.delete(KeychainStore.Account.legacyAccessToken)
        accessToken = response.accessToken
        accessTokenExpiresAt = Date().addingTimeInterval(TimeInterval(response.expiresIn))
        SharedMobileSession.saveAccessToken(response.accessToken, expiresAt: accessTokenExpiresAt ?? Date())
        refreshToken = response.refreshToken
        sessionID = response.sessionId
        legacyAccessToken = nil
    }

    private func post<Body: Encodable & Sendable, Response: Decodable>(
        _ path: String,
        body: Body,
        bearerToken: String? = nil
    ) async throws -> Response {
        try await Self.post(
            baseURL: baseURL,
            session: session,
            path: path,
            body: body,
            bearerToken: bearerToken
        )
    }

    private static func performRefresh(
        snapshot: RefreshSnapshot,
        session: URLSession
    ) async throws -> MobileTokenResponse {
        let challenge: MobileChallengeResponse = try await post(
            baseURL: snapshot.baseURL,
            session: session,
            path: "/auth/mobile/token/refresh/challenge",
            body: MobileRefreshChallengeRequest(
                installationId: snapshot.installationID,
                sessionId: snapshot.sessionID
            )
        )
        let message = [
            "timia-mobile-refresh",
            challenge.challengeId,
            challenge.nonce,
            snapshot.installationID,
            snapshot.sessionID,
            snapshot.requestID,
            sha256(snapshot.refreshToken)
        ].joined(separator: "\n")
        let key = try P256.Signing.PrivateKey(rawRepresentation: snapshot.privateKeyData)
        let signature = try key.signature(for: Data(message.utf8)).derRepresentation.base64EncodedString()
        return try await post(
            baseURL: snapshot.baseURL,
            session: session,
            path: "/auth/mobile/token/refresh",
            body: MobileRefreshRequest(
                sessionId: snapshot.sessionID,
                installationId: snapshot.installationID,
                refreshToken: snapshot.refreshToken,
                requestId: snapshot.requestID,
                challengeId: challenge.challengeId,
                nonce: challenge.nonce,
                signature: signature
            )
        )
    }

    private static func post<Body: Encodable & Sendable, Response: Decodable>(
        baseURL: URL,
        session: URLSession,
        path: String,
        body: Body,
        bearerToken: String? = nil
    ) async throws -> Response {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearerToken {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        request.httpBody = try encoder.encode(body)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            let envelope = try? decoder.decode(MobileErrorEnvelope.self, from: data)
            throw APIError.server(
                status: http.statusCode,
                message: envelope?.detail ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            )
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            throw APIError.invalidResponse
        }
    }

    private static func sha256(_ value: String) -> String {
        sha256(Data(value.utf8))
    }

    private static func sha256(_ value: Data) -> String {
        SHA256.hash(data: value).map { String(format: "%02x", $0) }.joined()
    }
}

private struct MobileErrorEnvelope: Decodable {
    let detail: String?
}

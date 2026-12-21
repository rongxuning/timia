import Foundation
import WidgetKit

@MainActor
final class AppSession: ObservableObject {
    enum State: Equatable {
        case loading
        case signedOut
        case restoreUnavailable(String)
        case signedIn(CurrentUser)
    }

    @Published private(set) var state: State = .loading
    @Published var pendingHomeWidgetLink: HomeWidgetLink?
    private let credentials: CredentialManager
    private let baseURL: URL
    private let fileBaseURL: URL
    private let notificationBaseURL: URL
    lazy var api: APIClient = APIClient(
        baseURL: baseURL,
        credentials: credentials,
        onUnauthorized: { [weak self] in
            Task { @MainActor in await self?.invalidateSession() }
        }
    )
    lazy var fileApi: APIClient = APIClient(
        baseURL: fileBaseURL,
        credentials: credentials,
        onUnauthorized: { [weak self] in
            Task { @MainActor in await self?.invalidateSession() }
        }
    )
    lazy var notificationApi: APIClient = APIClient(
        baseURL: notificationBaseURL,
        credentials: credentials,
        onUnauthorized: { [weak self] in
            Task { @MainActor in await self?.invalidateSession() }
        }
    )
    lazy var files: FilesAPI = FilesAPI(client: fileApi)

    init() {
        let configured = Bundle.main.object(forInfoDictionaryKey: "TIMIA_API_BASE_URL") as? String
        let fileConfigured = Bundle.main.object(forInfoDictionaryKey: "TIMIA_FILE_API_BASE_URL") as? String
        let notificationConfigured = Bundle.main.object(forInfoDictionaryKey: "TIMIA_NOTIFICATION_API_BASE_URL") as? String
        baseURL = URL(string: configured ?? "") ?? URL(string: "http://127.0.0.1:8080/core-service")!
        fileBaseURL = URL(string: fileConfigured ?? "") ?? URL(string: "http://127.0.0.1:8080/file-service")!
        notificationBaseURL = NotificationServiceURL.resolve(
            configured: notificationConfigured,
            apiBaseURL: baseURL
        )
        let keychain = KeychainStore()
        SharedMobileSession.migrateLegacyKeychainIfNeeded()
        HomeWidgetSnapshotStore.saveAPIBaseURL(baseURL)
        if ProcessInfo.processInfo.arguments.contains("-ui-testing") {
            keychain.deleteAuthentication()
        }
        credentials = CredentialManager(baseURL: baseURL, keychain: keychain)
    }

    func restore() async {
        guard await credentials.hasRestorableCredential else {
            state = .signedOut
            return
        }
        state = .loading
        do {
            if await credentials.needsLegacyExchange {
                let me = try await api.request("/auth/me", response: CurrentUser.self)
                try await credentials.exchangeLegacyToken(userID: me.id)
                state = .signedIn(me)
            } else {
                _ = try await credentials.refresh()
                let me = try await api.request("/auth/me", response: CurrentUser.self)
                state = .signedIn(me)
            }
        } catch APIError.unauthorized {
            await invalidateSession()
        } catch {
            state = .restoreUnavailable(error.localizedDescription)
        }
    }

    func login(email: String, password: String) async throws {
        try await credentials.passwordLogin(email: email, password: password)
        let me = try await api.request("/auth/me", response: CurrentUser.self)
        state = .signedIn(me)
    }

    func sendPhoneCode(_ phone: String) async throws -> PhoneCodeResponse {
        try await credentials.sendPhoneCode(phone)
    }

    func loginWithPhone(
        phone: String,
        code: String,
        challengeId: String,
        nonce: String,
        stepUp: IdentityStepUp? = nil
    ) async throws {
        try await credentials.verifyPhoneLogin(
            phone: phone,
            code: code,
            challengeId: challengeId,
            nonce: nonce,
            stepUp: stepUp
        )
        let me = try await api.request("/auth/me", response: CurrentUser.self)
        state = .signedIn(me)
    }

    func linkPhone(
        phone: String,
        code: String,
        challengeId: String,
        nonce: String,
        stepUp: IdentityStepUp
    ) async throws {
        try await credentials.linkPhoneIdentity(
            phone: phone,
            code: code,
            challengeId: challengeId,
            nonce: nonce,
            stepUp: stepUp
        )
        let me = try await api.request("/auth/me", response: CurrentUser.self)
        state = .signedIn(me)
    }

    func loginWithOAuth(
        provider: String,
        code: String,
        redirectURI: String?,
        codeVerifier: String?,
        stepUp: IdentityStepUp? = nil
    ) async throws {
        try await credentials.oauthLogin(
            provider: provider,
            code: code,
            redirectURI: redirectURI,
            codeVerifier: codeVerifier,
            stepUp: stepUp
        )
        let me = try await api.request("/auth/me", response: CurrentUser.self)
        state = .signedIn(me)
    }

    func linkOAuth(
        provider: String,
        code: String,
        redirectURI: String?,
        codeVerifier: String?,
        stepUp: IdentityStepUp
    ) async throws {
        try await credentials.linkOAuthIdentity(
            provider: provider,
            code: code,
            redirectURI: redirectURI,
            codeVerifier: codeVerifier,
            stepUp: stepUp
        )
        let me = try await api.request("/auth/me", response: CurrentUser.self)
        state = .signedIn(me)
    }

    func register(email: String, displayName: String, password: String) async throws {
        _ = try await api.request(
            "/auth/register",
            method: "POST",
            body: RegisterRequest(email: email, displayName: displayName, password: password),
            authenticated: false,
            response: CurrentUser.self
        )
    }

    func updateWeekStartsOn(_ weekStartsOn: Int) async throws {
        let me = try await api.request(
            "/auth/me",
            method: "PATCH",
            body: WeekStartUpdate(weekStartsOn: weekStartsOn),
            response: CurrentUser.self
        )
        TimiaWeekCalendar.adopt(me.weekStartsOn)
        state = .signedIn(me)
    }

    func updateShowLunarCalendar(_ showLunarCalendar: Bool) async throws {
        let me = try await api.request(
            "/auth/me",
            method: "PATCH",
            body: ShowLunarCalendarUpdate(showLunarCalendar: showLunarCalendar),
            response: CurrentUser.self
        )
        state = .signedIn(me)
    }

    func signOut() {
        let pushToken = PushTokenStore.shared.latestToken
        let notifications = notificationApi
        state = .signedOut
        HomeWidgetSnapshotStore.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetSnapshotStore.calendarKind)
        WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetSnapshotStore.todoKind)
        Task { @MainActor in
            if let pushToken {
                try? await NotificationAPI(client: notifications).unregisterDeviceToken(pushToken)
            }
            PushTokenStore.shared.clear()
            await ScreenNotificationManager.shared.stopAndEnd()
            guard let token = await credentials.takeAccessTokenAndClearSession() else { return }
            var request = URLRequest(url: baseURL.appending(path: "/auth/mobile/logout"))
            request.httpMethod = "POST"
            request.timeoutInterval = 10
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: request)
        }
    }

    private func invalidateSession() async {
        await ScreenNotificationManager.shared.stopAndEnd()
        await credentials.clearSession()
        HomeWidgetSnapshotStore.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetSnapshotStore.calendarKind)
        WidgetCenter.shared.reloadTimelines(ofKind: HomeWidgetSnapshotStore.todoKind)
        state = .signedOut
    }
}

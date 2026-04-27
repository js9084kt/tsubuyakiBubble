// BubbleSNSApp.swift

// ★ Release ビルドでは print を完全に無効化（パフォーマンス向上）
#if !DEBUG
@inline(__always)
func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {}
#endif

import SwiftUI
import Combine
import AVKit
import UIKit
import UserNotifications
import Firebase
import FirebaseAnalytics
import FirebaseCrashlytics
import FirebaseFirestore
import AVFoundation
import FirebaseAuth
import GoogleMobileAds
import WidgetKit
import NaturalLanguage
import Translation

/// 折り返しフローレイアウト（最大行数制限付き）
private struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var maxLines: Int = .max

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = computeRows(proposal: proposal, subviews: subviews)
        let limited = Array(rows.prefix(maxLines))
        let height = limited.enumerated().reduce(CGFloat.zero) { acc, pair in
            acc + pair.element.map { subviews[$0].sizeThatFits(.unspecified).height }.max()! + (pair.offset > 0 ? spacing : 0)
        }
        return CGSize(width: proposal.width ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = computeRows(proposal: proposal, subviews: subviews)
        let limited = Array(rows.prefix(maxLines))
        var y = bounds.minY
        for row in limited {
            let rowH = row.map { subviews[$0].sizeThatFits(.unspecified).height }.max() ?? 0
            var x = bounds.minX
            for idx in row {
                let size = subviews[idx].sizeThatFits(.unspecified)
                subviews[idx].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += rowH + spacing
        }
    }

    private func computeRows(proposal: ProposedViewSize, subviews: Subviews) -> [[Int]] {
        let maxW = proposal.width ?? .infinity
        var rows: [[Int]] = [[]]
        var x: CGFloat = 0
        for (i, sub) in subviews.enumerated() {
            let size = sub.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].isEmpty && x + size.width > maxW {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append(i)
            x += size.width + spacing
        }
        return rows
    }
}

private enum OverlayStyle {
    static let modalScrimOpacity: Double = 0.60
}

private struct ModalScrimLayer: View {
    var body: some View {
        Color.black.opacity(OverlayStyle.modalScrimOpacity)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

private struct SharedOverlayBackdrop<Effects: View>: View {
    @ViewBuilder var effects: () -> Effects

    var body: some View {
        ZStack {
            ModalScrimLayer()
            effects()
        }
    }
}

private func unifiedSelectionText(_ selected: Bool) -> Color {
    .white.opacity(selected ? 1.0 : 0.78)
}

private func unifiedSelectionFill(_ selected: Bool) -> Color {
    Color.white.opacity(selected ? 0.34 : 0.08)
}

private func unifiedSelectionStroke(_ selected: Bool) -> Color {
    Color.white.opacity(selected ? 0.88 : 0.14)
}

private func unifiedSelectionShadow(_ selected: Bool) -> Color {
    Color.white.opacity(selected ? 0.18 : 0.0)
}

private func mergedOrderedTags(_ groups: [[String]], preferredOrder: [String] = []) -> [String] {
    let flattened = groups.flatMap { $0 }
    guard !flattened.isEmpty else { return [] }

    let available = Set(flattened)
    var seen = Set<String>()
    var result: [String] = []

    for tag in preferredOrder where available.contains(tag) {
        if seen.insert(tag).inserted {
            result.append(tag)
        }
    }

    for tag in flattened where seen.insert(tag).inserted {
        result.append(tag)
    }

    return result
}

#if DEBUG
private func debugLog(_ message: String) {
    NSLog("%@", message)
}
#endif

private struct CachedBubbleTranslation: Equatable {
    let text: String
    let sourceLanguageCode: String
}

enum AnalyticsService {
    static func configure() {
        let uid = UserManager.shared.userId
        Analytics.setUserID(uid)
        Crashlytics.crashlytics().setUserID(uid)
        setAuthState(Auth.auth().currentUser == nil ? "anonymous" : "signed_in")
#if DEBUG
        debugLog("[Analytics] configure userId=\(uid)")
#endif
    }

    static func setUserID(_ id: String?) {
        Analytics.setUserID(id)
        Crashlytics.crashlytics().setUserID(id ?? "")
#if DEBUG
        debugLog("[Analytics] setUserID=\(id ?? "nil")")
#endif
    }

    static func setAuthState(_ state: String) {
        Analytics.setUserProperty(state, forName: "auth_state")
        // クラッシュ調査用にも保持（どのユーザー状態で落ちたかを追える）
        Crashlytics.crashlytics().setCustomValue(state, forKey: "auth_state")
#if DEBUG
        debugLog("[Analytics] setAuthState=\(state)")
#endif
    }

    /// 非致命エラーとして Crashlytics に送る（クラッシュはさせず、管理画面で集計）
    static func recordNonFatal(_ error: Error, context: [String: Any] = [:]) {
        var userInfo: [String: Any] = error is NSError ? (error as NSError).userInfo : [:]
        for (k, v) in context { userInfo[k] = v }
        let wrapped = NSError(
            domain: (error as NSError).domain,
            code: (error as NSError).code,
            userInfo: userInfo
        )
        Crashlytics.crashlytics().record(error: wrapped)
#if DEBUG
        debugLog("[Crashlytics] record nonFatal \(wrapped.domain)#\(wrapped.code) \(userInfo)")
#endif
    }

    static func log(_ name: String, parameters: [String: Any] = [:]) {
        Analytics.logEvent(name, parameters: parameters)
#if DEBUG
        debugLog("[Analytics] logEvent name=\(name) params=\(parameters)")
#endif
    }

    static func appLaunch() {
        log("app_launch")
    }

    static func onboardingStarted() {
        log("onboarding_started")
    }

    static func onboardingStepViewed(_ step: String) {
        log("onboarding_step_viewed", parameters: ["step": step])
    }

    static func onboardingCompleted() {
        log("onboarding_completed")
    }

    static func postSheetOpened() {
        log("post_sheet_opened")
    }

    static func postSubmitted(length: Int) {
        log("post_submitted", parameters: [
            "length": length,
            "length_bucket": lengthBucket(length)
        ])
    }

    static func bubbleOpened(isMine: Bool) {
        log("bubble_opened", parameters: ["source": isMine ? "mine" : "others"])
    }

    static func paywallViewed(source: String) {
        log("paywall_viewed", parameters: ["source": source])
    }

    /// SwiftUI の View が表示されたタイミングで記録する画面表示イベント。
    /// Firebase Analytics 標準の screen_view を、パラメータ形式を合わせて発火。
    static func screenView(_ name: String, params extra: [String: Any] = [:]) {
        var params: [String: Any] = [
            AnalyticsParameterScreenName: name,
            AnalyticsParameterScreenClass: name
        ]
        for (k, v) in extra { params[k] = v }
        log(AnalyticsEventScreenView, parameters: params)
    }

    /// 背景テーマ変更（手動選択・ランダムボタン・ウィジェット由来など）
    static func backgroundChanged(to rawValue: String, source: String) {
        log("background_changed", parameters: [
            "background": rawValue,
            "source": source   // "manual", "random_button", "daily_random", "widget_url"
        ])
    }

    private static func lengthBucket(_ length: Int) -> String {
        switch length {
        case 0..<20: return "0_19"
        case 20..<50: return "20_49"
        case 50..<100: return "50_99"
        case 100..<150: return "100_149"
        default: return "150_plus"
        }
    }
}

/// 画面表示イベントを `.onAppear` で記録する View 修飾子。
/// 使い方: `SomeView().trackScreen("settings")`
extension View {
    func trackScreen(_ name: String, params: [String: Any] = [:]) -> some View {
        self.onAppear { AnalyticsService.screenView(name, params: params) }
    }
}

enum DailyReminderNotifications {
    static let reminderID = "daily_whisper_20"

    static func configureDaily8PMReminder() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                scheduleDaily8PMReminder(on: center)
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                    guard granted else { return }
                    scheduleDaily8PMReminder(on: center)
                }
            case .denied:
                break
            @unknown default:
                break
            }
        }
    }

    private static func scheduleDaily8PMReminder(on center: UNUserNotificationCenter) {
        center.removePendingNotificationRequests(withIdentifiers: [reminderID])

        let content = UNMutableNotificationContent()
        content.title = L.reminderTitle
        content.body = L.reminderBody
        content.sound = .default

        var components = DateComponents()
        components.hour = 20
        components.minute = 0

        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: reminderID, content: content, trigger: trigger)
        center.add(request)
    }
}

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        FirebaseApp.configure()
#if DEBUG
        let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist") ?? "nil"
        let plist = NSDictionary(contentsOfFile: plistPath)
        debugLog("[Firebase] GoogleService-Info path=\(plistPath)")
        debugLog("[Firebase] projectID=\(FirebaseApp.app()?.options.projectID ?? "nil") googleAppID=\(FirebaseApp.app()?.options.googleAppID ?? "nil") bundleID=\(Bundle.main.bundleIdentifier ?? "nil")")
        debugLog("[Firebase] plist PROJECT_ID=\((plist?["PROJECT_ID"] as? String) ?? "nil") GOOGLE_APP_ID=\((plist?["GOOGLE_APP_ID"] as? String) ?? "nil") IS_ANALYTICS_ENABLED=\((plist?["IS_ANALYTICS_ENABLED"] as? Bool).map(String.init) ?? "nil")")
#endif
        AnalyticsService.configure()
        AnalyticsService.appLaunch()

        // AdMob初期化
        MobileAds.shared.start(completionHandler: nil)

        // Firestore: オフラインでも再起動後に残るように（既定でONですが明示）
        let settings = FirestoreSettings()
        settings.isPersistenceEnabled = true
        Firestore.firestore().settings = settings

        // 低レイテンシ系（既存）
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        // デバッグ実行時のアンダーラン（ざらつき）を避けるため、安定寄りにする
        try? session.setPreferredSampleRate(44_100)
        try? session.setPreferredIOBufferDuration(0.023)
        try? session.setActive(true)
        SFXManager.shared.prime()

        // ★ 匿名サインイン（初回のみ）。完了後にUserManagerへuidを反映
        if Auth.auth().currentUser == nil {
            Auth.auth().signInAnonymously { result, error in
                if let error = error {
                    print("Anonymous sign-in failed:", error)
                    return
                }
                if let uid = result?.user.uid {
                    UserManager.shared.setAuthUID(uid)
                    NotificationCenter.default.post(name: .authReady, object: nil)
                }
            }
        } else {
            UserManager.shared.setAuthUID(Auth.auth().currentUser!.uid)
            NotificationCenter.default.post(name: .authReady, object: nil)
        }
        // AppDelegate.application(_:didFinishLaunching:) の最後で
        GlobalWarmup.run()
        return true
    }
}

extension Notification.Name { static let authReady = Notification.Name("authReady") }
import Foundation
import AuthenticationServices
import CryptoKit
import UIKit
import FirebaseAuth

import Foundation
import AuthenticationServices
import CryptoKit
import FirebaseAuth

enum AppleAuthMode { case signIn }

final class AppleAuth: NSObject {
    private var currentNonce: String?
    private var mode: AppleAuthMode = .signIn
    private var completion: ((Result<AuthDataResult, Error>) -> Void)?

    func start(mode: AppleAuthMode, completion: @escaping (Result<AuthDataResult, Error>) -> Void) {
        self.mode = mode
        self.completion = completion

        let nonce = randomNonceString()
        currentNonce = nonce

        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = sha256(nonce)

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        controller.performRequests()
    }
}

extension AppleAuth: ASAuthorizationControllerDelegate {
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard
            let appleIDCredential = authorization.credential as? ASAuthorizationAppleIDCredential,
            let identityTokenData = appleIDCredential.identityToken,
            let identityToken = String(data: identityTokenData, encoding: .utf8),
            let nonce = currentNonce
        else {
            print("❌ [AppleAuth] トークン取得に失敗しました")
            completion?(.failure(NSError(domain: "AppleAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: L.authInfoUnavailable])))
            return
        }

        print("✅ [AppleAuth] Apple ID認証成功、Firebaseにサインイン中...")

        let credential = OAuthProvider.appleCredential(
            withIDToken: identityToken,
            rawNonce: nonce,
            fullName: appleIDCredential.fullName // nil可。氏名スコープ未許可でも問題なし
        )

        Auth.auth().signIn(with: credential) { result, error in
            if let error = error {
                print("❌ [AppleAuth] Firebase サインイン失敗: \(error.localizedDescription)")
                let userFriendlyError = NSError(
                    domain: "AppleAuth",
                    code: (error as NSError).code,
                    userInfo: [NSLocalizedDescriptionKey: L.signInFailedNetwork]
                )
                self.completion?(.failure(userFriendlyError))
                return
            }
            print("✅ [AppleAuth] Firebase サインイン成功")
            AuthState.shared.refresh()
            if let result = result { self.completion?(.success(result)) }
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        let nsError = error as NSError
        // ユーザーがキャンセルした場合はエラーとして扱わない
        if nsError.domain == ASAuthorizationError.errorDomain &&
           nsError.code == ASAuthorizationError.canceled.rawValue {
            print("ℹ️ [AppleAuth] ユーザーがキャンセルしました")
            // キャンセルは特別なエラーコードで返す（UI側で判別可能にする）
            completion?(.failure(NSError(domain: "AppleAuth", code: -999, userInfo: [NSLocalizedDescriptionKey: L.cancelled])))
            return
        }

        print("❌ [AppleAuth] 認証エラー: \(error.localizedDescription)")
        let userFriendlyError = NSError(
            domain: "AppleAuth",
            code: nsError.code,
            userInfo: [NSLocalizedDescriptionKey: L.appleSignInFailed]
        )
        completion?(.failure(userFriendlyError))
    }
}

extension AppleAuth: ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first ?? UIWindow()
    }
}

// MARK: - Nonce helpers
private func sha256(_ input: String) -> String {
    let inputData = Data(input.utf8)
    let hashed = SHA256.hash(data: inputData)
    return hashed.compactMap { String(format: "%02x", $0) }.joined()
}

private func randomNonceString(length: Int = 32) -> String {
    precondition(length > 0)
    let charset: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
    var result = ""
    var remainingLength = length

    while remainingLength > 0 {
        var randoms = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, randoms.count, &randoms)
        randoms.forEach { random in
            if remainingLength == 0 { return }
            if random < charset.count {
                result.append(charset[Int(random)])
                remainingLength -= 1
            }
        }
    }
    return result
}
// AuthState.swift（新規）
import Foundation
import FirebaseAuth
import Combine

import Foundation
import FirebaseAuth
import Combine

import Foundation
import Combine
import FirebaseAuth


import Foundation
import Security

enum KeychainHelper {
    static func set(_ data: Data, for key: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier ?? "app.lock.service",
            kSecAttrAccount as String: key,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)
        return status == errSecSuccess
    }

    static func get(for key: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier ?? "app.lock.service",
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete(for key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Bundle.main.bundleIdentifier ?? "app.lock.service",
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

import SwiftUI
import AuthenticationServices

import SwiftUI
import AuthenticationServices
import FirebaseAuth

struct SignInWithAppleButtonView: View {
    let mode: AppleAuthMode
    var onTap: (() -> Void)?  // ★ タップ時（認証ダイアログ表示直前）のコールバック
    var onDone: ((Result<AuthDataResult, Error>) -> Void)?

    var body: some View {
        SignInWithAppleButton(
            .signIn,
            onRequest: { request in
                // ★ タップ時にコールバック（IDを保存するため）
                onTap?()
                // nonceを生成してリクエストに設定
                let nonce = AppleAuthHelper.randomNonceString()
                AppleAuthHelper.currentNonce = nonce
                request.requestedScopes = [.fullName, .email]
                request.nonce = AppleAuthHelper.sha256(nonce)
            },
            onCompletion: { result in
                switch result {
                case .success(let authorization):
                    handleAuthorization(authorization)
                case .failure(let error):
                    let nsError = error as NSError
                    // ユーザーがキャンセルした場合は無視
                    if nsError.domain == ASAuthorizationError.errorDomain &&
                       nsError.code == ASAuthorizationError.canceled.rawValue {
                        print("ℹ️ Apple Sign In: ユーザーがキャンセルしました")
                        return
                    }
                    print("❌ Apple Sign In Error: \(error.localizedDescription)")
                    let userFriendlyError = NSError(
                        domain: "AppleAuth",
                        code: nsError.code,
                        userInfo: [NSLocalizedDescriptionKey: L.appleSignInFailedNetwork]
                    )
                    onDone?(.failure(userFriendlyError))
                }
            }
        )
        .signInWithAppleButtonStyle(.white)
        .frame(height: 44)
    }

    private func handleAuthorization(_ authorization: ASAuthorization) {
        guard
            let appleIDCredential = authorization.credential as? ASAuthorizationAppleIDCredential,
            let identityTokenData = appleIDCredential.identityToken,
            let identityToken = String(data: identityTokenData, encoding: .utf8),
            let nonce = AppleAuthHelper.currentNonce
        else {
            print("❌ トークン取得に失敗")
            onDone?(.failure(NSError(domain: "AppleAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: L.authInfoUnavailable])))
            return
        }

        print("✅ Apple認証成功、Firebaseに接続中...")

        let credential = OAuthProvider.appleCredential(
            withIDToken: identityToken,
            rawNonce: nonce,
            fullName: appleIDCredential.fullName
        )

        // ★ signIn完了でlistenerが発火しても authReady を出さない（移行完了後に手動発行）
        AuthState.shared.suppressAuthReady = true
        let complete: (AuthDataResult?, Error?) -> Void = { result, error in
            if let error = error {
                AuthState.shared.suppressAuthReady = false
                print("❌ Firebase サインイン失敗: \(error.localizedDescription)")
                let userFriendlyError = NSError(
                    domain: "AppleAuth",
                    code: (error as NSError).code,
                    userInfo: [NSLocalizedDescriptionKey: L.signInFailedNetwork]
                )
                onDone?(.failure(userFriendlyError))
                return
            }
            print("✅ Firebase サインイン成功")
            if let result = result {
                // ★ refresh/setAuthUID は handleAppleResult 側で移行後に呼ぶ
                onDone?(.success(result))
            }
        }

        if let current = Auth.auth().currentUser, current.isAnonymous {
            let previousUID = current.uid
            current.link(with: credential) { result, error in
                if let nsErr = error as NSError?,
                   nsErr.code == AuthErrorCode.credentialAlreadyInUse.rawValue {
                    // Apple ID が既に別 UID に紐付いている。
                    // 呼び出し側でマージ確認ダイアログ → AccountMergeService を走らせる。
                    let updatedCred = nsErr.userInfo[AuthErrorUserInfoUpdatedCredentialKey] as? AuthCredential
                    var merged = nsErr.userInfo
                    merged["previousUID"] = previousUID
                    if let uc = updatedCred {
                        merged["updatedCredential"] = uc
                    }
                    merged[NSLocalizedDescriptionKey] = "credentialAlreadyInUse"
                    let conflictErr = NSError(
                        domain: "AppleAuthMergeRequired",
                        code: nsErr.code,
                        userInfo: merged
                    )
                    AuthState.shared.suppressAuthReady = false
                    onDone?(.failure(conflictErr))
                } else {
                    complete(result, error)
                }
            }
        } else {
            Auth.auth().signIn(with: credential, completion: complete)
        }
    }
}

// MARK: - Apple Auth Helper
enum AppleAuthHelper {
    static var currentNonce: String?

    static func randomNonceString(length: Int = 32) -> String {
        precondition(length > 0)
        let charset: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var remainingLength = length

        while remainingLength > 0 {
            var randoms = [UInt8](repeating: 0, count: 16)
            _ = SecRandomCopyBytes(kSecRandomDefault, randoms.count, &randoms)
            randoms.forEach { random in
                if remainingLength == 0 { return }
                if random < charset.count {
                    result.append(charset[Int(random)])
                    remainingLength -= 1
                }
            }
        }
        return result
    }

    static func sha256(_ input: String) -> String {
        let inputData = Data(input.utf8)
        let hashed = SHA256.hash(data: inputData)
        return hashed.compactMap { String(format: "%02x", $0) }.joined()
    }
}
import SwiftUI
import LocalAuthentication

// 追加 import
import AuthenticationServices
import FirebaseAuth
final class AppLockManager: ObservableObject {
    static let shared = AppLockManager()

    @Published var isLockEnabled: Bool
    @Published var isLocked: Bool

    private let passcodeKey = "app_lock_passcode"
    private let lockEnabledKey = "app_lock_enabled"

    private init() {
        self.isLockEnabled = UserDefaults.standard.bool(forKey: lockEnabledKey)
        self.isLocked = false
    }

    // 有効/無効
    func enableLock(_ enabled: Bool) {
        isLockEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: lockEnabledKey)
        if !enabled {
            // 無効化時はパスコードも削除（仕様に応じて残してもOK）
            KeychainHelper.delete(for: passcodeKey)
            isLocked = false
        }
    }

    // 既にパスコードがあるか
    func hasPasscode() -> Bool {
        KeychainHelper.get(for: passcodeKey) != nil
    }

    // 保存（4〜8桁の数字）
    func savePasscode(_ code: String) -> Bool {
        guard code.count >= 4, code.count <= 8, code.allSatisfy(\.isNumber) else { return false }
        let ok = KeychainHelper.set(Data(code.utf8), for: passcodeKey)
        if isLockEnabled && ok {
            // ここではロック状態は変えない（挙動は呼び出し側で制御）
        }
        return ok
    }

    // 照合
    func verify(_ code: String) -> Bool {
        guard let data = KeychainHelper.get(for: passcodeKey),
              let stored = String(data: data, encoding: .utf8) else { return false }
        return secureCompare(stored, code)
    }

    // 必要ならロック
    func lockIfNeeded() {
        guard isLockEnabled, hasPasscode() else {
            isLocked = false
            return
        }
        isLocked = true
    }

    func lock()   { isLocked = true }
    func unlock() { isLocked = false }

    func appDidBecomeActive() { lockIfNeeded() }

    // タイミング攻撃耐性のある比較
    private func secureCompare(_ a: String, _ b: String) -> Bool {
        let lhs = Array(a.utf8)
        let rhs = Array(b.utf8)
        guard lhs.count == rhs.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<lhs.count { diff |= lhs[i] ^ rhs[i] }
        return diff == 0
    }
}

import SwiftUI

struct NumpadView: View {
    let onTap: (Int) -> Void
    let onDelete: () -> Void

    private let layout = [
        [1,2,3],
        [4,5,6],
        [7,8,9],
    ]

    var body: some View {
        VStack(spacing: 16) {
            ForEach(layout, id: \.self) { row in
                HStack(spacing: 16) {
                    ForEach(row, id: \.self) { n in
                        Button { onTap(n) } label: {
                            Text("\(n)")
                                .font(.title)
                                .frame(maxWidth: .infinity, minHeight: 60)
                                .foregroundColor(.black) // 黒文字
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.black, lineWidth: 1)
                                )
                        }
                    }
                }
            }
            HStack(spacing: 16) {
                Spacer().frame(maxWidth: .infinity, minHeight: 60)
                Button { onTap(0) } label: {
                    Text("0")
                        .font(.title)
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .foregroundColor(.black)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.black, lineWidth: 1)
                        )
                }
                Button {
                    onDelete()
                } label: {
                    Image(systemName: "delete.left")
                        .font(.title2)
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .foregroundColor(.black)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(Color.black, lineWidth: 1)
                        )
                }
            }
        }
    }
}

import SwiftUI
extension UIApplication {
    func hideKeyboard() {
        sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
struct LockScreenView: View {
    @ObservedObject var lock = AppLockManager.shared
    @State private var input = ""
    @State private var errorShake = false

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            VStack(spacing: 24) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 40, weight: .bold))
                    .foregroundColor(.black)

                Text(L.enterPasscode)
                    .font(.headline)
                    .foregroundColor(.black)

                HStack(spacing: 12) {
                    ForEach(0..<4, id: \.self) { i in
                        Circle()
                            .fill(i < input.count ? Color.black : Color.black.opacity(0.2))
                            .frame(width: 14, height: 14)
                    }
                }
                .modifier(Shake(animatableData: errorShake ? 1 : 0))

                // ここはボタン実装の NumpadView（TextField を使わない）
                NumpadView { n in
                    if input.count < 8 { input.append("\(n)") }
                    if input.count >= 4 { tryVerify() }
                } onDelete: {
                    guard !input.isEmpty else { return }
                    _ = input.removeLast()
                }
                .tint(.black)
            }
            .padding(32)
        }
        // 出た瞬間に閉じる（前画面がキーボード出していても消える）
        .onAppear {
            UIApplication.shared.hideKeyboard()
            AnalyticsService.screenView("lock_screen")
        }
        // 「キーボードが出そうになったら即消す」バリア
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            UIApplication.shared.hideKeyboard()
        }
        // 画面復帰時も念押し
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            UIApplication.shared.hideKeyboard()
        }
        // これはレイアウト用（隠す効果はないが、キーボードが出てもUIがズレない）
        .ignoresSafeArea(.keyboard)
    }

    private func tryVerify() {
        if AppLockManager.shared.verify(input) {
            SFXManager.shared.playMenuClose()
            AppLockManager.shared.unlock()
        } else {
            withAnimation(.default) { errorShake = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { errorShake = false }
            input = ""
        }
    }
}

// ● パスコード新規設定/変更
struct PasscodeSetupView: View {
    enum Step { case enter, confirm(String) }

    @Environment(\.dismiss) private var dismiss
    @State private var step: Step = .enter
    @State private var input: String = ""
    @State private var hint: String = L.passcodeNewHint

    var body: some View {
        NavigationView {
            VStack(spacing: 18) {
                Text(hint).font(.headline)

                HStack(alignment: .top, spacing: 8) {
                    ForEach(0..<max(4, input.count), id: \.self) { i in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(i < input.count ? Color.black : Color.gray.opacity(0.2))
                            .frame(width: 20, height: 10)
                    }
                }

                NumpadView { n in
                    if input.count < 4 { input.append("\(n)") }
                } onDelete: {
                    guard !input.isEmpty else { return }
                    _ = input.removeLast()
                }

                Button(L.next) { onNext() }
                    .buttonStyle(.borderedProminent)
                    .tint(.black) // ← 黒背景に白文字
                    .foregroundColor(.white)
                    .disabled(!(4...8).contains(input.count))
                    .padding(.top, 8)
            }
            .padding()
            .navigationTitle(L.passcodeSetup)

        }
        .trackScreen("passcode_setup")
    }

    private func onNext() {
        switch step {
        case .enter:
            step = .confirm(input)
            input = ""
            hint = L.passcodeConfirmHint
        case .confirm(let first):
            guard input == first else {
                input = ""
                hint = L.passcodeMismatch
                step = .enter
                return
            }
            if AppLockManager.shared.savePasscode(first) {
                AppLockManager.shared.enableLock(true)
                dismiss()
            }
        }
    }
}

// ちょい揺れアニメーション
struct Shake: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        let translation = 8 * sin(animatableData * .pi * 4)
        return ProjectionTransform(CGAffineTransform(translationX: translation, y: 0))
    }
}
// ほんのり小さめのタップハプティクス
@inline(__always)
private func softTapHaptic() {
    let generator = UIImpactFeedbackGenerator(style: .heavy)
    generator.prepare()
    generator.impactOccurred(intensity: 1.0) // 最大強度
}

private enum DefaultsKey {
    static let shapeType     = "user_shapeType"
    static let bubbleColor   = "user_bubbleColor"
    static let background    = "user_backgroundType"
    static let bgmVolume     = "user_bgmVolume"
    static let sfxVolume     = "user_sfxVolume"
    static let bgmMuted      = "user_bgmMuted"     // ← 追加
    static let sfxMuted      = "user_sfxMuted"     // ← 追加
    static let messageSpeed  = "user_messageSpeed"
    static let maxBubbleCount = "maxBubbleCount"
    static let appLanguage   = "user_appLanguage"
    static let appLanguageManuallySet = "user_appLanguageManuallySet"
    static let themeAccent = "user_themeAccent"
    static let isRandomShape = "user_isRandomShape"
    static let isRandomBackground = "user_isRandomBackground"
    static let lastRandomDate = "user_lastRandomDate"
    static let bubblePeekEnabled = "user_bubblePeekEnabled"
    static let lastPostCardShownAt = "user_lastPostCardShownAt"
    static let reviewForegroundCount = "review_foregroundCount"
    /// 背景テーマ手動変更の累計回数（リワード広告の表示タイミング判定に使用）
    static let backgroundChangeCount = "user_backgroundChangeCount"
    static let reviewLastForegroundDate = "review_lastForegroundDate"
    static let reviewCompleted = "review_reviewCompleted"
}

// MARK: - 言語設定
enum AppLanguage: String, CaseIterable, Identifiable {
    case ja = "ja"
    case en = "en"
    case zhHans = "zh-Hans"
    case zhHant = "zh-Hant"
    case ko = "ko"
    case es = "es"
    case fr = "fr"
    case de = "de"
    case ptBR = "pt-BR"
    case it = "it"
    case th = "th"
    case id = "id"
    case vi = "vi"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ja: return "日本語"
        case .en: return "English"
        case .zhHans: return "简体中文"
        case .zhHant: return "繁體中文"
        case .ko: return "한국어"
        case .es: return "Español"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .ptBR: return "Português (Brasil)"
        case .it: return "Italiano"
        case .th: return "ไทย"
        case .id: return "Bahasa Indonesia"
        case .vi: return "Tiếng Việt"
        }
    }

    var localeIdentifier: String {
        switch self {
        case .ja: return "ja_JP"
        case .en: return "en_US"
        case .zhHans: return "zh_CN"
        case .zhHant: return "zh_TW"
        case .ko: return "ko_KR"
        case .es: return "es_ES"
        case .fr: return "fr_FR"
        case .de: return "de_DE"
        case .ptBR: return "pt_BR"
        case .it: return "it_IT"
        case .th: return "th_TH"
        case .id: return "id_ID"
        case .vi: return "vi_VN"
        }
    }

    var usesLatinTypography: Bool {
        switch self {
        case .ja, .zhHans, .zhHant, .ko, .th:
            return false
        default:
            return true
        }
    }

    static var current: AppLanguage {
        if UserDefaults.standard.bool(forKey: DefaultsKey.appLanguageManuallySet),
           let saved = UserDefaults.standard.string(forKey: DefaultsKey.appLanguage) {
            return fromStored(saved) ?? defaultLanguage
        }
        return deviceLanguage
    }

    static func fromStored(_ raw: String?) -> AppLanguage? {
        guard let raw else { return nil }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "ja", "jp", "japanese", "日本語":
            return .ja
        case "en", "english", "英語":
            return .en
        case "zh-hans", "zh_cn", "zh-cn", "simplified chinese", "简体中文":
            return .zhHans
        case "zh-hant", "zh_tw", "zh-tw", "traditional chinese", "繁體中文", "繁体中文":
            return .zhHant
        case "ko", "kr", "korean", "한국어":
            return .ko
        case "es", "español", "spanish":
            return .es
        case "fr", "français", "french":
            return .fr
        case "de", "deutsch", "german":
            return .de
        case "pt-br", "pt_br", "portuguese", "português", "português (brasil)":
            return .ptBR
        case "it", "italiano", "italian":
            return .it
        case "th", "thai", "ไทย":
            return .th
        case "id", "bahasa indonesia", "indonesian":
            return .id
        case "vi", "tiếng việt", "vietnamese":
            return .vi
        default:
            return AppLanguage(rawValue: normalized)
        }
    }

    static var deviceLanguage: AppLanguage {
        let preferred = Locale.preferredLanguages.first ?? "en"
        let lower = preferred.lowercased()
        if lower.hasPrefix("ja") { return .ja }
        if lower.hasPrefix("zh-hans") || lower.hasPrefix("zh-cn") { return .zhHans }
        if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") { return .zhHant }
        if lower.hasPrefix("ko") { return .ko }
        if lower.hasPrefix("es") { return .es }
        if lower.hasPrefix("fr") { return .fr }
        if lower.hasPrefix("de") { return .de }
        if lower.hasPrefix("pt-br") || lower == "pt" { return .ptBR }
        if lower.hasPrefix("it") { return .it }
        if lower.hasPrefix("th") { return .th }
        if lower.hasPrefix("id") { return .id }
        if lower.hasPrefix("vi") { return .vi }
        return .en
    }
    static var defaultLanguage: AppLanguage {
        deviceLanguage
    }
}

// MARK: - ローカライズ文字列
enum L {
    static var lang: AppLanguage { AppLanguage.current }
    static var isEn: Bool { lang != .ja }
    static var prefersLatinTypography: Bool { lang.usesLatinTypography }

    private static func t(
        ja: String,
        en: String,
        _ extras: [AppLanguage: String] = [:]
    ) -> String {
        if let translated = extras[lang] {
            return translated
        }
        return lang == .ja ? ja : en
    }

    // ── 共通ボタン ──
    static var next: String { t(ja: "次へ", en: "Next", [.zhHans: "下一步", .zhHant: "下一步", .ko: "다음", .es: "Siguiente", .fr: "Suivant", .de: "Weiter", .ptBR: "Avançar", .it: "Avanti", .th: "ถัดไป", .id: "Lanjut", .vi: "Tiếp theo"]) }
    static var cancel: String { t(ja: "キャンセル", en: "Cancel", [.zhHans: "取消", .zhHant: "取消", .ko: "취소", .es: "Cancelar", .fr: "Annuler", .de: "Abbrechen", .ptBR: "Cancelar", .it: "Annulla", .th: "ยกเลิก", .id: "Batal", .vi: "Hủy"]) }
    static var save: String { t(ja: "保存", en: "Save", [.zhHans: "保存", .zhHant: "儲存", .ko: "저장", .es: "Guardar", .fr: "Enregistrer", .de: "Speichern", .ptBR: "Salvar", .it: "Salva", .th: "บันทึก", .id: "Simpan", .vi: "Lưu"]) }
    static var delete: String { t(ja: "削除", en: "Delete", [.zhHans: "删除", .zhHant: "刪除", .ko: "삭제", .es: "Eliminar", .fr: "Supprimer", .de: "Löschen", .ptBR: "Excluir", .it: "Elimina", .th: "ลบ", .id: "Hapus", .vi: "Xóa"]) }
    static var close: String { t(ja: "閉じる", en: "Close", [.zhHans: "关闭", .zhHant: "關閉", .ko: "닫기", .es: "Cerrar", .fr: "Fermer", .de: "Schließen", .ptBR: "Fechar", .it: "Chiudi", .th: "ปิด", .id: "Tutup", .vi: "Đóng"]) }
    static var ok: String { "OK" }
    static var error: String { t(ja: "エラー", en: "Error", [.zhHans: "错误", .zhHant: "錯誤", .ko: "오류", .es: "Error", .fr: "Erreur", .de: "Fehler", .ptBR: "Erro", .it: "Errore", .th: "ข้อผิดพลาด", .id: "Galat", .vi: "Lỗi"]) }
    static var remove: String { t(ja: "解除", en: "Remove", [.zhHans: "移除", .zhHant: "移除", .ko: "해제", .es: "Quitar", .fr: "Retirer", .de: "Entfernen", .ptBR: "Remover", .it: "Rimuovi", .th: "เอาออก", .id: "Hapus", .vi: "Gỡ"]) }
    static var retry: String { t(ja: "再試行", en: "Retry", [.zhHans: "重试", .zhHant: "重試", .ko: "다시 시도", .es: "Reintentar", .fr: "Réessayer", .de: "Erneut versuchen", .ptBR: "Tentar novamente", .it: "Riprova", .th: "ลองอีกครั้ง", .id: "Coba lagi", .vi: "Thử lại"]) }
    static var postFailedTitle: String { t(ja: "投稿できませんでした", en: "Post failed", [.zhHans: "发布失败", .zhHant: "發布失敗", .ko: "게시에 실패했어요", .es: "No se pudo publicar", .fr: "Échec de la publication", .de: "Senden fehlgeschlagen", .ptBR: "Falha ao publicar", .it: "Pubblicazione non riuscita", .th: "โพสต์ไม่สำเร็จ", .id: "Gagal memposting", .vi: "Đăng thất bại"]) }
    static var postFailedMessage: String { t(ja: "通信できませんでした。しばらくしてもう一度お試しください。", en: "Check your connection and try again.", [.zhHans: "请检查网络后重试。", .zhHant: "請檢查網路後再試。", .ko: "연결을 확인하고 다시 시도해 주세요.", .es: "Comprueba tu conexión e inténtalo de nuevo.", .fr: "Vérifie ta connexion et réessaie.", .de: "Verbindung prüfen und erneut versuchen.", .ptBR: "Verifique sua conexão e tente novamente.", .it: "Controlla la connessione e riprova.", .th: "ตรวจสอบการเชื่อมต่อและลองอีกครั้ง", .id: "Periksa koneksi dan coba lagi.", .vi: "Kiểm tra kết nối và thử lại."]) }
    static var deleteAccountButton: String { t(ja: "アカウントとデータを削除", en: "Delete Account & Data", [.zhHans: "删除账户与数据", .zhHant: "刪除帳戶與資料", .ko: "계정과 데이터를 삭제", .es: "Eliminar cuenta y datos", .fr: "Supprimer le compte et les données", .de: "Konto und Daten löschen", .ptBR: "Excluir conta e dados", .it: "Elimina account e dati", .th: "ลบบัญชีและข้อมูล", .id: "Hapus akun dan data", .vi: "Xóa tài khoản và dữ liệu"]) }
    static var deleteAccountConfirmTitle: String { t(ja: "アカウントを削除しますか？", en: "Delete account?", [.zhHans: "要删除账户吗？", .zhHant: "要刪除帳戶嗎？", .ko: "계정을 삭제하시겠습니까?", .es: "¿Eliminar cuenta?", .fr: "Supprimer le compte ?", .de: "Konto löschen?", .ptBR: "Excluir conta?", .it: "Eliminare l'account?", .th: "ลบบัญชีหรือไม่?", .id: "Hapus akun?", .vi: "Xóa tài khoản?"]) }
    static var deleteAccountConfirmMessage: String { t(ja: "この操作は取り消せません。投稿したバブル、お気に入り、タグがすべて削除されます。サブスク購入状態はApple ID側に残るので再購入は不要です。", en: "This cannot be undone. All your bubbles, favorites, and tags will be deleted. Your subscription remains on your Apple ID and can be restored.", [.zhHans: "此操作不可撤销。你的所有泡泡、收藏和标签将被删除。订阅状态保留在 Apple ID 中，可恢复。", .zhHant: "此操作無法復原。你所有的泡泡、收藏與標籤將被刪除。訂閱狀態會保留在 Apple ID 中，可還原。", .ko: "되돌릴 수 없어요. 모든 버블, 즐겨찾기, 태그가 삭제됩니다. 구독은 Apple ID에 남아 복원할 수 있어요.", .es: "No se puede deshacer. Se eliminarán todas las burbujas, favoritos y etiquetas. La suscripción permanece en tu Apple ID y puede restaurarse.", .fr: "Action irréversible. Toutes tes bulles, favoris et tags seront supprimés. L'abonnement reste lié à ton Apple ID et peut être restauré.", .de: "Nicht rückgängig zu machen. Alle Blasen, Favoriten und Tags werden gelöscht. Das Abo bleibt bei deiner Apple ID und kann wiederhergestellt werden.", .ptBR: "Não pode ser desfeito. Todas as bolhas, favoritos e tags serão excluídos. A assinatura permanece no seu Apple ID e pode ser restaurada.", .it: "Non reversibile. Bolle, preferiti e tag saranno eliminati. L'abbonamento resta sul tuo Apple ID e può essere ripristinato.", .th: "ไม่สามารถย้อนกลับได้ บับเบิล รายการโปรด และแท็กทั้งหมดจะถูกลบ การสมัครสมาชิกยังอยู่ใน Apple ID และสามารถคืนสภาพได้", .id: "Tidak dapat dibatalkan. Semua gelembung, favorit, dan tag akan dihapus. Langganan tetap di Apple ID dan dapat dipulihkan.", .vi: "Không thể hoàn tác. Tất cả bong bóng, yêu thích và thẻ sẽ bị xóa. Đăng ký vẫn còn trên Apple ID và có thể được khôi phục."]) }
    static var deleteAccountDeleting: String { t(ja: "削除中...", en: "Deleting...", [.zhHans: "删除中...", .zhHant: "刪除中...", .ko: "삭제 중...", .es: "Eliminando...", .fr: "Suppression...", .de: "Wird gelöscht...", .ptBR: "Excluindo...", .it: "Eliminazione...", .th: "กำลังลบ...", .id: "Menghapus...", .vi: "Đang xóa..."]) }
    static var deleteAccountDone: String { t(ja: "アカウントを削除しました", en: "Account deleted", [.zhHans: "账户已删除", .zhHant: "帳戶已刪除", .ko: "계정을 삭제했어요", .es: "Cuenta eliminada", .fr: "Compte supprimé", .de: "Konto gelöscht", .ptBR: "Conta excluída", .it: "Account eliminato", .th: "ลบบัญชีแล้ว", .id: "Akun dihapus", .vi: "Đã xóa tài khoản"]) }
    static var deleteAccountFailed: String { t(ja: "アカウント削除に失敗しました。通信を確認してもう一度お試しください。", en: "Failed to delete account. Check your connection and try again.", [.zhHans: "删除账户失败，请检查网络后重试。", .zhHant: "刪除帳戶失敗，請檢查網路後再試。", .ko: "계정 삭제에 실패했어요. 연결을 확인하고 다시 시도해 주세요.", .es: "No se pudo eliminar la cuenta. Comprueba tu conexión e inténtalo de nuevo.", .fr: "Échec de la suppression. Vérifie ta connexion et réessaie.", .de: "Löschen fehlgeschlagen. Verbindung prüfen und erneut versuchen.", .ptBR: "Falha ao excluir. Verifique sua conexão e tente novamente.", .it: "Eliminazione non riuscita. Controlla la connessione e riprova.", .th: "ลบบัญชีไม่สำเร็จ ตรวจสอบการเชื่อมต่อและลองอีกครั้ง", .id: "Gagal menghapus akun. Periksa koneksi dan coba lagi.", .vi: "Xóa tài khoản thất bại. Kiểm tra kết nối và thử lại."]) }
    static var search: String { t(ja: "検索", en: "Search", [.zhHans: "搜索", .zhHant: "搜尋", .ko: "검색", .es: "Buscar", .fr: "Rechercher", .de: "Suchen", .ptBR: "Buscar", .it: "Cerca", .th: "ค้นหา", .id: "Cari", .vi: "Tìm kiếm"]) }
    static var edit: String { t(ja: "編集", en: "Edit", [.zhHans: "编辑", .zhHant: "編輯", .ko: "편집", .es: "Editar", .fr: "Modifier", .de: "Bearbeiten", .ptBR: "Editar", .it: "Modifica", .th: "แก้ไข", .id: "Edit", .vi: "Chỉnh sửa"]) }
    static var block: String { t(ja: "ブロック", en: "Block", [.zhHans: "屏蔽", .zhHant: "封鎖", .ko: "차단", .es: "Bloquear", .fr: "Bloquer", .de: "Blockieren", .ptBR: "Bloquear", .it: "Blocca", .th: "บล็อก", .id: "Blokir", .vi: "Chặn"]) }

    // ── ロック画面 ──
    static var enterPasscode: String { t(ja: "パスコードを入力", en: "Enter Passcode", [.zhHans: "输入密码", .zhHant: "輸入密碼", .ko: "암호 입력", .es: "Ingresa el código", .fr: "Entrez le code", .de: "Code eingeben", .ptBR: "Digite o código", .it: "Inserisci il codice", .th: "ป้อนรหัสผ่าน", .id: "Masukkan kode sandi", .vi: "Nhập mã khóa"]) }

    // ── 投稿画面 ──
    static var postPlaceholder: String { t(ja: "いま考えていることを書いてみよう…", en: "Write what's on your mind...", [.zhHans: "写下你此刻的想法…", .zhHant: "寫下你此刻的想法…", .ko: "지금 떠오른 생각을 적어보세요…", .es: "Escribe lo que tienes en mente...", .fr: "Écris ce que tu as en tête...", .de: "Schreib auf, was dir gerade durch den Kopf geht...", .ptBR: "Escreva o que está passando pela sua cabeça...", .it: "Scrivi quello che hai in mente...", .th: "เขียนสิ่งที่อยู่ในใจตอนนี้...", .id: "Tulis apa yang sedang kamu pikirkan...", .vi: "Viết điều đang ở trong tâm trí bạn..."]) }
    static var postButton: String { t(ja: "つぶやく", en: "Whisper", [.zhHans: "轻声写下", .zhHant: "輕聲寫下", .ko: "속삭이기", .es: "Susurrar", .fr: "Murmurer", .de: "Flüstern", .ptBR: "Sussurrar", .it: "Sussurra", .th: "กระซิบ", .id: "Berbisik", .vi: "Thì thầm"]) }
    static var hideKeyboard: String { t(ja: "キーボードをしまう", en: "Hide keyboard", [.zhHans: "收起键盘", .zhHant: "收起鍵盤", .ko: "키보드 숨기기", .es: "Ocultar teclado", .fr: "Masquer le clavier", .de: "Tastatur ausblenden", .ptBR: "Ocultar teclado", .it: "Nascondi tastiera", .th: "ซ่อนคีย์บอร์ด", .id: "Sembunyikan keyboard", .vi: "Ẩn bàn phím"]) }

    // ── 設定メニュー ──
    static var settingsTitle: String { t(ja: "設定 / SETUP", en: "Settings", [.zhHans: "设置", .zhHant: "設定", .ko: "설정", .es: "Ajustes", .fr: "Réglages", .de: "Einstellungen", .ptBR: "Configurações", .it: "Impostazioni", .th: "ตั้งค่า", .id: "Pengaturan", .vi: "Cài đặt"]) }
    static var appFeatures: String { t(ja: "アプリの機能", en: "App Features", [.zhHans: "应用功能", .zhHant: "App 功能", .ko: "앱 기능", .es: "Funciones de la app", .fr: "Fonctionnalités", .de: "App-Funktionen", .ptBR: "Recursos do app", .it: "Funzioni dell'app", .th: "ฟีเจอร์ของแอป", .id: "Fitur aplikasi", .vi: "Tính năng ứng dụng"]) }
    static var language: String { t(ja: "言語", en: "Language", [.zhHans: "语言", .zhHant: "語言", .ko: "언어", .es: "Idioma", .fr: "Langue", .de: "Sprache", .ptBR: "Idioma", .it: "Lingua", .th: "ภาษา", .id: "Bahasa", .vi: "Ngôn ngữ"]) }
    static var languageSubtitle: String { t(ja: "表示言語の切り替え", en: "Switch display language", [.zhHans: "切换显示语言", .zhHant: "切換顯示語言", .ko: "표시 언어 변경", .es: "Cambiar idioma de la app", .fr: "Changer la langue affichée", .de: "Anzeigesprache wechseln", .ptBR: "Trocar o idioma exibido", .it: "Cambia lingua dell'app", .th: "เปลี่ยนภาษาที่แสดง", .id: "Ganti bahasa tampilan", .vi: "Đổi ngôn ngữ hiển thị"]) }
    static var languageDescription: String { t(ja: "アプリの表示言語を変更します。", en: "Changes the display language of the app.", [.zhHans: "更改应用的显示语言。", .zhHant: "變更 App 的顯示語言。", .ko: "앱 표시 언어를 변경합니다.", .es: "Cambia el idioma de visualización de la app.", .fr: "Modifie la langue affichée dans l'app.", .de: "Ändert die Anzeigesprache der App.", .ptBR: "Altera o idioma exibido no app.", .it: "Cambia la lingua visualizzata nell'app.", .th: "เปลี่ยนภาษาที่แสดงในแอป", .id: "Mengubah bahasa tampilan aplikasi.", .vi: "Thay đổi ngôn ngữ hiển thị của ứng dụng."]) }
    static var sound: String { t(ja: "サウンド", en: "Sound", [.zhHans: "声音", .zhHant: "聲音", .ko: "사운드", .es: "Sonido", .fr: "Son", .de: "Ton", .ptBR: "Som", .it: "Audio", .th: "เสียง", .id: "Suara", .vi: "Âm thanh"]) }
    static var authInfoUnavailable: String { t(ja: "認証情報の取得に失敗しました。再度お試しください。", en: "Couldn't retrieve your sign-in information. Please try again.", [.zhHans: "无法获取登录信息，请重试。", .zhHant: "無法取得登入資訊，請重試。", .ko: "로그인 정보를 가져올 수 없습니다. 다시 시도해 주세요.", .es: "No se pudo obtener la información de inicio de sesión. Inténtalo de nuevo.", .fr: "Impossible de récupérer vos informations de connexion. Veuillez réessayer.", .de: "Anmeldeinformationen konnten nicht abgerufen werden. Bitte versuche es erneut.", .ptBR: "Não foi possível obter suas informações de login. Tente novamente.", .it: "Impossibile recuperare le informazioni di accesso. Riprova.", .th: "ไม่สามารถดึงข้อมูลการลงชื่อเข้าใช้ได้ กรุณาลองอีกครั้ง", .id: "Gagal mengambil informasi masuk. Silakan coba lagi.", .vi: "Không thể lấy thông tin đăng nhập. Vui lòng thử lại."]) }
    static var signInFailedNetwork: String { t(ja: "サインインに失敗しました。ネットワーク接続を確認して再度お試しください。", en: "Sign-in failed. Check your network connection and try again.", [.zhHans: "登录失败。请检查网络连接后重试。", .zhHant: "登入失敗。請檢查網路連線後重試。", .ko: "로그인에 실패했습니다. 네트워크 연결을 확인하고 다시 시도해 주세요.", .es: "Error de inicio de sesión. Comprueba tu conexión y vuelve a intentarlo.", .fr: "Échec de la connexion. Vérifiez votre connexion réseau et réessayez.", .de: "Anmeldung fehlgeschlagen. Überprüfe deine Netzwerkverbindung und versuche es erneut.", .ptBR: "Falha no login. Verifique sua conexão e tente novamente.", .it: "Accesso non riuscito. Controlla la connessione di rete e riprova.", .th: "ลงชื่อเข้าใช้ไม่สำเร็จ กรุณาตรวจสอบการเชื่อมต่อเครือข่ายแล้วลองอีกครั้ง", .id: "Gagal masuk. Periksa koneksi jaringan dan coba lagi.", .vi: "Đăng nhập thất bại. Kiểm tra kết nối mạng và thử lại."]) }
    static var cancelled: String { t(ja: "キャンセルされました", en: "Cancelled", [.zhHans: "已取消", .zhHant: "已取消", .ko: "취소되었습니다", .es: "Cancelado", .fr: "Annulé", .de: "Abgebrochen", .ptBR: "Cancelado", .it: "Annullato", .th: "ยกเลิกแล้ว", .id: "Dibatalkan", .vi: "Đã hủy"]) }
    static var appleSignInFailed: String { t(ja: "Apple IDでのサインインに失敗しました。再度お試しください。", en: "Sign in with Apple failed. Please try again.", [.zhHans: "Apple登录失败，请重试。", .zhHant: "Apple登入失敗，請重試。", .ko: "Apple 로그인에 실패했습니다. 다시 시도해 주세요.", .es: "Error al iniciar sesión con Apple. Inténtalo de nuevo.", .fr: "La connexion avec Apple a échoué. Veuillez réessayer.", .de: "Anmeldung mit Apple fehlgeschlagen. Bitte versuche es erneut.", .ptBR: "Falha ao entrar com Apple. Tente novamente.", .it: "Accesso con Apple non riuscito. Riprova.", .th: "ลงชื่อเข้าใช้ด้วย Apple ไม่สำเร็จ กรุณาลองอีกครั้ง", .id: "Masuk dengan Apple gagal. Silakan coba lagi.", .vi: "Đăng nhập bằng Apple thất bại. Vui lòng thử lại."]) }
    static var appleSignInFailedNetwork: String { t(ja: "Apple IDでのサインインに失敗しました。ネットワーク接続を確認して再度お試しください。", en: "Sign in with Apple failed. Check your network connection and try again.", [.zhHans: "Apple登录失败。请检查网络连接后重试。", .zhHant: "Apple登入失敗。請檢查網路連線後重試。", .ko: "Apple 로그인에 실패했습니다. 네트워크 연결을 확인하고 다시 시도해 주세요.", .es: "Error al iniciar sesión con Apple. Comprueba tu conexión y vuelve a intentarlo.", .fr: "La connexion avec Apple a échoué. Vérifiez votre connexion réseau et réessayez.", .de: "Anmeldung mit Apple fehlgeschlagen. Überprüfe deine Netzwerkverbindung und versuche es erneut.", .ptBR: "Falha ao entrar com Apple. Verifique sua conexão e tente novamente.", .it: "Accesso con Apple non riuscito. Controlla la connessione di rete e riprova.", .th: "ลงชื่อเข้าใช้ด้วย Apple ไม่สำเร็จ กรุณาตรวจสอบการเชื่อมต่อเครือข่ายแล้วลองอีกครั้ง", .id: "Masuk dengan Apple gagal. Periksa koneksi jaringan dan coba lagi.", .vi: "Đăng nhập bằng Apple thất bại. Kiểm tra kết nối mạng và thử lại."]) }
    static var soundSubtitle: String { t(ja: "BGM / 効果音の音量・ミュート", en: "BGM / SFX volume & mute", [.zhHans: "BGM / 音效音量和静音", .zhHant: "BGM / 音效音量與靜音", .ko: "BGM / 효과음 볼륨 및 음소거", .es: "BGM / Volumen y silencio de efectos", .fr: "BGM / Volume et sourdine des effets", .de: "BGM / Lautstärke & Stummschaltung", .ptBR: "BGM / Volume e mudo de efeitos", .it: "BGM / Volume e silenzia effetti", .th: "BGM / ระดับเสียงเอฟเฟกต์และปิดเสียง", .id: "BGM / Volume & bisukan efek suara", .vi: "BGM / Âm lượng và tắt tiếng hiệu ứng"]) }
    static var bgmVolume: String { t(ja: "BGM 音量", en: "BGM Volume", [.zhHans: "BGM 音量", .zhHant: "BGM 音量", .ko: "BGM 볼륨", .es: "Volumen BGM", .fr: "Volume BGM", .de: "BGM-Lautstärke", .ptBR: "Volume BGM", .it: "Volume BGM", .th: "ระดับเสียง BGM", .id: "Volume BGM", .vi: "Âm lượng BGM"]) }
    static var sfxVolume: String { t(ja: "効果音 音量", en: "SFX Volume", [.zhHans: "音效音量", .zhHant: "音效音量", .ko: "효과음 볼륨", .es: "Volumen de efectos", .fr: "Volume des effets", .de: "Effekt-Lautstärke", .ptBR: "Volume de efeitos", .it: "Volume effetti", .th: "ระดับเสียงเอฟเฟกต์", .id: "Volume efek suara", .vi: "Âm lượng hiệu ứng"]) }
    static var message: String { t(ja: "メッセージ", en: "Message", [.zhHans: "消息", .zhHant: "訊息", .ko: "메시지", .es: "Mensaje", .fr: "Message", .de: "Nachricht", .ptBR: "Mensagem", .it: "Messaggio", .th: "ข้อความ", .id: "Pesan", .vi: "Tin nhắn"]) }
    static var messageSubtitle: String { t(ja: "速度とタイプ音の高さ", en: "Speed & type sound", [.zhHans: "速度与打字音", .zhHant: "速度與打字音", .ko: "속도 및 타이핑 소리", .es: "Velocidad y sonido de escritura", .fr: "Vitesse et son de frappe", .de: "Geschwindigkeit & Tippton", .ptBR: "Velocidade e som de digitação", .it: "Velocità e suono di digitazione", .th: "ความเร็วและเสียงพิมพ์", .id: "Kecepatan & suara ketik", .vi: "Tốc độ và âm thanh gõ"]) }
    static var messageSpeed: String { t(ja: "メッセージ速度", en: "Message Speed", [.zhHans: "消息速度", .zhHant: "訊息速度", .ko: "메시지 속도", .es: "Velocidad del mensaje", .fr: "Vitesse du message", .de: "Nachrichtengeschwindigkeit", .ptBR: "Velocidade da mensagem", .it: "Velocità del messaggio", .th: "ความเร็วข้อความ", .id: "Kecepatan pesan", .vi: "Tốc độ tin nhắn"]) }
    static var messageSpeedInstantNote: String { t(ja: "「即時」は効果音なしで全文を一瞬で表示します。", en: "Instant displays the full text at once without SFX.", [.zhHans: "“即时”模式无音效，一次显示全部文字。", .zhHant: "「即時」模式無音效，一次顯示全部文字。", .ko: "즉시는 효과음 없이 전체 텍스트를 한 번에 표시합니다.", .es: "Instantaneo muestra todo el texto de golpe sin efectos.", .fr: "Instantane affiche tout le texte d'un coup sans effet sonore.", .de: "Sofort zeigt den gesamten Text ohne Soundeffekte an.", .ptBR: "Instantaneo exibe o texto completo de uma vez sem efeitos.", .it: "Istantaneo mostra tutto il testo senza effetti sonori.", .th: "ทันทีจะแสดงข้อความทั้งหมดพร้อมกันโดยไม่มีเสียงเอฟเฟกต์", .id: "Instan menampilkan seluruh teks sekaligus tanpa efek suara.", .vi: "Tuc thi hien thi toan bo van ban ngay lap tuc khong co hieu ung am thanh."]) }
    static var typeSoundPitch: String { t(ja: "タイプ音の高さ", en: "Type Sound Pitch", [.zhHans: "打字音高", .zhHant: "打字音高", .ko: "타이핑 소리 높낮이", .es: "Tono del sonido de escritura", .fr: "Hauteur du son de frappe", .de: "Tipptonhöhe", .ptBR: "Tom do som de digitação", .it: "Tono del suono di digitazione", .th: "ระดับเสียงพิมพ์", .id: "Nada suara ketik", .vi: "Cao độ âm thanh gõ"]) }
    static var typeSoundPitchNote: String { t(ja: "低／高から好みのクリック感を選べます。", en: "Choose your preferred click feel.", [.zhHans: "从低音到高音选择你喜欢的点击感。", .zhHant: "從低音到高音選擇你喜歡的點擊感。", .ko: "낮음/높음에서 원하는 클릭감을 선택하세요.", .es: "Elige tu sensación de clic preferida.", .fr: "Choisissez votre sensation de clic préférée.", .de: "Wähle dein bevorzugtes Klickgefühl.", .ptBR: "Escolha a sensação de clique que preferir.", .it: "Scegli la sensazione di clic che preferisci.", .th: "เลือกความรู้สึกการคลิกที่คุณชอบ", .id: "Pilih rasa klik yang Anda suka.", .vi: "Chọn cảm giác nhấp mà bạn thích."]) }
    static var displaySettings: String { t(ja: "表示設定", en: "Display", [.zhHans: "显示设置", .zhHant: "顯示設定", .ko: "디스플레이 설정", .es: "Pantalla", .fr: "Affichage", .de: "Anzeige", .ptBR: "Exibição", .it: "Schermo", .th: "การแสดงผล", .id: "Tampilan", .vi: "Hiển thị"]) }
    static var displaySettingsSubtitle: String { t(ja: "画面上のバブル数を調整", en: "Adjust bubbles on screen", [.zhHans: "调整屏幕上的泡泡数量", .zhHant: "調整畫面上的泡泡數量", .ko: "화면의 버블 수 조절", .es: "Ajusta las burbujas en pantalla", .fr: "Ajuster les bulles à l'écran", .de: "Blasen auf dem Bildschirm anpassen", .ptBR: "Ajuste as bolhas na tela", .it: "Regola le bolle sullo schermo", .th: "ปรับจำนวนบับเบิลบนหน้าจอ", .id: "Atur gelembung di layar", .vi: "Điều chỉnh bong bóng trên màn hình"]) }
    static var maxBubbleCount: String { t(ja: "バブル最大表示数", en: "Max Bubble Count", [.zhHans: "泡泡最大数量", .zhHant: "泡泡最大數量", .ko: "최대 버블 수", .es: "Máximo de burbujas", .fr: "Nombre max de bulles", .de: "Max. Blasenanzahl", .ptBR: "Máximo de bolhas", .it: "Numero massimo di bolle", .th: "จำนวนบับเบิลสูงสุด", .id: "Jumlah gelembung maks", .vi: "Số bong bóng tối đa"]) }
    static var maxBubbleCountFree: String { t(ja: "バブルの個数を自由に変更できます", en: "You can freely change the number of bubbles", [.zhHans: "可以自由更改泡泡数量", .zhHant: "可以自由更改泡泡數量", .ko: "버블 수를 자유롭게 변경할 수 있습니다", .es: "Puedes cambiar libremente la cantidad de burbujas", .fr: "Vous pouvez modifier librement le nombre de bulles", .de: "Du kannst die Anzahl der Blasen frei ändern", .ptBR: "Você pode alterar livremente o número de bolhas", .it: "Puoi cambiare liberamente il numero di bolle", .th: "คุณสามารถเปลี่ยนจำนวนบับเบิลได้อย่างอิสระ", .id: "Anda dapat mengubah jumlah gelembung dengan bebas", .vi: "Bạn có thể thay đổi số lượng bong bóng tự do"]) }
    static var maxBubbleCountPremium: String { t(ja: "バブルの表示数を変更するには、プレミアムプランへの登録が必要です。", en: "A premium plan is required to change the bubble count.", [.zhHans: "更改气泡显示数量需要订阅高级方案。", .zhHant: "更改泡泡顯示數量需要訂閱高級方案。", .ko: "버블 표시 수를 변경하려면 프리미엄 플랜이 필요합니다.", .es: "Se requiere un plan premium para cambiar la cantidad de burbujas.", .fr: "Un forfait premium est requis pour changer le nombre de bulles.", .de: "Zum Aendern der Blasenanzahl ist ein Premium-Plan erforderlich.", .ptBR: "E necessario um plano premium para alterar a quantidade de bolhas.", .it: "Per cambiare il numero di bolle e necessario un piano premium.", .th: "ต้องใช้แพลนพรีเมียมเพื่อเปลี่ยนจำนวนบับเบิล", .id: "Paket premium diperlukan untuk mengubah jumlah gelembung.", .vi: "Can goi premium de thay doi so luong bong bong."]) }
    static var bubblePeek: String { t(ja: "バブルチラ見え", en: "Bubble Peek", [.zhHans: "气泡预览", .zhHant: "泡泡預覽", .ko: "버블 미리보기", .es: "Vista previa de burbuja", .fr: "Apercu de bulle", .de: "Blasenvorschau", .ptBR: "Previa da bolha", .it: "Anteprima bolla", .th: "แอบดูข้อความในบับเบิล", .id: "Pratinjau gelembung", .vi: "Xem truoc bong bong"]) }
    static var bubblePeekNote: String { t(ja: "バブル内に冒頭10文字を表示します。", en: "Show the first 10 characters inside bubbles.", [.zhHans: "在气泡中显示开头 10 个字符。", .zhHant: "在泡泡中顯示開頭 10 個字元。", .ko: "버블 안에 앞 10자를 표시합니다.", .es: "Muestra los primeros 10 caracteres dentro de la burbuja.", .fr: "Affiche les 10 premiers caracteres dans la bulle.", .de: "Zeigt die ersten 10 Zeichen in der Blase an.", .ptBR: "Mostra os 10 primeiros caracteres dentro da bolha.", .it: "Mostra i primi 10 caratteri all'interno della bolla.", .th: "แสดง 10 ตัวอักษรแรกภายในบับเบิล", .id: "Tampilkan 10 karakter pertama di dalam gelembung.", .vi: "Hien 10 ky tu dau tien ben trong bong bong."]) }
    static var profanityFilterEnable: String { t(ja: "暴言・汚言フィルターを有効にする", en: "Enable profanity filter", [.zhHans: "启用不当词过滤", .zhHant: "啟用不當詞過濾", .ko: "비속어 필터 사용", .es: "Activar filtro de lenguaje ofensivo", .fr: "Activer le filtre anti-grossieretes", .de: "Schimpfwortfilter aktivieren", .ptBR: "Ativar filtro de palavroes", .it: "Attiva filtro volgarita", .th: "เปิดใช้ตัวกรองคำหยาบ", .id: "Aktifkan filter kata kasar", .vi: "Bat bo loc tu tuc"]) }
    static var profanityFilterNote: String { t(ja: "ONにすると、不快な言葉を含む投稿が非表示になります", en: "When ON, posts with offensive language are hidden.", [.zhHans: "开启后，含有冒犯词语的投稿会被隐藏。", .zhHant: "開啟後，含有冒犯字詞的投稿會被隱藏。", .ko: "켜면 불쾌한 표현이 포함된 게시물이 숨겨집니다.", .es: "Al activarlo, se ocultaran las publicaciones con lenguaje ofensivo.", .fr: "Active, les publications contenant un langage offensant seront masquees.", .de: "Wenn aktiviert, werden Beitraege mit anstoessiger Sprache ausgeblendet.", .ptBR: "Quando ativado, postagens com linguagem ofensiva ficam ocultas.", .it: "Quando attivo, i post con linguaggio offensivo vengono nascosti.", .th: "เมื่อเปิด โพสต์ที่มีถ้อยคำไม่เหมาะสมจะถูกซ่อน", .id: "Saat aktif, postingan dengan bahasa ofensif akan disembunyikan.", .vi: "Khi bat, bai dang co ngon tu xuc pham se bi an."]) }
    static var profanityFilterPremium: String { t(ja: "暴言・汚言フィルターを有効にするには、プレミアムプランへの登録が必要です。", en: "A premium plan is required to enable the profanity filter.", [.zhHans: "启用不当词过滤需要订阅高级方案。", .zhHant: "啟用不當詞過濾需要訂閱高級方案。", .ko: "비속어 필터를 사용하려면 프리미엄 플랜이 필요합니다.", .es: "Se requiere un plan premium para activar el filtro de lenguaje ofensivo.", .fr: "Un forfait premium est requis pour activer le filtre anti-grossieretes.", .de: "Zum Aktivieren des Schimpfwortfilters ist ein Premium-Plan erforderlich.", .ptBR: "E necessario um plano premium para ativar o filtro de palavroes.", .it: "Per attivare il filtro volgarita e necessario un piano premium.", .th: "ต้องใช้แพลนพรีเมียมเพื่อเปิดตัวกรองคำหยาบ", .id: "Paket premium diperlukan untuk mengaktifkan filter kata kasar.", .vi: "Can goi premium de bat bo loc tu tuc."]) }

    // ── セキュリティ ──
    static var security: String { t(ja: "セキュリティ", en: "Security", [.zhHans: "安全", .zhHant: "安全", .ko: "보안", .es: "Seguridad", .fr: "Securite", .de: "Sicherheit", .ptBR: "Seguranca", .it: "Sicurezza", .th: "ความปลอดภัย", .id: "Keamanan", .vi: "Bao mat"]) }
    static var appLock: String { t(ja: "アプリロック", en: "App Lock", [.zhHans: "应用锁", .zhHant: "應用鎖", .ko: "앱 잠금", .es: "Bloqueo de app", .fr: "Verrouillage de l'app", .de: "App-Sperre", .ptBR: "Bloqueio do app", .it: "Blocco app", .th: "ล็อกแอป", .id: "Kunci aplikasi", .vi: "Khoa ung dung"]) }
    static var appLockSubtitle: String { t(ja: "パスコードで保護", en: "Protect with passcode", [.zhHans: "用密码保护", .zhHant: "用密碼保護", .ko: "암호로 보호", .es: "Protegido con codigo", .fr: "Proteger avec un code", .de: "Mit Code schuetzen", .ptBR: "Proteja com senha", .it: "Proteggi con codice", .th: "ป้องกันด้วยรหัส", .id: "Lindungi dengan kode", .vi: "Bao ve bang ma khoa"]) }
    static var enableAppLock: String { t(ja: "アプリロックを有効化", en: "Enable App Lock", [.zhHans: "启用应用锁", .zhHant: "啟用應用鎖", .ko: "앱 잠금 켜기", .es: "Activar bloqueo", .fr: "Activer le verrouillage", .de: "App-Sperre aktivieren", .ptBR: "Ativar bloqueio", .it: "Attiva blocco app", .th: "เปิดใช้การล็อกแอป", .id: "Aktifkan kunci aplikasi", .vi: "Bat khoa ung dung"]) }
    static var changePassword: String { t(ja: "パスワードを変更", en: "Change Passcode", [.zhHans: "更改密码", .zhHant: "更改密碼", .ko: "암호 변경", .es: "Cambiar codigo", .fr: "Changer le code", .de: "Code aendern", .ptBR: "Alterar codigo", .it: "Cambia codice", .th: "เปลี่ยนรหัส", .id: "Ubah kode", .vi: "Doi ma khoa"]) }

    // ── データ ──
    static var data: String { t(ja: "データ", en: "Data", [.zhHans: "数据", .zhHant: "資料", .ko: "데이터", .es: "Datos", .fr: "Donnees", .de: "Daten", .ptBR: "Dados", .it: "Dati", .th: "ข้อมูล", .id: "Data", .vi: "Du lieu"]) }
    static var dataManagement: String { t(ja: "データ管理", en: "Data Management", [.zhHans: "数据管理", .zhHant: "資料管理", .ko: "데이터 관리", .es: "Gestion de datos", .fr: "Gestion des donnees", .de: "Datenverwaltung", .ptBR: "Gerenciamento de dados", .it: "Gestione dati", .th: "จัดการข้อมูล", .id: "Pengelolaan data", .vi: "Quan ly du lieu"]) }
    static var dataManagementSubtitle: String { t(ja: "記憶・お気に入りの全削除", en: "Delete all memory & favorites", [.zhHans: "删除所有记忆与收藏", .zhHant: "刪除所有記憶與收藏", .ko: "기억과 즐겨찾기 전체 삭제", .es: "Eliminar todos los recuerdos y favoritos", .fr: "Supprimer toute la memoire et les favoris", .de: "Alle Erinnerungen und Favoriten loeschen", .ptBR: "Excluir toda a memoria e favoritos", .it: "Elimina tutti i ricordi e preferiti", .th: "ลบความทรงจำและรายการโปรดทั้งหมด", .id: "Hapus semua memori dan favorit", .vi: "Xoa toan bo ky uc va yeu thich"]) }
    static var resetDiary: String { t(ja: "記憶をオールリセット", en: "Reset All Memory", [.zhHans: "重置所有记忆", .zhHant: "重置所有記憶", .ko: "기억 전체 초기화", .es: "Restablecer toda la memoria", .fr: "Reinitialiser toute la memoire", .de: "Alle Erinnerungen zuruecksetzen", .ptBR: "Redefinir toda a memoria", .it: "Reimposta tutta la memoria", .th: "รีเซ็ตความทรงจำทั้งหมด", .id: "Setel ulang semua memori", .vi: "Dat lai toan bo ky uc"]) }
    static var resetDiaryNote: String { t(ja: "自分の投稿と「お気に入り」をすべて削除します。復元はできません。", en: "Deletes all your posts and favorites. This cannot be undone.", [.zhHans: "会删除你的所有投稿与收藏，且无法恢复。", .zhHant: "會刪除你的所有投稿與收藏，且無法恢復。", .ko: "내 게시물과 즐겨찾기가 모두 삭제되며 복구할 수 없습니다.", .es: "Elimina todas tus publicaciones y favoritos. No se puede deshacer.", .fr: "Supprime toutes vos publications et favoris. Cette action est irreversible.", .de: "Loescht alle deine Beitraege und Favoriten. Dies kann nicht rueckgaengig gemacht werden.", .ptBR: "Exclui todas as suas postagens e favoritos. Nao pode ser desfeito.", .it: "Elimina tutti i tuoi post e preferiti. L'azione non puo essere annullata.", .th: "ลบโพสต์และรายการโปรดทั้งหมดของคุณ และไม่สามารถกู้คืนได้", .id: "Menghapus semua postingan dan favorit Anda. Tindakan ini tidak dapat dibatalkan.", .vi: "Se xoa tat ca bai dang va yeu thich cua ban. Khong the hoan tac."]) }
    static var accountTransfer: String { t(ja: "アカウント・データ引き継ぎ", en: "Account & Data Transfer", [.zhHans: "账号与数据转移", .zhHant: "帳號與資料轉移", .ko: "계정 및 데이터 이전", .es: "Transferencia de cuenta y datos", .fr: "Transfert de compte et donnees", .de: "Konto- und Datentransfer", .ptBR: "Transferencia de conta e dados", .it: "Trasferimento account e dati", .th: "ย้ายบัญชีและข้อมูล", .id: "Transfer akun & data", .vi: "Chuyen tai khoan va du lieu"]) }
    static var accountTransferSubtitle: String { t(ja: "連携状況と旧→新端末の移行", en: "Linking status & device migration", [.zhHans: "查看绑定状态与旧设备到新设备的迁移", .zhHant: "查看綁定狀態與舊裝置到新裝置的移轉", .ko: "연동 상태와 기존 기기에서 새 기기로의 이전", .es: "Estado de vinculacion y migracion entre dispositivos", .fr: "Statut de liaison et migration vers un nouvel appareil", .de: "Verknuepfungsstatus und Geraeteumzug", .ptBR: "Status de vinculacao e migracao de dispositivo", .it: "Stato di collegamento e migrazione del dispositivo", .th: "สถานะการเชื่อมต่อและการย้ายจากเครื่องเก่าไปเครื่องใหม่", .id: "Status penautan & migrasi perangkat", .vi: "Trang thai lien ket va chuyen sang thiet bi moi"]) }

    // ── アプリについて ──
    static var aboutApp: String { t(ja: "アプリについて", en: "About App", [.zhHans: "关于应用", .zhHant: "關於應用", .ko: "앱 정보", .es: "Acerca de la app", .fr: "A propos de l'app", .de: "Ueber die App", .ptBR: "Sobre o app", .it: "Informazioni app", .th: "เกี่ยวกับแอป", .id: "Tentang aplikasi", .vi: "Ve ung dung"]) }
    static var appInfo: String { t(ja: "アプリ情報", en: "App Info", [.zhHans: "应用信息", .zhHant: "應用資訊", .ko: "앱 정보", .es: "Informacion de la app", .fr: "Infos de l'app", .de: "App-Info", .ptBR: "Informacoes do app", .it: "Info app", .th: "ข้อมูลแอป", .id: "Info aplikasi", .vi: "Thong tin ung dung"]) }
    static var appName: String { t(ja: "アプリ名", en: "App Name", [.zhHans: "应用名称", .zhHant: "App 名稱", .ko: "앱 이름", .es: "Nombre de la app", .fr: "Nom de l'app", .de: "App-Name", .ptBR: "Nome do app", .it: "Nome app", .th: "ชื่อแอป", .id: "Nama aplikasi", .vi: "Ten ung dung"]) }
    static var version: String { t(ja: "バージョン", en: "Version", [.zhHans: "版本", .zhHant: "版本", .ko: "버전", .es: "Version", .fr: "Version", .de: "Version", .ptBR: "Versao", .it: "Versione", .th: "เวอร์ชัน", .id: "Versi", .vi: "Phien ban"]) }
    static var supportLinks: String { t(ja: "サポート & リンク", en: "Support & Links", [.zhHans: "支持与链接", .zhHant: "支援與連結", .ko: "지원 및 링크", .es: "Soporte y enlaces", .fr: "Support et liens", .de: "Support und Links", .ptBR: "Suporte e links", .it: "Supporto e link", .th: "ช่วยเหลือและลิงก์", .id: "Bantuan & tautan", .vi: "Ho tro va lien ket"]) }
    static var supportLinksSubtitle: String { t(ja: "ポリシー / 規約 / レビュー / 連絡", en: "Policy / Terms / Review / Contact", [.zhHans: "政策 / 条款 / 评价 / 联系", .zhHant: "政策 / 條款 / 評價 / 聯絡", .ko: "정책 / 약관 / 리뷰 / 문의", .es: "Politica / Terminos / Resena / Contacto", .fr: "Politique / Conditions / Avis / Contact", .de: "Richtlinie / AGB / Bewertung / Kontakt", .ptBR: "Politica / Termos / Avaliacao / Contato", .it: "Policy / Termini / Recensione / Contatto", .th: "นโยบาย / ข้อกำหนด / รีวิว / ติดต่อ", .id: "Kebijakan / Ketentuan / Ulasan / Kontak", .vi: "Chinh sach / Dieu khoan / Danh gia / Lien he"]) }
    static var privacyPolicy: String { t(ja: "プライバシーポリシー", en: "Privacy Policy", [.zhHans: "隐私政策", .zhHant: "隱私權政策", .ko: "개인정보 처리방침", .es: "Politica de privacidad", .fr: "Politique de confidentialite", .de: "Datenschutzrichtlinie", .ptBR: "Politica de privacidade", .it: "Informativa sulla privacy", .th: "นโยบายความเป็นส่วนตัว", .id: "Kebijakan privasi", .vi: "Chinh sach quyen rieng tu"]) }
    static var termsOfUse: String { t(ja: "利用規約", en: "Terms of Use", [.zhHans: "使用条款", .zhHant: "使用條款", .ko: "이용 약관", .es: "Terminos de uso", .fr: "Conditions d'utilisation", .de: "Nutzungsbedingungen", .ptBR: "Termos de uso", .it: "Termini di utilizzo", .th: "ข้อกำหนดการใช้งาน", .id: "Ketentuan penggunaan", .vi: "Dieu khoan su dung"]) }
    static var writeReview: String { t(ja: "レビューを書く", en: "Write a Review", [.zhHans: "撰写评价", .zhHant: "撰寫評價", .ko: "리뷰 작성", .es: "Escribir una resena", .fr: "Ecrire un avis", .de: "Bewertung schreiben", .ptBR: "Escrever avaliacao", .it: "Scrivi una recensione", .th: "เขียนรีวิว", .id: "Tulis ulasan", .vi: "Viet danh gia"]) }
    static var contactDeveloper: String { t(ja: "開発者に連絡", en: "Contact Developer", [.zhHans: "联系开发者", .zhHant: "聯絡開發者", .ko: "개발자에게 문의", .es: "Contactar al desarrollador", .fr: "Contacter le developpeur", .de: "Entwickler kontaktieren", .ptBR: "Contatar desenvolvedor", .it: "Contatta lo sviluppatore", .th: "ติดต่อผู้พัฒนา", .id: "Hubungi pengembang", .vi: "Lien he nha phat trien"]) }
    static var reportInappropriate: String { t(ja: "不適切なコンテンツを報告", en: "Report Inappropriate Content", [.zhHans: "举报不当内容", .zhHant: "檢舉不當內容", .ko: "부적절한 콘텐츠 신고", .es: "Reportar contenido inapropiado", .fr: "Signaler un contenu inapproprie", .de: "Unangemessene Inhalte melden", .ptBR: "Denunciar conteudo inadequado", .it: "Segnala contenuti inappropriati", .th: "รายงานเนื้อหาที่ไม่เหมาะสม", .id: "Laporkan konten tidak pantas", .vi: "Bao cao noi dung khong phu hop"]) }
    static var developerContact: String { t(ja: "開発者連絡先", en: "Developer Contact", [.zhHans: "开发者联系方式", .zhHant: "開發者聯絡方式", .ko: "개발자 연락처", .es: "Contacto del desarrollador", .fr: "Contact du developpeur", .de: "Entwicklerkontakt", .ptBR: "Contato do desenvolvedor", .it: "Contatto sviluppatore", .th: "ช่องทางติดต่อผู้พัฒนา", .id: "Kontak pengembang", .vi: "Thong tin lien he nha phat trien"]) }
    static var emailContact: String { t(ja: "メール: contact@appricot.jp", en: "Email: contact@appricot.jp", [.zhHans: "邮箱: contact@appricot.jp", .zhHant: "電子郵件: contact@appricot.jp", .ko: "이메일: contact@appricot.jp", .es: "Correo: contact@appricot.jp", .fr: "E-mail : contact@appricot.jp", .de: "E-Mail: contact@appricot.jp", .ptBR: "E-mail: contact@appricot.jp", .it: "Email: contact@appricot.jp", .th: "อีเมล: contact@appricot.jp", .id: "Email: contact@appricot.jp", .vi: "Email: contact@appricot.jp"]) }
    static var inappropriateContentNote: String { t(ja: "不適切なコンテンツは24時間以内に対応いたします", en: "Inappropriate content will be handled within 24 hours.", [.zhHans: "不当内容会在 24 小时内处理。", .zhHant: "不當內容會在 24 小時內處理。", .ko: "부적절한 콘텐츠는 24시간 이내에 처리됩니다.", .es: "El contenido inapropiado se atendera en 24 horas.", .fr: "Le contenu inapproprie sera traite sous 24 heures.", .de: "Unangemessene Inhalte werden innerhalb von 24 Stunden bearbeitet.", .ptBR: "Conteudo inadequado sera tratado em ate 24 horas.", .it: "I contenuti inappropriati saranno gestiti entro 24 ore.", .th: "เนื้อหาที่ไม่เหมาะสมจะได้รับการจัดการภายใน 24 ชั่วโมง", .id: "Konten yang tidak pantas akan ditangani dalam 24 jam.", .vi: "Noi dung khong phu hop se duoc xu ly trong vong 24 gio."]) }

    // ── プレミアム ──
    static var premiumFeature: String { t(ja: "プレミアム機能", en: "Premium Feature", [.zhHans: "高级功能", .zhHant: "高級功能", .ko: "프리미엄 기능", .es: "Funcion premium", .fr: "Fonction premium", .de: "Premium-Funktion", .ptBR: "Recurso premium", .it: "Funzione premium", .th: "ฟีเจอร์พรีเมียม", .id: "Fitur premium", .vi: "Tinh nang premium"]) }
    static var premiumPlan: String { t(ja: "プレミアムプラン", en: "Premium Plan", [.zhHans: "高级方案", .zhHant: "高級方案", .ko: "프리미엄 플랜", .es: "Plan premium", .fr: "Forfait premium", .de: "Premium-Plan", .ptBR: "Plano premium", .it: "Piano premium", .th: "แพลนพรีเมียม", .id: "Paket premium", .vi: "Goi premium"]) }
    static var premiumBadge: String { t(ja: "プレミアム", en: "PREMIUM", [.zhHans: "高级", .zhHant: "高級", .ko: "프리미엄", .es: "PREMIUM", .fr: "PREMIUM", .de: "PREMIUM", .ptBR: "PREMIUM", .it: "PREMIUM", .th: "พรีเมียม", .id: "PREMIUM", .vi: "PREMIUM"]) }
    static var premiumDescription: String { t(ja: "この居場所に、静かな彩りを", en: "A quiet touch of color for your place", [.zhHans: "为这片栖息地，添一抹静谧色彩", .zhHant: "為這片棲息地，添一抹靜謐色彩", .ko: "이 안식처에, 고요한 빛깔을", .es: "Un toque sereno de color para tu refugio", .fr: "Une touche de couleur paisible pour ton refuge", .de: "Ein stiller Farbtupfer fuer deinen Ort", .ptBR: "Um toque sereno de cor para o seu refugio", .it: "Un tocco di colore silenzioso per il tuo rifugio", .th: "เติมสีสันอันเงียบสงบให้ที่พักใจ", .id: "Sentuhan warna yang tenang untuk tempatmu", .vi: "Them sac mau binh yen cho noi cua ban"]) }
    static var viewPlan: String { t(ja: "プランを見る", en: "View Plan", [.zhHans: "查看方案", .zhHant: "查看方案", .ko: "플랜 보기", .es: "Ver plan", .fr: "Voir l'offre", .de: "Plan ansehen", .ptBR: "Ver plano", .it: "Vedi piano", .th: "ดูแพลน", .id: "Lihat paket", .vi: "Xem goi"]) }
    static var subscribe: String { t(ja: "登録する", en: "Subscribe", [.zhHans: "订阅", .zhHant: "訂閱", .ko: "구독하기", .es: "Suscribirse", .fr: "S'abonner", .de: "Abonnieren", .ptBR: "Assinar", .it: "Abbonati", .th: "สมัครสมาชิก", .id: "Berlangganan", .vi: "Dang ky"]) }
    static var premiumBgNote: String { t(ja: "こちらの背景に変更するには、プレミアムプランへの登録が必要です。", en: "A premium plan is required to use this background.", [.zhHans: "使用这个背景需要订阅高级方案。", .zhHant: "使用這個背景需要訂閱高級方案。", .ko: "이 배경을 사용하려면 프리미엄 플랜이 필요합니다.", .es: "Se requiere un plan premium para usar este fondo.", .fr: "Un forfait premium est requis pour utiliser ce fond.", .de: "Fuer diesen Hintergrund ist ein Premium-Plan erforderlich.", .ptBR: "E necessario um plano premium para usar este fundo.", .it: "Per usare questo sfondo e necessario un piano premium.", .th: "ต้องใช้แพลนพรีเมียมเพื่อใช้ฉากหลังนี้", .id: "Paket premium diperlukan untuk menggunakan latar ini.", .vi: "Can goi premium de su dung nen nay."]) }
    static var editPremiumNote: String { t(ja: "編集機能を使うにはプレミアムプランに登録してください。", en: "Subscribe to a premium plan to use the edit feature.", [.zhHans: "使用编辑功能需要订阅高级方案。", .zhHant: "使用編輯功能需要訂閱高級方案。", .ko: "편집 기능을 사용하려면 프리미엄 플랜이 필요합니다.", .es: "Suscribete al plan premium para usar la funcion de edicion.", .fr: "Abonnez-vous au forfait premium pour utiliser la modification.", .de: "Abonniere den Premium-Plan, um die Bearbeitungsfunktion zu nutzen.", .ptBR: "Assine o plano premium para usar o recurso de edicao.", .it: "Abbonati al piano premium per usare la funzione di modifica.", .th: "สมัครแพลนพรีเมียมเพื่อใช้ฟีเจอร์แก้ไข", .id: "Berlangganan paket premium untuk menggunakan fitur edit.", .vi: "Dang ky goi premium de dung tinh nang chinh sua."]) }

    // ── レビュー促進 ──
    static var reviewPromptTitle: String { t(ja: "アプリをご利用いただきありがとうございます", en: "Thank you for using this app", [.zhHans: "感谢您使用本应用", .zhHant: "感謝您使用本應用", .ko: "앱을 이용해 주셔서 감사합니다", .es: "Gracias por usar esta app", .fr: "Merci d'utiliser cette app", .de: "Danke, dass du diese App nutzt", .ptBR: "Obrigado por usar este app", .it: "Grazie per usare questa app", .th: "ขอบคุณที่ใช้แอปนี้", .id: "Terima kasih telah menggunakan aplikasi ini", .vi: "Cam on ban da su dung ung dung nay"]) }
    static var reviewPromptMessage: String { t(ja: "よろしければレビューをお願いします", en: "Would you mind leaving a review?", [.zhHans: "如果方便的话，请给我们一个评价", .zhHant: "如果方便的話，請給我們一個評價", .ko: "괜찮으시다면 리뷰를 남겨주세요", .es: "Si no es molestia, dejanos una resena", .fr: "Si cela ne vous derange pas, laissez-nous un avis", .de: "Wuerdest du uns eine Bewertung hinterlassen?", .ptBR: "Se possivel, deixe uma avaliacao", .it: "Se ti va, lasciaci una recensione", .th: "ถ้าสะดวก รบกวนรีวิวให้เราหน่อยนะ", .id: "Jika berkenan, beri kami ulasan", .vi: "Neu ban khong phien, hay de lai danh gia nhe"]) }
    static var reviewPromptAction: String { t(ja: "レビューする", en: "Write a review", [.zhHans: "去评价", .zhHant: "去評價", .ko: "리뷰 쓰기", .es: "Escribir resena", .fr: "Ecrire un avis", .de: "Bewertung schreiben", .ptBR: "Escrever avaliacao", .it: "Scrivi recensione", .th: "เขียนรีวิว", .id: "Tulis ulasan", .vi: "Viet danh gia"]) }
    static var reviewPromptLater: String { t(ja: "あとで", en: "Later", [.zhHans: "以后再说", .zhHant: "以後再說", .ko: "나중에", .es: "Mas tarde", .fr: "Plus tard", .de: "Spaeter", .ptBR: "Depois", .it: "Dopo", .th: "ทีหลัง", .id: "Nanti", .vi: "De sau"]) }
    static var reviewPromptNever: String { t(ja: "もう聞かない", en: "Don't ask again", [.zhHans: "不再询问", .zhHant: "不再詢問", .ko: "다시 묻지 않기", .es: "No preguntar mas", .fr: "Ne plus demander", .de: "Nicht mehr fragen", .ptBR: "Nao perguntar mais", .it: "Non chiedere piu", .th: "ไม่ต้องถามอีก", .id: "Jangan tanya lagi", .vi: "Dung hoi lai"]) }

    // ── アラート / 確認 ──
    static var confirm: String { t(ja: "確認", en: "Confirm", [.zhHans: "确认", .zhHant: "確認", .ko: "확인", .es: "Confirmar", .fr: "Confirmer", .de: "Bestaetigen", .ptBR: "Confirmar", .it: "Conferma", .th: "ยืนยัน", .id: "Konfirmasi", .vi: "Xac nhan"]) }
    static var cannotUndo: String { t(ja: "この操作は元に戻せません。", en: "This action cannot be undone.", [.zhHans: "此操作无法撤销。", .zhHant: "此操作無法復原。", .ko: "이 작업은 되돌릴 수 없습니다.", .es: "Esta accion no se puede deshacer.", .fr: "Cette action est irreversible.", .de: "Diese Aktion kann nicht rueckgaengig gemacht werden.", .ptBR: "Esta acao nao pode ser desfeita.", .it: "Questa azione non puo essere annullata.", .th: "การกระทำนี้ไม่สามารถย้อนกลับได้", .id: "Tindakan ini tidak dapat dibatalkan.", .vi: "Khong the hoan tac thao tac nay."]) }
    static var removeLike: String { t(ja: "お気に入りから外れます。", en: "This will be removed from your favorites.", [.zhHans: "这将从你的收藏中移除。", .zhHant: "這將從你的收藏中移除。", .ko: "즐겨찾기에서 제거됩니다.", .es: "Se quitara de tus favoritos.", .fr: "Ceci sera retire de vos favoris.", .de: "Dies wird aus deinen Favoriten entfernt.", .ptBR: "Isso sera removido dos seus favoritos.", .it: "Verrà rimosso dai preferiti.", .th: "รายการนี้จะถูกลบออกจากรายการโปรด", .id: "Ini akan dihapus dari favorit Anda.", .vi: "Muc nay se bi xoa khoi yeu thich cua ban."]) }
    static var deleteConfirm: String { t(ja: "本当にすべて削除しますか？", en: "Are you sure you want to delete everything?", [.zhHans: "确定要全部删除吗？", .zhHant: "確定要全部刪除嗎？", .ko: "정말 모두 삭제할까요?", .es: "Seguro que quieres eliminarlo todo?", .fr: "Voulez-vous vraiment tout supprimer ?", .de: "Moechtest du wirklich alles loeschen?", .ptBR: "Tem certeza de que deseja excluir tudo?", .it: "Vuoi davvero eliminare tutto?", .th: "คุณแน่ใจหรือว่าต้องการลบทั้งหมด", .id: "Yakin ingin menghapus semuanya?", .vi: "Ban co chac muon xoa tat ca khong?"]) }
    static var deleteConfirmMessage: String { t(ja: "自分の投稿と、お気に入りの全件が削除されます。取り消しはできません。", en: "All your posts and favorites will be deleted. This cannot be undone.", [.zhHans: "你的所有投稿和收藏都会被删除，且无法撤销。", .zhHant: "你的所有投稿與收藏都會被刪除，且無法復原。", .ko: "내 게시물과 즐겨찾기가 모두 삭제되며 되돌릴 수 없습니다.", .es: "Se eliminaran todas tus publicaciones y favoritos. No se puede deshacer.", .fr: "Toutes vos publications et favoris seront supprimes. Cette action est irreversible.", .de: "Alle deine Beitraege und Favoriten werden geloescht. Dies kann nicht rueckgaengig gemacht werden.", .ptBR: "Todas as suas postagens e favoritos serao excluidos. Isso nao pode ser desfeito.", .it: "Tutti i tuoi post e preferiti verranno eliminati. L'azione non puo essere annullata.", .th: "โพสต์และรายการโปรดทั้งหมดของคุณจะถูกลบ และไม่สามารถย้อนกลับได้", .id: "Semua postingan dan favorit Anda akan dihapus. Tindakan ini tidak dapat dibatalkan.", .vi: "Tat ca bai dang va yeu thich cua ban se bi xoa. Khong the hoan tac."]) }
    static var deleteFailed: String { t(ja: "削除に失敗しました", en: "Deletion Failed", [.zhHans: "删除失败", .zhHant: "刪除失敗", .ko: "삭제 실패", .es: "Error al eliminar", .fr: "Échec de la suppression", .de: "Löschen fehlgeschlagen", .ptBR: "Falha ao excluir", .it: "Eliminazione fallita", .th: "ลบไม่สำเร็จ", .id: "Gagal menghapus", .vi: "Xóa thất bại"]) }
    static var notice: String { t(ja: "お知らせ", en: "Notice", [.zhHans: "通知", .zhHant: "通知", .ko: "알림", .es: "Aviso", .fr: "Avis", .de: "Hinweis", .ptBR: "Aviso", .it: "Avviso", .th: "แจ้งเตือน", .id: "Pemberitahuan", .vi: "Thong bao"]) }

    // ── 通報 ──
    static var reportAccepted: String { t(ja: "通報を受け付けました", en: "Report Accepted", [.zhHans: "举报已提交", .zhHant: "檢舉已送出", .ko: "신고가 접수되었습니다", .es: "Reporte enviado", .fr: "Signalement envoye", .de: "Meldung gesendet", .ptBR: "Denuncia recebida", .it: "Segnalazione inviata", .th: "รับรายงานแล้ว", .id: "Laporan diterima", .vi: "Da tiep nhan bao cao"]) }
    static var reportAcceptedMessage: String { t(ja: "ご報告ありがとうございます。24時間以内に内容を確認し、適切に対応いたします。該当の投稿はあなたの画面から非表示になりました。", en: "Thank you for your report. We will review the content within 24 hours and take appropriate action. The post has been hidden from your view.", [.zhHans: "感谢你的举报。我们会在 24 小时内进行审核并妥善处理，该投稿已从你的画面中隐藏。", .zhHant: "感謝你的檢舉。我們會在 24 小時內進行審核並妥善處理，該投稿已從你的畫面中隱藏。", .ko: "신고해 주셔서 감사합니다. 24시간 이내에 검토 후 적절히 조치하겠습니다. 해당 게시물은 화면에서 숨겨졌습니다.", .es: "Gracias por tu reporte. Revisaremos el contenido en 24 horas y tomaremos las medidas necesarias. La publicacion ya se oculto de tu vista.", .fr: "Merci pour votre signalement. Nous examinerons le contenu sous 24 heures et prendrons les mesures appropriees. La publication a ete masquee de votre ecran.", .de: "Danke fuer deine Meldung. Wir pruefen den Inhalt innerhalb von 24 Stunden und reagieren entsprechend. Der Beitrag wurde fuer dich ausgeblendet.", .ptBR: "Obrigado pela denuncia. Vamos analisar o conteudo em ate 24 horas e tomar as medidas adequadas. A publicacao foi ocultada da sua tela.", .it: "Grazie per la segnalazione. Controlleremo il contenuto entro 24 ore e prenderemo i provvedimenti necessari. Il post e stato nascosto dalla tua schermata.", .th: "ขอบคุณสำหรับการรายงาน เราจะตรวจสอบภายใน 24 ชั่วโมงและดำเนินการอย่างเหมาะสม โพสต์นี้ถูกซ่อนจากหน้าจอของคุณแล้ว", .id: "Terima kasih atas laporan Anda. Kami akan meninjau konten dalam 24 jam dan mengambil tindakan yang sesuai. Postingan ini telah disembunyikan dari tampilan Anda.", .vi: "Cam on ban da bao cao. Chung toi se xem xet noi dung trong vong 24 gio va xu ly phu hop. Bai dang da duoc an khoi man hinh cua ban."]) }
    static var blockConfirm: String { t(ja: "ユーザーをブロックしますか？", en: "Block this user?", [.zhHans: "要屏蔽这个用户吗？", .zhHant: "要封鎖這位使用者嗎？", .ko: "이 사용자를 차단할까요?", .es: "Bloquear a este usuario?", .fr: "Bloquer cet utilisateur ?", .de: "Diesen Nutzer blockieren?", .ptBR: "Bloquear este usuario?", .it: "Bloccare questo utente?", .th: "บล็อกผู้ใช้นี้หรือไม่", .id: "Blokir pengguna ini?", .vi: "Chan nguoi dung nay?"]) }
    static var blockConfirmMessage: String { t(ja: "このユーザーの投稿はすべて非表示になります。ブロックは設定画面から解除できます。", en: "All posts from this user will be hidden. You can unblock from settings.", [.zhHans: "该用户的所有投稿都会被隐藏，之后可在设置中解除屏蔽。", .zhHant: "這位使用者的所有投稿都會被隱藏，之後可在設定中解除封鎖。", .ko: "이 사용자의 모든 게시물이 숨겨집니다. 차단은 설정에서 해제할 수 있습니다.", .es: "Todas las publicaciones de este usuario se ocultaran. Puedes desbloquearlo desde ajustes.", .fr: "Toutes les publications de cet utilisateur seront masquees. Vous pourrez le debloquer dans les reglages.", .de: "Alle Beitraege dieses Nutzers werden ausgeblendet. Du kannst die Blockierung in den Einstellungen aufheben.", .ptBR: "Todas as publicacoes deste usuario serao ocultadas. Voce pode desbloquear nas configuracoes.", .it: "Tutti i post di questo utente verranno nascosti. Potrai sbloccarlo dalle impostazioni.", .th: "โพสต์ทั้งหมดของผู้ใช้นี้จะถูกซ่อน และสามารถปลดบล็อกจากหน้าตั้งค่าได้", .id: "Semua postingan dari pengguna ini akan disembunyikan. Anda dapat membuka blokir dari pengaturan.", .vi: "Tat ca bai dang cua nguoi dung nay se bi an. Ban co the bo chan trong cai dat."]) }
    static var reportTitle: String { t(ja: "通報", en: "Report", [.zhHans: "举报", .zhHant: "檢舉", .ko: "신고", .es: "Reportar", .fr: "Signaler", .de: "Melden", .ptBR: "Denunciar", .it: "Segnala", .th: "รายงาน", .id: "Laporkan", .vi: "Bao cao"]) }
    static var selectReportReason: String { t(ja: "通報理由を選択してください", en: "Select a reason for reporting", [.zhHans: "请选择举报原因", .zhHant: "請選擇檢舉原因", .ko: "신고 사유를 선택해 주세요", .es: "Selecciona un motivo del reporte", .fr: "Selectionnez une raison du signalement", .de: "Waehle einen Meldegrund", .ptBR: "Selecione um motivo para a denuncia", .it: "Seleziona un motivo della segnalazione", .th: "เลือกเหตุผลในการรายงาน", .id: "Pilih alasan pelaporan", .vi: "Chon ly do bao cao"]) }
    static var reportFooter: String { t(ja: "通報内容は24時間以内に確認し、違反が確認された場合はコンテンツの削除およびユーザーの利用停止などの対応を行います。", en: "Reports will be reviewed within 24 hours. If a violation is confirmed, the content will be removed and the user may be suspended.", [.zhHans: "举报内容会在 24 小时内审核，如确认违规，将删除内容并可能暂停该用户。", .zhHant: "檢舉內容會在 24 小時內審核，如確認違規，將刪除內容並可能暫停該使用者。", .ko: "신고 내용은 24시간 이내에 검토되며, 위반이 확인되면 콘텐츠 삭제 및 이용 정지 등의 조치가 이루어질 수 있습니다.", .es: "Los reportes se revisaran en 24 horas. Si se confirma una infraccion, el contenido se eliminara y el usuario podria ser suspendido.", .fr: "Les signalements seront examines sous 24 heures. En cas d'infraction confirmee, le contenu sera supprime et l'utilisateur pourra etre suspendu.", .de: "Meldungen werden innerhalb von 24 Stunden geprueft. Bei bestaetigtem Verstoss wird der Inhalt entfernt und der Nutzer kann gesperrt werden.", .ptBR: "As denuncias serao analisadas em ate 24 horas. Se a violacao for confirmada, o conteudo sera removido e o usuario podera ser suspenso.", .it: "Le segnalazioni saranno esaminate entro 24 ore. Se viene confermata una violazione, il contenuto verra rimosso e l'utente potra essere sospeso.", .th: "รายงานจะได้รับการตรวจสอบภายใน 24 ชั่วโมง หากพบการละเมิด จะลบเนื้อหาและอาจระงับการใช้งานของผู้ใช้", .id: "Laporan akan ditinjau dalam 24 jam. Jika pelanggaran dikonfirmasi, konten akan dihapus dan pengguna dapat ditangguhkan.", .vi: "Bao cao se duoc xem xet trong vong 24 gio. Neu xac nhan co vi pham, noi dung se bi xoa va nguoi dung co the bi dinh chi."]) }

    // ── 通報理由 ──
    static var reportReasons: [String] {
        switch lang {
        case .ja:
            return ["スパム・広告", "暴言・誹謗中傷", "不適切なコンテンツ", "なりすまし", "その他"]
        case .zhHans:
            return ["垃圾信息 / 广告", "辱骂 / 骚扰", "不当内容", "冒充他人", "其他"]
        case .zhHant:
            return ["垃圾訊息 / 廣告", "辱罵 / 騷擾", "不當內容", "冒充他人", "其他"]
        case .ko:
            return ["스팸 / 광고", "폭언 / 괴롭힘", "부적절한 콘텐츠", "사칭", "기타"]
        case .es:
            return ["Spam / Publicidad", "Abuso / Acoso", "Contenido inapropiado", "Suplantacion", "Otro"]
        case .fr:
            return ["Spam / Publicite", "Abus / Harcelement", "Contenu inapproprie", "Usurpation d'identite", "Autre"]
        case .de:
            return ["Spam / Werbung", "Beleidigung / Belaestigung", "Unangemessene Inhalte", "Identitaetsmissbrauch", "Sonstiges"]
        case .ptBR:
            return ["Spam / Publicidade", "Abuso / Assedio", "Conteudo inadequado", "Falsidade ideologica", "Outro"]
        case .it:
            return ["Spam / Pubblicita", "Abusi / Molestie", "Contenuto inappropriato", "Impersonificazione", "Altro"]
        case .th:
            return ["สแปม / โฆษณา", "คำด่า / การคุกคาม", "เนื้อหาไม่เหมาะสม", "สวมรอยผู้อื่น", "อื่น ๆ"]
        case .id:
            return ["Spam / Iklan", "Ucapan kasar / Pelecehan", "Konten tidak pantas", "Penyamaran", "Lainnya"]
        case .vi:
            return ["Spam / Quang cao", "Xuc pham / Quay roi", "Noi dung khong phu hop", "Mao danh", "Khac"]
        case .en:
            return ["Spam / Advertising", "Abusive / Harassment", "Inappropriate Content", "Impersonation", "Other"]
        }
    }

    // ── バブルメニュー ──
    static var me: String { t(ja: "自分", en: "Me", [.zhHans: "我", .zhHant: "我", .ko: "나", .es: "Yo", .fr: "Moi", .de: "Ich", .ptBR: "Eu", .it: "Io", .th: "ฉัน", .id: "Saya", .vi: "Toi"]) }
    static var unlike: String { t(ja: "お気に入り解除", en: "Remove Favorite", [.zhHans: "取消收藏", .zhHant: "取消收藏", .ko: "즐겨찾기 해제", .es: "Quitar de favoritos", .fr: "Retirer des favoris", .de: "Aus Favoriten entfernen", .ptBR: "Remover dos favoritos", .it: "Rimuovi dai preferiti", .th: "ลบออกจากรายการโปรด", .id: "Hapus dari favorit", .vi: "Bo yeu thich"]) }
    static var report: String { t(ja: "通報する", en: "Report", [.zhHans: "举报", .zhHant: "檢舉", .ko: "신고하기", .es: "Reportar", .fr: "Signaler", .de: "Melden", .ptBR: "Denunciar", .it: "Segnala", .th: "รายงาน", .id: "Laporkan", .vi: "Bao cao"]) }
    static var blockUser: String { t(ja: "このユーザーをブロック", en: "Block this user", [.zhHans: "屏蔽此用户", .zhHant: "封鎖這位使用者", .ko: "이 사용자 차단", .es: "Bloquear a este usuario", .fr: "Bloquer cet utilisateur", .de: "Diesen Nutzer blockieren", .ptBR: "Bloquear este usuario", .it: "Blocca questo utente", .th: "บล็อกผู้ใช้นี้", .id: "Blokir pengguna ini", .vi: "Chan nguoi dung nay"]) }
    static var hideThisPost: String { t(ja: "この投稿を非表示", en: "Hide this whisper", [.zhHans: "隐藏这条轻语", .zhHant: "隱藏這則輕語", .ko: "이 속삭임 숨기기", .es: "Ocultar este susurro", .fr: "Masquer ce murmure", .de: "Dieses Fluestern ausblenden", .ptBR: "Ocultar este sussurro", .it: "Nascondi questo sussurro", .th: "ซ่อนข้อความนี้", .id: "Sembunyikan bisikan ini", .vi: "An loi thi tham nay"]) }

    // ── 日記フィルター ──
    static var filterAll: String { t(ja: "すべて", en: "All", [.zhHans: "全部", .zhHant: "全部", .ko: "전체", .es: "Todo", .fr: "Tout", .de: "Alle", .ptBR: "Tudo", .it: "Tutto", .th: "ทั้งหมด", .id: "Semua", .vi: "Tat ca"]) }
    static var filterLiked: String { t(ja: "お気に入り", en: "Favs", [.zhHans: "收藏", .zhHant: "收藏", .ko: "즐겨찾기", .es: "Favs", .fr: "Favoris", .de: "Favs", .ptBR: "Favs", .it: "Preferiti", .th: "โปรด", .id: "Favorit", .vi: "Thich"]) }
    static var filterMine: String { t(ja: "自分", en: "Mine", [.zhHans: "我的", .zhHant: "我的", .ko: "내 글", .es: "Mío", .fr: "Moi", .de: "Meine", .ptBR: "Meus", .it: "Miei", .th: "ของฉัน", .id: "Saya", .vi: "Toi"]) }
    static var filterMorning: String { t(ja: "朝", en: "AM", [.zhHans: "早晨", .zhHant: "早晨", .ko: "아침", .es: "AM", .fr: "Matin", .de: "Früh", .ptBR: "Manhã", .it: "Matt.", .th: "เช้า", .id: "Pagi", .vi: "Sang"]) }
    static var filterDaytime: String { t(ja: "昼", en: "Day", [.zhHans: "白天", .zhHant: "白天", .ko: "낮", .es: "Día", .fr: "Jour", .de: "Tag", .ptBR: "Dia", .it: "Giorno", .th: "กลางวัน", .id: "Siang", .vi: "Ngay"]) }
    static var filterEvening: String { t(ja: "夕方", en: "Eve", [.zhHans: "傍晚", .zhHant: "傍晚", .ko: "저녁", .es: "Tarde", .fr: "Soir", .de: "Abend", .ptBR: "Tarde", .it: "Sera", .th: "เย็น", .id: "Sore", .vi: "Chieu"]) }
    static var filterNight: String { t(ja: "夜", en: "Night", [.zhHans: "夜晚", .zhHant: "夜晚", .ko: "밤", .es: "Noche", .fr: "Nuit", .de: "Nacht", .ptBR: "Noite", .it: "Notte", .th: "คืน", .id: "Malam", .vi: "Dem"]) }
    static var filterStatus: String { t(ja: "軌跡", en: "Trace", [.zhHans: "轨迹", .zhHant: "軌跡", .ko: "기록", .es: "Rastro", .fr: "Trace", .de: "Spur", .ptBR: "Trilha", .it: "Traccia", .th: "ร่องรอย", .id: "Jejak", .vi: "Dau vet"]) }
    static var filterVillager: String { t(ja: "村人", en: "NPC", [.zhHans: "村民", .zhHant: "村民", .ko: "주민", .es: "NPC", .fr: "PNJ", .de: "NPC", .ptBR: "NPC", .it: "NPC", .th: "ชาวบ้าน", .id: "NPC", .vi: "NPC"]) }
    static var myPosts: String { t(ja: "自分の投稿", en: "My Whispers", [.zhHans: "我的轻语", .zhHant: "我的輕語", .ko: "내 속삭임", .es: "Mis susurros", .fr: "Mes murmures", .de: "Meine Fluester", .ptBR: "Meus sussurros", .it: "I miei sussurri", .th: "เสียงกระซิบของฉัน", .id: "Bisikanku", .vi: "Loi thi tham cua toi"]) }
    static var givenLikes: String { t(ja: "お気に入り数", en: "Favorites", [.zhHans: "收藏数", .zhHant: "收藏數", .ko: "즐겨찾기 수", .es: "Favoritos", .fr: "Favoris", .de: "Favoriten", .ptBR: "Favoritos", .it: "Preferiti", .th: "จำนวนรายการโปรด", .id: "Favorit", .vi: "So luot yeu thich"]) }

    // ── 日記 / 村人 ──
    static var villagerWords: String { t(ja: "村人からの一言", en: "Villager's Words", [.zhHans: "村民的一句话", .zhHant: "村民的一句話", .ko: "마을 사람의 한마디", .es: "Palabras del aldeano", .fr: "Les mots du villageois", .de: "Worte eines Dorfbewohners", .ptBR: "Palavras do morador", .it: "Le parole dell'abitante", .th: "ถ้อยคำจากชาวบ้าน", .id: "Kata-kata penduduk", .vi: "Loi nhan cua dan lang"]) }
    static var noPostToday: String { t(ja: "今日はまだつぶやいていないようだね。何か思ったことがあったら、泡に乗せて流してごらん。", en: "You haven't posted anything today. If you have a thought, put it in a bubble and let it flow.", [.zhHans: "今天你似乎还没有发过轻语。如果有什么想法，就把它放进泡泡里让它漂走吧。", .zhHant: "今天你似乎還沒有發過輕語。如果有什麼想法，就把它放進泡泡裡讓它漂走吧。", .ko: "오늘은 아직 속삭임을 남기지 않았네요. 떠오른 생각이 있다면 버블에 담아 흘려보세요.", .es: "Parece que aun no has publicado nada hoy. Si tienes un pensamiento, ponlo en una burbuja y dejalo fluir.", .fr: "Vous n'avez encore rien publie aujourd'hui. Si une pensee vous vient, mettez-la dans une bulle et laissez-la deriver.", .de: "Du hast heute noch nichts gepostet. Wenn dir etwas durch den Kopf geht, leg es in eine Blase und lass es treiben.", .ptBR: "Parece que voce ainda nao publicou nada hoje. Se tiver algum pensamento, coloque-o em uma bolha e deixe fluir.", .it: "Sembra che oggi tu non abbia ancora pubblicato nulla. Se ti viene in mente qualcosa, mettilo in una bolla e lascialo andare.", .th: "วันนี้ดูเหมือนคุณยังไม่ได้โพสต์อะไรเลย ถ้ามีอะไรผุดขึ้นมา ก็ใส่มันลงในบับเบิลแล้วปล่อยให้ลอยไป", .id: "Sepertinya kamu belum memposting apa pun hari ini. Jika ada sesuatu di pikiranmu, masukkan ke gelembung dan biarkan mengalir.", .vi: "Hinh nhu hom nay ban van chua dang gi ca. Neu co dieu gi do thoang qua, hay dat no vao mot bong bong va de no troi di."]) }
    static var failedToLoad: String { t(ja: "読み込めませんでした", en: "Failed to load", [.zhHans: "加载失败", .zhHant: "載入失敗", .ko: "불러오지 못했습니다", .es: "No se pudo cargar", .fr: "Chargement impossible", .de: "Laden fehlgeschlagen", .ptBR: "Falha ao carregar", .it: "Caricamento non riuscito", .th: "โหลดไม่สำเร็จ", .id: "Gagal memuat", .vi: "Tai khong thanh cong"]) }

    // ── アカウント ──
    static var appleLinked: String { t(ja: "Apple連携済み", en: "Apple Linked", [.zhHans: "已连接 Apple", .zhHant: "已連接 Apple", .ko: "Apple 연동됨", .es: "Apple vinculado", .fr: "Apple lie", .de: "Apple verknuepft", .ptBR: "Apple vinculado", .it: "Apple collegato", .th: "เชื่อมต่อ Apple แล้ว", .id: "Apple tertaut", .vi: "Da lien ket Apple"]) }
    static var notLinked: String { t(ja: "未連携", en: "Not Linked", [.zhHans: "未连接", .zhHant: "未連接", .ko: "연동 안 됨", .es: "Sin vincular", .fr: "Non lie", .de: "Nicht verknuepft", .ptBR: "Nao vinculado", .it: "Non collegato", .th: "ยังไม่เชื่อมต่อ", .id: "Belum tertaut", .vi: "Chua lien ket"]) }
    static var transferNote: String { t(ja: "別の端末でも同じApple IDでサインインすると、データが引き継がれます", en: "Sign in with the same Apple ID on another device to transfer your data.", [.zhHans: "在其他设备上使用同一个 Apple ID 登录即可继承数据。", .zhHant: "在其他裝置上使用同一個 Apple ID 登入即可移轉資料。", .ko: "다른 기기에서도 같은 Apple ID로 로그인하면 데이터를 이어받을 수 있습니다.", .es: "Inicia sesion con el mismo Apple ID en otro dispositivo para transferir tus datos.", .fr: "Connectez-vous avec le meme identifiant Apple sur un autre appareil pour transferer vos donnees.", .de: "Melde dich auf einem anderen Geraet mit derselben Apple-ID an, um deine Daten zu uebertragen.", .ptBR: "Entre com o mesmo Apple ID em outro dispositivo para transferir seus dados.", .it: "Accedi con lo stesso Apple ID su un altro dispositivo per trasferire i dati.", .th: "ลงชื่อเข้าใช้ด้วย Apple ID เดิมบนอุปกรณ์อื่นเพื่อย้ายข้อมูล", .id: "Masuk dengan Apple ID yang sama di perangkat lain untuk memindahkan data Anda.", .vi: "Dang nhap bang cung Apple ID tren thiet bi khac de chuyen du lieu cua ban."]) }
    static var signOut: String { t(ja: "サインアウト", en: "Sign Out", [.zhHans: "退出登录", .zhHant: "登出", .ko: "로그아웃", .es: "Cerrar sesion", .fr: "Se deconnecter", .de: "Abmelden", .ptBR: "Sair", .it: "Esci", .th: "ออกจากระบบ", .id: "Keluar", .vi: "Dang xuat"]) }
    static var signedOut: String { t(ja: "サインアウトしました", en: "Signed out successfully", [.zhHans: "已成功退出登录", .zhHant: "已成功登出", .ko: "로그아웃되었습니다", .es: "Sesion cerrada correctamente", .fr: "Deconnexion reussie", .de: "Erfolgreich abgemeldet", .ptBR: "Sessao encerrada com sucesso", .it: "Disconnessione avvenuta", .th: "ออกจากระบบแล้ว", .id: "Berhasil keluar", .vi: "Da dang xuat thanh cong"]) }
    static var appleSignInNote: String { t(ja: "Appleでサインインすると、機種変更時にデータを引き継げます", en: "Sign in with Apple to transfer data when changing devices.", [.zhHans: "使用 Apple 登录后，可在更换设备时继承数据。", .zhHant: "使用 Apple 登入後，可在更換裝置時移轉資料。", .ko: "Apple로 로그인하면 기기 변경 시 데이터를 이어받을 수 있습니다.", .es: "Inicia sesion con Apple para transferir tus datos al cambiar de dispositivo.", .fr: "Connectez-vous avec Apple pour transferer vos donnees lors d'un changement d'appareil.", .de: "Melde dich mit Apple an, um deine Daten beim Geraetewechsel zu uebertragen.", .ptBR: "Entre com a Apple para transferir seus dados ao trocar de dispositivo.", .it: "Accedi con Apple per trasferire i tuoi dati quando cambi dispositivo.", .th: "ลงชื่อเข้าใช้ด้วย Apple เพื่อย้ายข้อมูลเมื่อเปลี่ยนอุปกรณ์", .id: "Masuk dengan Apple untuk memindahkan data saat berganti perangkat.", .vi: "Dang nhap bang Apple de chuyen du lieu khi doi thiet bi."]) }
    static func appleLinkComplete(count: Int) -> String {
        switch lang {
        case .ja: return "Apple連携完了！\n\(count)件のデータを引き継ぎました"
        case .zhHans: return "Apple 连接完成！\n已转移 \(count) 条数据"
        case .zhHant: return "Apple 連接完成！\n已移轉 \(count) 筆資料"
        case .ko: return "Apple 연동 완료!\n\(count)개의 데이터를 옮겼습니다"
        case .es: return "Vinculacion con Apple completada\n\(count) elementos transferidos"
        case .fr: return "Lien Apple termine\n\(count) elements transferes"
        case .de: return "Apple-Verknuepfung abgeschlossen\n\(count) Elemente uebertragen"
        case .ptBR: return "Vinculacao com Apple concluida\n\(count) itens transferidos"
        case .it: return "Collegamento Apple completato\n\(count) elementi trasferiti"
        case .th: return "เชื่อมต่อ Apple สำเร็จ\nย้ายข้อมูลแล้ว \(count) รายการ"
        case .id: return "Tautan Apple selesai\n\(count) item telah dipindahkan"
        case .vi: return "Lien ket Apple hoan tat\nDa chuyen \(count) muc du lieu"
        case .en: return "Apple link complete!\n\(count) items transferred."
        }
    }

    // ── マージ確認ダイアログ（別端末で Apple 連携済みのケース） ──
    static var continueAction: String { t(ja: "続行", en: "Continue", [.zhHans: "继续", .zhHant: "繼續", .ko: "계속", .es: "Continuar", .fr: "Continuer", .de: "Fortfahren", .ptBR: "Continuar", .it: "Continua", .th: "ดำเนินการต่อ", .id: "Lanjutkan", .vi: "Tiếp tục"]) }
    static var appleLinkMergeTitle: String { t(ja: "このApple IDにはすでにデータがあります", en: "This Apple ID already has data", [.zhHans: "此 Apple ID 已有数据", .zhHant: "此 Apple ID 已有資料", .ko: "이 Apple ID에는 이미 데이터가 있습니다", .es: "Este Apple ID ya tiene datos", .fr: "Cet identifiant Apple possède déjà des données", .de: "Diese Apple-ID enthält bereits Daten", .ptBR: "Este Apple ID já possui dados", .it: "Questo Apple ID ha già dei dati", .th: "Apple ID นี้มีข้อมูลอยู่แล้ว", .id: "Apple ID ini sudah memiliki data", .vi: "Apple ID này đã có dữ liệu"]) }
    static var appleLinkMergeMessage: String { t(ja: "このApple IDにサインインして、この端末の投稿内容を統合します。続行しますか？", en: "Sign in with this Apple ID and merge this device's posts into the account. Continue?", [.zhHans: "使用此 Apple ID 登录并将本设备的内容合并到该账户。是否继续？", .zhHant: "使用此 Apple ID 登入並將本裝置的內容合併到該帳戶。是否繼續？", .ko: "이 Apple ID로 로그인하여 이 기기의 글을 계정에 통합합니다. 계속할까요?", .es: "Inicia sesión con este Apple ID y combina las publicaciones de este dispositivo en la cuenta. ¿Continuar?", .fr: "Connectez-vous avec cet identifiant Apple et fusionnez les publications de cet appareil dans le compte. Continuer?", .de: "Mit dieser Apple-ID anmelden und die Beiträge dieses Geräts ins Konto übernehmen. Fortfahren?", .ptBR: "Entrar com este Apple ID e mesclar as publicações deste dispositivo na conta. Continuar?", .it: "Accedere con questo Apple ID e unire i post di questo dispositivo all'account. Continuare?", .th: "ลงชื่อเข้าใช้ด้วย Apple ID นี้และรวมเนื้อหาของอุปกรณ์นี้เข้ากับบัญชี ต้องการดำเนินการต่อหรือไม่", .id: "Masuk dengan Apple ID ini dan gabungkan kiriman perangkat ini ke akun. Lanjutkan?", .vi: "Đăng nhập bằng Apple ID này và hợp nhất các bài viết của thiết bị này vào tài khoản. Tiếp tục?"]) }
    static func appleLinkMergeComplete(count: Int) -> String {
        switch lang {
        case .ja: return "Apple連携完了！\nこの端末の\(count)件のデータを統合しました"
        case .zhHans: return "Apple 连接完成！\n已合并本设备的 \(count) 条数据"
        case .zhHant: return "Apple 連接完成！\n已合併本裝置的 \(count) 筆資料"
        case .ko: return "Apple 연동 완료!\n이 기기의 \(count)개 데이터를 통합했습니다"
        case .es: return "Vinculación con Apple completada\n\(count) elementos de este dispositivo combinados"
        case .fr: return "Lien Apple terminé\n\(count) éléments de cet appareil fusionnés"
        case .de: return "Apple-Verknüpfung abgeschlossen\n\(count) Elemente dieses Geräts zusammengeführt"
        case .ptBR: return "Vinculação com Apple concluída\n\(count) itens deste dispositivo mesclados"
        case .it: return "Collegamento Apple completato\n\(count) elementi di questo dispositivo uniti"
        case .th: return "เชื่อมต่อ Apple สำเร็จ\nรวมข้อมูล \(count) รายการของอุปกรณ์นี้แล้ว"
        case .id: return "Tautan Apple selesai\n\(count) item perangkat ini telah digabungkan"
        case .vi: return "Liên kết Apple hoàn tất\nĐã hợp nhất \(count) mục từ thiết bị này"
        case .en: return "Apple link complete!\n\(count) items from this device merged."
        }
    }
    static var appleLinkMergeFailed: String { t(ja: "統合に失敗しました。通信環境を確認して、もう一度お試しください。", en: "Merge failed. Please check your connection and try again.", [.zhHans: "合并失败。请检查网络后重试。", .zhHant: "合併失敗。請檢查網路後重試。", .ko: "통합에 실패했습니다. 연결 상태를 확인한 후 다시 시도해 주세요.", .es: "Error al combinar. Verifica tu conexión e inténtalo de nuevo.", .fr: "Échec de la fusion. Vérifiez votre connexion et réessayez.", .de: "Zusammenführen fehlgeschlagen. Bitte Verbindung prüfen und erneut versuchen.", .ptBR: "Falha ao mesclar. Verifique sua conexão e tente novamente.", .it: "Unione non riuscita. Controlla la connessione e riprova.", .th: "การรวมล้มเหลว โปรดตรวจสอบการเชื่อมต่อและลองอีกครั้ง", .id: "Penggabungan gagal. Periksa koneksi dan coba lagi.", .vi: "Hợp nhất thất bại. Vui lòng kiểm tra kết nối và thử lại."]) }

    // ── 利用規約画面 ──
    static var tapBubbleTitle: String { t(ja: "漂うバブルは\n誰かのつぶやき", en: "Bubbles drifting here\nare someone's whisper", [.zhHans: "漂浮的气泡里\n装着某个人的轻语", .zhHant: "漂浮的泡泡裡\n裝著某個人的輕語", .ko: "떠다니는 버블은\n누군가의 속삭임", .es: "Las burbujas que flotan aqui\nson susurros de alguien", .fr: "Les bulles qui derivent ici\nsont les murmures de quelqu'un", .de: "Die treibenden Blasen hier\nsind das Fluestern von jemandem", .ptBR: "As bolhas que flutuam aqui\nsao sussurros de alguem", .it: "Le bolle che fluttuano qui\nsono i sussurri di qualcuno", .th: "บับเบิลที่ลอยอยู่ตรงนี้\nคือเสียงกระซิบของใครบางคน", .id: "Gelembung yang mengapung di sini\nadalah bisikan seseorang", .vi: "Nhung bong bong dang troi o day\nla loi thi tham cua ai do"]) }
    static var tapBubbleSubtitle: String { t(ja: "気になる泡をタップして他人のつぶやきを覗くこともできます。", en: "Tap a bubble to peek at someone else's whisper.", [.zhHans: "点一下在意的气泡，就能看看别人的轻语。", .zhHant: "點一下在意的泡泡，就能看看別人的輕語。", .ko: "궁금한 버블을 탭해 다른 사람의 속삭임을 볼 수 있어요.", .es: "Toca una burbuja para echar un vistazo al susurro de otra persona.", .fr: "Touchez une bulle pour apercevoir le murmure de quelqu'un d'autre.", .de: "Tippe auf eine Blase, um das Fluestern einer anderen Person zu sehen.", .ptBR: "Toque em uma bolha para espiar o sussurro de outra pessoa.", .it: "Tocca una bolla per sbirciare il sussurro di qualcun altro.", .th: "แตะบับเบิลที่สนใจเพื่อแอบดูข้อความของคนอื่นได้", .id: "Ketuk gelembung untuk mengintip bisikan orang lain.", .vi: "Cham vao bong bong de len xem loi thi tham cua nguoi khac."]) }
    static var writeThoughtsTitle: String { t(ja: "自分の思ったことを\nつぶやく", en: "Share what came to mind", [.zhHans: "把想到的事\n轻轻写下来", .zhHant: "把想到的事\n輕輕寫下來", .ko: "떠오른 생각을\n속삭이듯 남기기", .es: "Comparte lo que te vino a la mente", .fr: "Partage ce qui t'est venu a l'esprit", .de: "Teile, was dir in den Sinn kam", .ptBR: "Compartilhe o que veio a sua mente", .it: "Condividi cio che ti e venuto in mente", .th: "เขียนสิ่งที่อยู่ในใจ\nอย่างแผ่วเบา", .id: "Bagikan apa yang terlintas di pikiranmu", .vi: "Chia se dieu vua thoang qua trong dau ban"]) }
    static var writeThoughtsSubtitle: String { t(ja: "一言でも大丈夫です", en: "Even a short line is enough.", [.zhHans: "只写一句也没关系。", .zhHant: "只寫一句也沒關係。", .ko: "짧은 한마디여도 괜찮아요.", .es: "Incluso una frase corta es suficiente.", .fr: "Meme une courte phrase suffit.", .de: "Auch ein kurzer Satz reicht aus.", .ptBR: "Ate uma frase curta ja basta.", .it: "Anche una sola frase va bene.", .th: "แค่ประโยคสั้น ๆ ก็เพียงพอ", .id: "Satu kalimat singkat saja sudah cukup.", .vi: "Chi can mot cau ngan cung du."]) }
    static var welcomeBubbleTitle: String { t(ja: "ようこそ、\nつぶやきバブルへ", en: "Welcome to\nWhisper Bubble", [.zhHans: "欢迎来到\n轻语泡泡", .zhHant: "歡迎來到\n輕語泡泡", .ko: "어서 오세요,\n속삭임 버블에", .es: "Bienvenido a\nWhisper Bubble", .fr: "Bienvenue dans\nWhisper Bubble", .de: "Willkommen bei\nWhisper Bubble", .ptBR: "Bem-vindo ao\nWhisper Bubble", .it: "Benvenuto in\nWhisper Bubble", .th: "ยินดีต้อนรับสู่\nWhisper Bubble", .id: "Selamat datang di\nWhisper Bubble", .vi: "Chao mung den voi\nWhisper Bubble"]) }
    static var welcomeBubbleSubtitle: String { t(ja: "ふと思ったことを、やわらかく流せる場所です", en: "A place where fleeting thoughts drift softly.", [.zhHans: "这里是一个能让转瞬即逝的念头温柔漂流的地方。", .zhHant: "這裡是一個能讓轉瞬即逝的念頭溫柔漂流的地方。", .ko: "스쳐 지나가는 생각을 부드럽게 흘려보낼 수 있는 곳입니다.", .es: "Un lugar donde los pensamientos pasajeros flotan suavemente.", .fr: "Un endroit ou les pensees furtives derivent en douceur.", .de: "Ein Ort, an dem flüchtige Gedanken sanft treiben koennen.", .ptBR: "Um lugar onde pensamentos passageiros flutuam suavemente.", .it: "Un luogo dove i pensieri fugaci scorrono con dolcezza.", .th: "ที่สำหรับปล่อยความคิดแวบผ่านให้ลอยไปอย่างนุ่มนวล", .id: "Tempat di mana pikiran singkat dapat mengalir dengan lembut.", .vi: "Noi nhung suy nghi thoang qua co the troi di mot cach nhe nhang."]) }
    static var welcomeBubbleNote: String { t(ja: "返信も会話もありません。\nただ、小さな言葉が静かに漂います", en: "No replies, no pressure, just small words floating by.", [.zhHans: "没有回复，也没有压力。\n只有一句句小小的话语静静飘过。", .zhHant: "沒有回覆，也沒有壓力。\n只有一句句小小的話語靜靜飄過。", .ko: "답글도 대화도 없어요.\n그저 작은 말들이 조용히 떠다닐 뿐이에요.", .es: "Sin respuestas ni presion,\nsolo pequenas palabras flotando.", .fr: "Pas de reponses, pas de pression,\nseulement de petits mots qui flottent.", .de: "Keine Antworten, kein Druck,\nnur kleine Worte, die vorbeitreiben.", .ptBR: "Sem respostas, sem pressao,\napenas pequenas palavras flutuando.", .it: "Niente risposte, niente pressione,\nsolo piccole parole che scorrono.", .th: "ไม่มีการตอบกลับ ไม่มีความกดดัน\nมีเพียงถ้อยคำเล็ก ๆ ที่ลอยผ่านอย่างเงียบ ๆ", .id: "Tidak ada balasan, tidak ada tekanan,\nhanya kata-kata kecil yang melayang pelan.", .vi: "Khong co tra loi, khong co ap luc,\nchi co nhung cau chu nho troi qua nhe nhang."]) }
    static var welcomeFeatureRead: String { t(ja: "流れてくる言葉を読む", en: "Read drifting whispers", [.zhHans: "读一读漂来的轻语", .zhHant: "讀一讀漂來的輕語", .ko: "흘러오는 속삭임 읽기", .es: "Leer susurros que flotan", .fr: "Lire les murmures qui derivent", .de: "Vorbeiziehende Fluester lesen", .ptBR: "Ler sussurros flutuando", .it: "Leggere sussurri che scorrono", .th: "อ่านข้อความที่ลอยผ่านมา", .id: "Membaca bisikan yang mengalir", .vi: "Doc nhung loi thi tham dang troi"]) }
    static var welcomeFeatureWrite: String { t(ja: "自分の気持ちもそっと流す", en: "Drop your own thought", [.zhHans: "也把自己的心情轻轻放出去", .zhHant: "也把自己的心情輕輕放出去", .ko: "내 마음도 살짝 흘려보내기", .es: "Dejar ir tu propio pensamiento", .fr: "Laisser glisser sa propre pensee", .de: "Eigene Gedanken sanft treiben lassen", .ptBR: "Deixar seu proprio pensamento fluir", .it: "Lasciare andare il proprio pensiero", .th: "ปล่อยความรู้สึกของตัวเองออกไปเบา ๆ", .id: "Biarkan pikiranmu ikut mengalir", .vi: "De cho cam xuc cua minh troi di khe khe"]) }
    static var welcomeFeatureCalm: String { t(ja: "静かな空気のまま過ごせる", en: "Stay in a calm space", [.zhHans: "停留在安静的空气里", .zhHant: "停留在安靜的空氣裡", .ko: "조용한 분위기 그대로 머물기", .es: "Quedarte en un espacio tranquilo", .fr: "Rester dans un espace calme", .de: "In einem ruhigen Raum bleiben", .ptBR: "Permanecer em um espaco calmo", .it: "Restare in uno spazio tranquillo", .th: "อยู่ในบรรยากาศที่สงบ", .id: "Tetap berada di ruang yang tenang", .vi: "O lai trong mot khong gian yen tinh"]) }
    static var termsAgreementTitle: String { t(ja: "利用規約への同意", en: "Terms of Use Agreement", [.zhHans: "同意使用条款", .zhHant: "同意使用條款", .ko: "이용 약관 동의", .es: "Acuerdo de terminos de uso", .fr: "Accord sur les conditions d'utilisation", .de: "Zustimmung zu den Nutzungsbedingungen", .ptBR: "Concordancia com os termos de uso", .it: "Accordo sui termini di utilizzo", .th: "การยอมรับข้อกำหนดการใช้งาน", .id: "Persetujuan syarat penggunaan", .vi: "Dong y dieu khoan su dung"]) }
    static var termsConfirmNote: String { t(ja: "ご利用前に以下をご確認ください", en: "Please confirm the following before use", [.zhHans: "使用前请先确认以下内容。", .zhHant: "使用前請先確認以下內容。", .ko: "이용 전에 아래 내용을 확인해 주세요.", .es: "Confirma lo siguiente antes de usar la app.", .fr: "Veuillez confirmer les points suivants avant utilisation.", .de: "Bitte bestaetige vor der Nutzung die folgenden Punkte.", .ptBR: "Confirme os itens abaixo antes de usar.", .it: "Conferma i seguenti punti prima dell'uso.", .th: "กรุณาตรวจสอบรายการต่อไปนี้ก่อนใช้งาน", .id: "Harap konfirmasi hal-hal berikut sebelum menggunakan.", .vi: "Vui long xac nhan nhung noi dung sau truoc khi su dung."]) }
    static var bulletInappropriate: String { t(ja: "不適切なコンテンツや暴言は禁止です", en: "Inappropriate content and abusive language are prohibited", [.zhHans: "禁止不当内容和辱骂", .zhHant: "禁止不當內容和辱罵", .ko: "부적절한 콘텐츠와 욕설은 금지입니다", .es: "El contenido inapropiado y el lenguaje abusivo están prohibidos", .fr: "Les contenus inappropriés et le langage abusif sont interdits", .de: "Unangemessene Inhalte und beleidigende Sprache sind verboten", .ptBR: "Conteúdo impróprio e linguagem abusiva são proibidos", .it: "Contenuti inappropriati e linguaggio offensivo sono vietati", .th: "ห้ามโพสต์เนื้อหาไม่เหมาะสมและคำหยาบคาย", .id: "Konten tidak pantas dan bahasa kasar dilarang", .vi: "Nội dung không phù hợp và ngôn ngữ xúc phạm bị cấm"]) }
    static var bulletViolation: String { t(ja: "違反コンテンツは削除される場合があります", en: "Violating content may be removed", [.zhHans: "违规内容可能会被删除", .zhHant: "違規內容可能會被刪除", .ko: "위반 콘텐츠는 삭제될 수 있습니다", .es: "El contenido que infrinja las normas puede ser eliminado", .fr: "Le contenu en infraction peut être supprimé", .de: "Verstößende Inhalte können entfernt werden", .ptBR: "Conteúdo que viole as regras pode ser removido", .it: "I contenuti in violazione possono essere rimossi", .th: "เนื้อหาที่ละเมิดกฎอาจถูกลบ", .id: "Konten yang melanggar aturan dapat dihapus", .vi: "Nội dung vi phạm có thể bị xóa"]) }
    static var bulletWidget: String { t(ja: "ウィジェット対応です。ホーム画面のカスタマイズから追加できます。", en: "Widget is available: add it from Home Screen customization.", [.zhHans: "支持小组件，可在主屏幕自定义中添加。", .zhHant: "支援小工具，可從主畫面自訂中加入。", .ko: "위젯을 지원합니다. 홈 화면 사용자화에서 추가하세요.", .es: "Widget disponible: añádelo desde la personalización de la pantalla de inicio.", .fr: "Widget disponible : ajoutez-le depuis la personnalisation de l'écran d'accueil.", .de: "Widget verfügbar: Füge es über die Anpassung des Startbildschirms hinzu.", .ptBR: "Widget disponível: adicione-o pela personalização da tela inicial.", .it: "Widget disponibile: aggiungilo dalla personalizzazione della schermata Home.", .th: "รองรับวิดเจ็ต สามารถเพิ่มได้จากการปรับแต่งหน้าจอหลัก", .id: "Widget tersedia: tambahkan dari kustomisasi Layar Utama.", .vi: "Widget khả dụng: thêm từ tùy chỉnh Màn hình chính."]) }
    static var readTerms: String { t(ja: "利用規約", en: "Terms of Use", [.zhHans: "使用条款", .zhHant: "使用條款", .ko: "이용 약관", .es: "Términos de uso", .fr: "Conditions d'utilisation", .de: "Nutzungsbedingungen", .ptBR: "Termos de uso", .it: "Termini di utilizzo", .th: "ข้อกำหนดการใช้งาน", .id: "Ketentuan penggunaan", .vi: "Điều khoản sử dụng"]) }
    static var readPrivacy: String { t(ja: "プライバシーポリシー", en: "Privacy Policy", [.zhHans: "隐私政策", .zhHant: "隱私權政策", .ko: "개인정보 처리방침", .es: "Política de privacidad", .fr: "Politique de confidentialité", .de: "Datenschutzrichtlinie", .ptBR: "Política de privacidade", .it: "Informativa sulla privacy", .th: "นโยบายความเป็นส่วนตัว", .id: "Kebijakan privasi", .vi: "Chính sách quyền riêng tư"]) }
    static var agreeTerms: String { t(ja: "利用規約とプライバシーポリシーに同意します", en: "I agree to the Terms of Use and Privacy Policy", [.zhHans: "我同意使用条款与隐私政策", .zhHant: "我同意使用條款與隱私權政策", .ko: "이용 약관 및 개인정보 처리방침에 동의합니다", .es: "Acepto los Términos de uso y la Política de privacidad", .fr: "J'accepte les Conditions d'utilisation et la Politique de confidentialité", .de: "Ich stimme den Nutzungsbedingungen und der Datenschutzrichtlinie zu", .ptBR: "Concordo com os Termos de uso e a Política de privacidade", .it: "Accetto i Termini di utilizzo e l'Informativa sulla privacy", .th: "ฉันยอมรับข้อกำหนดการใช้งานและนโยบายความเป็นส่วนตัว", .id: "Saya setuju dengan Ketentuan Penggunaan dan Kebijakan Privasi", .vi: "Tôi đồng ý với Điều khoản sử dụng và Chính sách quyền riêng tư"]) }
    static var agreeAndStart: String { t(ja: "同意して始める", en: "Agree and Start", [.zhHans: "同意并开始", .zhHant: "同意並開始", .ko: "동의하고 시작하기", .es: "Aceptar y empezar", .fr: "Accepter et commencer", .de: "Zustimmen und starten", .ptBR: "Concordar e começar", .it: "Accetta e inizia", .th: "ยอมรับและเริ่มต้น", .id: "Setuju dan mulai", .vi: "Đồng ý và bắt đầu"]) }
    static var beginButton: String { t(ja: "はじめる", en: "Begin", [.zhHans: "开始", .zhHant: "開始", .ko: "시작하기", .es: "Empezar", .fr: "Commencer", .de: "Starten", .ptBR: "Começar", .it: "Inizia", .th: "เริ่มต้น", .id: "Mulai", .vi: "Bắt đầu"]) }
    static var noReplyNote: String { t(ja: "返信も会話もない、静かな場所", en: "No replies or conversations, just quiet whispers.", [.zhHans: "没有回复也没有对话，只有安静的轻语。", .zhHant: "沒有回覆也沒有對話，只有安靜的輕語。", .ko: "답글도 대화도 없이, 조용한 속삭임만 있는 곳.", .es: "Sin respuestas ni conversaciones, solo susurros tranquilos.", .fr: "Ni reponses ni conversations, seulement des murmures tranquilles.", .de: "Keine Antworten oder Gespräche, nur stille Flüstern.", .ptBR: "Sem respostas nem conversas, apenas sussurros tranquilos.", .it: "Niente risposte o conversazioni, solo sussurri silenziosi.", .th: "ไม่มีการตอบกลับหรือบทสนทนา มีเพียงเสียงกระซิบเงียบ ๆ", .id: "Tanpa balasan atau percakapan, hanya bisikan yang tenang.", .vi: "Không có trả lời hay trò chuyện, chỉ có những lời thì thầm yên tĩnh."]) }

    // ── Onboarding Feature Details ──
    static var featureReadTitle: String { t(ja: "流れてくる言葉を読む", en: "Read drifting whispers", [.zhHans: "读漂来的轻语", .zhHant: "讀漂來的輕語", .ko: "흘러오는 속삭임 읽기", .es: "Leer susurros que fluyen", .fr: "Lire les murmures qui derivent", .de: "Treibende Fluester lesen", .ptBR: "Ler sussurros que passam", .it: "Leggere i sussurri che scorrono", .th: "อ่านข้อความที่ลอยมา", .id: "Membaca bisikan yang mengalir", .vi: "Doc nhung loi thi tham troi qua"]) }
    static var featureReadDesc: String { t(ja: "匿名のつぶやきが泡のように画面を漂います。\nただ眺めるだけでも、気になる泡をタップして\n記憶に残すこともできます。", en: "Anonymous thoughts drift across the screen like bubbles in water. You can simply watch them float by, or pop one to save it.", [.zhHans: "匿名的轻语会像泡泡一样在画面中漂浮。\n你可以只是静静看着它们经过，\n也可以点开在意的泡泡，把它留在记忆里。", .zhHant: "匿名的輕語會像泡泡一樣在畫面中漂浮。\n你可以只是靜靜看著它們經過，\n也可以點開在意的泡泡，把它留在記憶裡。", .ko: "익명의 속삭임이 물속의 버블처럼 화면 위를 떠다닙니다.\n그저 바라보고 있어도 좋고,\n마음에 드는 버블을 눌러 기억에 남길 수도 있어요.", .es: "Pensamientos anonimos flotan por la pantalla como burbujas en el agua.\nPuedes limitate a observarlos pasar\nu tocar uno para guardarlo.", .fr: "Des pensees anonymes derivent a l'ecran comme des bulles dans l'eau.\nVous pouvez simplement les regarder passer\nou toucher une bulle pour la conserver.", .de: "Anonyme Gedanken treiben wie Blasen im Wasser ueber den Bildschirm.\nDu kannst ihnen einfach zusehen\noder eine interessante Blase antippen und behalten.", .ptBR: "Pensamentos anonimos flutuam pela tela como bolhas na agua.\nVoce pode apenas observa-los passar\nou tocar em uma bolha para guarda-la.", .it: "Pensieri anonimi scorrono sullo schermo come bolle nell'acqua.\nPuoi semplicemente guardarli passare\noppure toccare una bolla per conservarla.", .th: "ข้อความนิรนามจะลอยไปมาบนหน้าจอเหมือนบับเบิลในน้ำ\nคุณจะปล่อยให้มันลอยผ่านไปก็ได้\nหรือแตะบับเบิลที่สนใจเพื่อเก็บไว้ในความทรงจำก็ได้", .id: "Pikiran anonim mengalir di layar seperti gelembung di air.\nKamu bisa hanya menontonnya lewat\natau mengetuk satu gelembung untuk menyimpannya.", .vi: "Nhung suy nghi an danh troi tren man hinh nhu bong bong trong nuoc.\nBan co the chi ngoi nhin chung troi qua\nhoac cham vao mot bong bong de luu lai."]) }
    static var featureWriteTitle: String { t(ja: "自分の気持ちもそっと流す", en: "Drop your own thought", [.zhHans: "也把自己的心情轻轻放出去", .zhHant: "也把自己的心情輕輕放出去", .ko: "내 마음도 살짝 흘려보내기", .es: "Dejar ir tu propio pensamiento", .fr: "Laisser glisser sa propre pensee", .de: "Eigene Gedanken treiben lassen", .ptBR: "Deixar seu proprio pensamento fluir", .it: "Lasciare andare il proprio pensiero", .th: "ปล่อยความรู้สึกของตัวเองออกไปเบา ๆ", .id: "Biarkan pikiranmu ikut mengalir", .vi: "De cho cam xuc cua minh troi di khe khe"]) }
    static var featureWriteDesc: String { t(ja: "今の気持ちを書いて、そっと流す。\nフォロワーも「いいね」もない。\nあなたの言葉がただ静かに漂うだけ。", en: "Write whatever is on your mind and let it flow. No followers, no likes — just your quiet whisper joining the stream.", [.zhHans: "把现在的心情写下来，轻轻放出去。\n没有粉丝，也没有点赞。\n只有你的话语静静地漂浮着。", .zhHant: "把現在的心情寫下來，輕輕放出去。\n沒有粉絲，也沒有按讚。\n只有你的話語靜靜地漂浮著。", .ko: "지금의 마음을 적어 살짝 흘려보내세요.\n팔로워도, 좋아요도 없어요.\n당신의 말이 그저 조용히 떠다닐 뿐입니다.", .es: "Escribe lo que sientes ahora y dejalo fluir.\nNo hay seguidores ni me gusta.\nSolo tus palabras flotando en silencio.", .fr: "Ecrivez ce que vous ressentez et laissez-le glisser.\nPas d'abonnes, pas de likes.\nJuste vos mots qui derivent en silence.", .de: "Schreibe auf, was du gerade fuehlst, und lass es treiben.\nKeine Follower, keine Likes.\nNur deine Worte, die still vorbeiziehen.", .ptBR: "Escreva o que esta sentindo e deixe fluir.\nSem seguidores, sem curtidas.\nApenas suas palavras flutuando em silencio.", .it: "Scrivi cio che provi ora e lascialo scorrere.\nNiente follower, niente like.\nSolo le tue parole che fluttuano in silenzio.", .th: "เขียนความรู้สึกตอนนี้แล้วปล่อยให้ลอยออกไป\nไม่มีผู้ติดตาม ไม่มีไลก์\nมีเพียงถ้อยคำของคุณที่ลอยอย่างเงียบ ๆ", .id: "Tuliskan apa yang kamu rasakan sekarang lalu biarkan mengalir.\nTidak ada pengikut, tidak ada suka.\nHanya kata-katamu yang melayang tenang.", .vi: "Hay viet cam xuc luc nay va de no troi di.\nKhong co nguoi theo doi, khong co luot thich.\nChi co nhung cau chu cua ban lang le troi qua."]) }
    static var featureMemoryTitle: String { t(ja: "あなたの泡は記憶に残る", en: "Your bubbles live on", [.zhHans: "你的泡泡会留在记忆里", .zhHant: "你的泡泡會留在記憶裡", .ko: "당신의 버블은 기억에 남아요", .es: "Tus burbujas permanecen", .fr: "Vos bulles restent en memoire", .de: "Deine Blasen bleiben erhalten", .ptBR: "Suas bolhas permanecem", .it: "Le tue bolle restano", .th: "บับเบิลของคุณจะยังคงอยู่ในความทรงจำ", .id: "Gelembungmu tetap tersimpan", .vi: "Nhung bong bong cua ban se con o lai"]) }
    static var featureMemoryDesc: String { t(ja: "流した泡や、お気に入りの泡は\n「記憶」にそっと残ります。\nいつでも読み返せる、自分だけの静かな日記。", en: "Every bubble you post or favorite from others is kept in your Memory page. Look back anytime — like flipping through a quiet diary only you can read.", [.zhHans: "你发出的泡泡，或收藏的泡泡，\n都会静静留在“记忆”里。\n随时都能重读，就像一本只属于你的安静日记。", .zhHant: "你發出的泡泡，或收藏的泡泡，\n都會靜靜留在「記憶」裡。\n隨時都能重讀，就像一本只屬於你的安靜日記。", .ko: "내가 띄운 버블과 즐겨찾기한 버블은\n'기억'에 조용히 남습니다.\n언제든 다시 읽을 수 있는, 나만의 조용한 일기 같아요.", .es: "Las burbujas que publicas y las que marcas como favoritas\nse guardan en tu pagina Memory.\nPuedes volver a ellas cuando quieras, como un diario silencioso solo para ti.", .fr: "Les bulles que vous publiez et celles que vous mettez en favori\nrestent discretement dans votre page Memoire.\nVous pouvez les relire a tout moment, comme un journal intime et paisible.", .de: "Die Blasen, die du sendest oder als Favorit speicherst,\nbleiben still in deiner Memory-Seite erhalten.\nDu kannst jederzeit zu ihnen zurueckkehren, wie zu einem ruhigen Tagebuch nur fuer dich.", .ptBR: "As bolhas que voce publica e as favoritas de outras pessoas\nficam guardadas na sua pagina Memory.\nVolte a elas quando quiser, como um diario silencioso so seu.", .it: "Le bolle che pubblichi e quelle che aggiungi ai preferiti\nrestano nella tua pagina Memory.\nPuoi rileggerle quando vuoi, come un diario silenzioso tutto tuo.", .th: "บับเบิลที่คุณโพสต์และบับเบิลที่คุณชื่นชอบ\nจะถูกเก็บไว้อย่างเงียบ ๆ ในหน้า Memory\nคุณกลับมาอ่านได้ทุกเมื่อ เหมือนไดอารี่ส่วนตัวที่สงบ", .id: "Gelembung yang kamu kirim dan yang kamu favoritkan\nakan tersimpan diam-diam di halaman Memory.\nKamu bisa membacanya kembali kapan saja, seperti buku harian tenang milikmu sendiri.", .vi: "Nhung bong bong ban dang len va nhung bong bong ban yeu thich\nse duoc luu lai trong trang Memory.\nBan co the doc lai bat cu luc nao, nhu mot cuon nhat ky yen lang cua rieng minh."]) }

    // ── Paywall ──
    static var subscriptionAutoRenew: String { t(ja: "サブスクリプションは期間終了の24時間前までに解約しない限り自動更新されます。お支払いはApple IDに請求されます。", en: "Subscriptions auto-renew unless cancelled at least 24 hours before the end of the period. Payment is charged to your Apple ID.", [.zhHans: "订阅会自动续费，除非你在到期前至少 24 小时取消。费用将计入你的 Apple ID。", .zhHant: "訂閱會自動續費，除非你在到期前至少 24 小時取消。費用將計入你的 Apple ID。", .ko: "구독은 기간 종료 24시간 전까지 취소하지 않으면 자동 갱신되며, 결제는 Apple ID로 청구됩니다.", .es: "Las suscripciones se renuevan automaticamente salvo que se cancelen al menos 24 horas antes del final del periodo. El pago se carga a tu Apple ID.", .fr: "Les abonnements sont renouveles automatiquement sauf annulation au moins 24 heures avant la fin de la periode. Le paiement est facture a votre identifiant Apple.", .de: "Abonnements verlaengern sich automatisch, sofern sie nicht mindestens 24 Stunden vor Ablauf gekuendigt werden. Die Zahlung wird deiner Apple-ID belastet.", .ptBR: "As assinaturas sao renovadas automaticamente, a menos que sejam canceladas pelo menos 24 horas antes do fim do periodo. O pagamento e cobrado do seu Apple ID.", .it: "Gli abbonamenti si rinnovano automaticamente se non vengono annullati almeno 24 ore prima della fine del periodo. Il pagamento viene addebitato sul tuo Apple ID.", .th: "การสมัครสมาชิกจะต่ออายุอัตโนมัติ เว้นแต่จะยกเลิกอย่างน้อย 24 ชั่วโมงก่อนสิ้นสุดรอบบิล โดยจะเรียกเก็บเงินผ่าน Apple ID ของคุณ", .id: "Langganan diperpanjang otomatis kecuali dibatalkan setidaknya 24 jam sebelum periode berakhir. Pembayaran dibebankan ke Apple ID Anda.", .vi: "Dang ky se tu dong gia han neu khong huy it nhat 24 gio truoc khi ket thuc chu ky. Thanh toan se duoc tinh vao Apple ID cua ban."]) }
    static var manageSubscription: String { t(ja: "管理・解約: 設定 → [自分の名前] → サブスクリプション", en: "Manage/Cancel: Settings → [Your Name] → Subscriptions", [.zhHans: "管理/取消：设置 → [你的名字] → 订阅", .zhHant: "管理/取消：設定 → [你的名字] → 訂閱", .ko: "관리/해지: 설정 → [내 이름] → 구독", .es: "Gestionar/Cancelar: Ajustes → [Tu nombre] → Suscripciones", .fr: "Gerer/Annuler : Reglages → [Votre nom] → Abonnements", .de: "Verwalten/Kuendigen: Einstellungen → [Dein Name] → Abonnements", .ptBR: "Gerenciar/Cancelar: Ajustes → [Seu nome] → Assinaturas", .it: "Gestisci/Annulla: Impostazioni → [Il tuo nome] → Abbonamenti", .th: "จัดการ/ยกเลิก: การตั้งค่า → [ชื่อของคุณ] → การสมัครรับ", .id: "Kelola/Batalkan: Pengaturan → [Nama Anda] → Langganan", .vi: "Quan ly/Huy: Cai dat → [Ten cua ban] → Dang ky"]) }

    // ── パスコード設定 ──
    static var passcodeSetup: String { t(ja: "パスコード設定", en: "Passcode Setup", [.zhHans: "密码设置", .zhHant: "密碼設定", .ko: "암호 설정", .es: "Configurar código", .fr: "Configuration du code", .de: "Code einrichten", .ptBR: "Configurar código", .it: "Imposta codice", .th: "ตั้งค่ารหัสผ่าน", .id: "Atur kode sandi", .vi: "Cài đặt mã khóa"]) }
    static var passcodeNewHint: String { t(ja: "新しいパスコード（4桁）", en: "New passcode (4 digits)", [.zhHans: "新密码（4位数）", .zhHant: "新密碼（4位數）", .ko: "새 암호 (4자리)", .es: "Nuevo código (4 dígitos)", .fr: "Nouveau code (4 chiffres)", .de: "Neuer Code (4 Ziffern)", .ptBR: "Novo código (4 dígitos)", .it: "Nuovo codice (4 cifre)", .th: "รหัสผ่านใหม่ (4 หลัก)", .id: "Kode sandi baru (4 digit)", .vi: "Mã khóa mới (4 chữ số)"]) }
    static var passcodeConfirmHint: String { t(ja: "確認のためもう一度入力", en: "Enter again to confirm", [.zhHans: "请再次输入以确认", .zhHant: "請再次輸入以確認", .ko: "확인을 위해 다시 입력", .es: "Ingresa de nuevo para confirmar", .fr: "Saisissez à nouveau pour confirmer", .de: "Zur Bestätigung erneut eingeben", .ptBR: "Digite novamente para confirmar", .it: "Inserisci di nuovo per confermare", .th: "ป้อนอีกครั้งเพื่อยืนยัน", .id: "Masukkan lagi untuk konfirmasi", .vi: "Nhập lại để xác nhận"]) }
    static var passcodeMismatch: String { t(ja: "一致しません。最初からやり直してください", en: "Doesn't match. Please start over.", [.zhHans: "不一致，请重新开始。", .zhHant: "不一致，請重新開始。", .ko: "일치하지 않습니다. 처음부터 다시 해주세요.", .es: "No coincide. Empieza de nuevo.", .fr: "Ne correspond pas. Veuillez recommencer.", .de: "Stimmt nicht überein. Bitte von vorn beginnen.", .ptBR: "Não corresponde. Comece novamente.", .it: "Non corrisponde. Ricomincia da capo.", .th: "ไม่ตรงกัน กรุณาเริ่มใหม่", .id: "Tidak cocok. Silakan ulangi.", .vi: "Không khớp. Vui lòng thử lại."]) }
    static var editPost: String { t(ja: "投稿を編集", en: "Edit Whisper", [.zhHans: "编辑轻语", .zhHant: "編輯輕語", .ko: "속삭임 편집", .es: "Editar susurro", .fr: "Modifier le murmure", .de: "Flüstern bearbeiten", .ptBR: "Editar sussurro", .it: "Modifica sussurro", .th: "แก้ไขข้อความ", .id: "Edit bisikan", .vi: "Chỉnh sửa lời thì thầm"]) }

    // ── 統計 ──
    static var postTimeDistribution: String { t(ja: "つぶやいた時間の分布", en: "Whisper Time Distribution", [.zhHans: "轻语时间分布", .zhHant: "輕語時間分佈", .ko: "속삭임 시간 분포", .es: "Distribución de susurros", .fr: "Répartition des murmures", .de: "Flüster-Zeitverteilung", .ptBR: "Distribuição de sussurros", .it: "Distribuzione dei sussurri", .th: "การกระจายเวลากระซิบ", .id: "Distribusi waktu bisikan", .vi: "Phân bố thời gian thì thầm"]) }
    static var postDays: String { t(ja: "つぶやいた日数", en: "Days Whispered", [.zhHans: "轻语天数", .zhHant: "輕語天數", .ko: "속삭인 일수", .es: "Días susurrados", .fr: "Jours murmurés", .de: "Tage geflüstert", .ptBR: "Dias sussurrados", .it: "Giorni sussurrati", .th: "จำนวนวันที่กระซิบ", .id: "Hari berbisik", .vi: "Số ngày thì thầm"]) }

    // ── ウィンドウタイトル ──
    static var memoryTitle: String { t(ja: "記憶 / Memory", en: "Memory", [.zhHans: "记忆", .zhHant: "記憶", .ko: "기억", .es: "Memoria", .fr: "Memoire", .de: "Erinnerungen", .ptBR: "Memoria", .it: "Memoria", .th: "ความทรงจำ", .id: "Memori", .vi: "Ky uc"]) }
    static var designTitle: String { t(ja: "デザイン / Design", en: "Design", [.zhHans: "设计", .zhHant: "設計", .ko: "디자인", .es: "Diseño", .fr: "Design", .de: "Design", .ptBR: "Design", .it: "Design", .th: "ดีไซน์", .id: "Desain", .vi: "Thiết kế"]) }
    static var postWindowTitle: String { t(ja: "つぶやき/Whisper", en: "Whisper", [.zhHans: "轻语", .zhHant: "輕語", .ko: "속삭임", .es: "Susurro", .fr: "Murmure", .de: "Flüstern", .ptBR: "Sussurro", .it: "Sussurro", .th: "เสียงกระซิบ", .id: "Bisikan", .vi: "Lời thì thầm"]) }

    // ── 自分の投稿ラベル ──
    static var myPost: String { t(ja: "自分の投稿", en: "Your whisper", [.zhHans: "你的轻语", .zhHant: "你的輕語", .ko: "내 속삭임", .es: "Tu susurro", .fr: "Ton murmure", .de: "Dein Fluestern", .ptBR: "Seu sussurro", .it: "Il tuo sussurro", .th: "เสียงกระซิบของคุณ", .id: "Bisikanmu", .vi: "Loi thi tham cua ban"]) }

    // ── 空状態 ──
    static var noPosts: String { t(ja: "まだつぶやきがありません", en: "No whispers yet", [.zhHans: "还没有轻语", .zhHant: "還沒有輕語", .ko: "아직 속삭임이 없습니다", .es: "Aun no hay susurros", .fr: "Aucun murmure pour le moment", .de: "Noch keine Fluester", .ptBR: "Ainda nao ha sussurros", .it: "Nessun sussurro per ora", .th: "ยังไม่มีข้อความกระซิบ", .id: "Belum ada bisikan", .vi: "Chua co loi thi tham nao"]) }
    static var noPostsSubtitle: String { t(ja: "最初のつぶやきを投稿してみましょう", en: "Try sharing your first whisper", [.zhHans: "试着发出第一条轻语吧", .zhHant: "試著發出第一則輕語吧", .ko: "첫 속삭임을 남겨 보세요", .es: "Prueba a compartir tu primer susurro", .fr: "Essayez de partager votre premier murmure", .de: "Teile dein erstes Fluestern", .ptBR: "Experimente compartilhar seu primeiro sussurro", .it: "Prova a condividere il tuo primo sussurro", .th: "ลองส่งข้อความกระซิบแรกของคุณ", .id: "Coba bagikan bisikan pertamamu", .vi: "Hay thu dang loi thi tham dau tien cua ban"]) }
    static var previousPost: String { t(ja: "前回の投稿：", en: "Previous whisper:", [.zhHans: "上一次的轻语：", .zhHant: "上一次的輕語：", .ko: "이전 속삭임:", .es: "Susurro anterior:", .fr: "Murmure precedent :", .de: "Vorheriges Fluestern:", .ptBR: "Sussurro anterior:", .it: "Sussurro precedente:", .th: "ข้อความก่อนหน้า:", .id: "Bisikan sebelumnya:", .vi: "Loi thi tham truoc:"]) }

    // ── アクセシビリティ ──
    static var accessClose: String { close }
    static var accessBubble: String { t(ja: "つぶやきバブル", en: "Whisper bubble", [.zhHans: "轻语泡泡", .zhHant: "輕語泡泡", .ko: "속삭임 버블", .es: "Burbuja de susurro", .fr: "Bulle de murmure", .de: "Flüsterblase", .ptBR: "Bolha de sussurro", .it: "Bolla del sussurro", .th: "บับเบิลกระซิบ", .id: "Gelembung bisikan", .vi: "Bong bóng thì thầm"]) }
    static var accessSwitchMessage: String { t(ja: "タップしてメッセージを切替", en: "Tap to switch the message", [.zhHans: "点击切换消息", .zhHant: "點擊切換訊息", .ko: "탭하여 메시지 전환", .es: "Toca para cambiar el mensaje", .fr: "Appuyez pour changer le message", .de: "Tippen, um die Nachricht zu wechseln", .ptBR: "Toque para trocar a mensagem", .it: "Tocca per cambiare il messaggio", .th: "แตะเพื่อสลับข้อความ", .id: "Ketuk untuk ganti pesan", .vi: "Nhấn để chuyển tin nhắn"]) }
    static var accessReadContent: String { t(ja: "タップして内容を読む", en: "Tap to read the content", [.zhHans: "点击阅读内容", .zhHant: "點擊閱讀內容", .ko: "탭하여 내용 읽기", .es: "Toca para leer el contenido", .fr: "Appuyez pour lire le contenu", .de: "Tippen, um den Inhalt zu lesen", .ptBR: "Toque para ler o conteúdo", .it: "Tocca per leggere il contenuto", .th: "แตะเพื่ออ่านเนื้อหา", .id: "Ketuk untuk baca isi", .vi: "Nhấn để đọc nội dung"]) }

    // ── Chrome ラベル ──
    static var chromePost: String { t(ja: "つぶやく", en: "Whisper", [.zhHans: "轻语", .zhHant: "輕語", .ko: "속삭임", .es: "Susurro", .fr: "Murmure", .de: "Flüstern", .ptBR: "Sussurro", .it: "Sussurro", .th: "กระซิบ", .id: "Bisikan", .vi: "Thì thầm"]) }
    static var chromeDiary: String { t(ja: "記憶", en: "Memory", [.zhHans: "记忆", .zhHant: "記憶", .ko: "기억", .es: "Memoria", .fr: "Mémoire", .de: "Erinnerungen", .ptBR: "Memória", .it: "Memoria", .th: "ความทรงจำ", .id: "Memori", .vi: "Ký ức"]) }
    static var chromeDesign: String { t(ja: "デザイン", en: "Design", [.zhHans: "设计", .zhHant: "設計", .ko: "디자인", .es: "Diseño", .fr: "Design", .de: "Design", .ptBR: "Design", .it: "Design", .th: "ดีไซน์", .id: "Desain", .vi: "Thiết kế"]) }
    static var chromeSettings: String { t(ja: "設定", en: "Settings", [.zhHans: "设置", .zhHant: "設定", .ko: "설정", .es: "Ajustes", .fr: "Réglages", .de: "Einstellungen", .ptBR: "Configurações", .it: "Impostazioni", .th: "ตั้งค่า", .id: "Pengaturan", .vi: "Cài đặt"]) }

    // ── カスタマイズメニュー ──
    static var bubbleShape: String { t(ja: "バブルの形", en: "Bubble Shape", [.zhHans: "气泡形状", .zhHant: "泡泡形狀", .ko: "버블 모양", .es: "Forma de la burbuja", .fr: "Forme de la bulle", .de: "Blasenform", .ptBR: "Forma da bolha", .it: "Forma della bolla", .th: "รูปทรงบับเบิล", .id: "Bentuk gelembung", .vi: "Hinh dang bong bong"]) }
    static var themeColor: String { t(ja: "テーマカラー", en: "Theme Color", [.zhHans: "主题颜色", .zhHant: "主題顏色", .ko: "테마 색상", .es: "Color del tema", .fr: "Couleur du theme", .de: "Themenfarbe", .ptBR: "Cor do tema", .it: "Colore del tema", .th: "สีธีม", .id: "Warna tema", .vi: "Mau chu de"]) }
    static var bubbleColor: String { t(ja: "バブルの色", en: "Bubble Color", [.zhHans: "气泡颜色", .zhHant: "泡泡顏色", .ko: "버블 색상", .es: "Color de la burbuja", .fr: "Couleur de la bulle", .de: "Blasenfarbe", .ptBR: "Cor da bolha", .it: "Colore della bolla", .th: "สีบับเบิล", .id: "Warna gelembung", .vi: "Mau bong bong"]) }
    static var backgroundDesign: String { t(ja: "背景デザイン", en: "Background Design", [.zhHans: "背景设计", .zhHant: "背景設計", .ko: "배경 디자인", .es: "Diseno de fondo", .fr: "Design de fond", .de: "Hintergrunddesign", .ptBR: "Design de fundo", .it: "Design dello sfondo", .th: "ดีไซน์พื้นหลัง", .id: "Desain latar", .vi: "Thiet ke nen"]) }

    // ── 背景プレビュー ──
    static var previewNote: String { t(ja: "プレビュー（現実時間に合わせて背景が変化します）", en: "Preview (background changes with time of day)", [.zhHans: "预览（背景会随现实时间变化）", .zhHant: "預覽（背景會隨現實時間變化）", .ko: "미리보기(현실 시간에 따라 배경이 바뀝니다)", .es: "Vista previa (el fondo cambia según la hora del día)", .fr: "Aperçu (le fond change selon l'heure de la journée)", .de: "Vorschau (der Hintergrund ändert sich je nach Tageszeit)", .ptBR: "Prévia (o fundo muda conforme a hora do dia)", .it: "Anteprima (lo sfondo cambia in base all'ora del giorno)", .th: "ตัวอย่าง (พื้นหลังจะเปลี่ยนตามเวลาจริงของวัน)", .id: "Pratinjau (latar berubah sesuai waktu hari)", .vi: "Xem trước (nền thay đổi theo thời gian trong ngày)"]) }
    static var phaseMorning: String { t(ja: "朝", en: "Morning", [.zhHans: "早晨", .zhHant: "早晨", .ko: "아침", .es: "Mañana", .fr: "Matin", .de: "Morgen", .ptBR: "Manhã", .it: "Mattina", .th: "เช้า", .id: "Pagi", .vi: "Buổi sáng"]) }
    static var phaseDay: String { t(ja: "昼", en: "Day", [.zhHans: "白天", .zhHant: "白天", .ko: "낮", .es: "Día", .fr: "Jour", .de: "Tag", .ptBR: "Dia", .it: "Giorno", .th: "กลางวัน", .id: "Siang", .vi: "Ban ngày"]) }
    static var phaseEvening: String { t(ja: "夕", en: "Evening", [.zhHans: "傍晚", .zhHant: "傍晚", .ko: "저녁", .es: "Tarde", .fr: "Soir", .de: "Abend", .ptBR: "Entardecer", .it: "Sera", .th: "เย็น", .id: "Sore", .vi: "Buổi chiều tối"]) }
    static var phaseNight: String { t(ja: "夜", en: "Night", [.zhHans: "夜晚", .zhHant: "夜晚", .ko: "밤", .es: "Noche", .fr: "Nuit", .de: "Nacht", .ptBR: "Noite", .it: "Notte", .th: "กลางคืน", .id: "Malam", .vi: "Ban đêm"]) }
    static var binMorning: String { t(ja: "朝(5-10)", en: "Morning (5-10)", [.zhHans: "早晨（5-10）", .zhHant: "早晨（5-10）", .ko: "아침(5-10)", .es: "Mañana (5-10)", .fr: "Matin (5-10)", .de: "Morgen (5-10)", .ptBR: "Manhã (5-10)", .it: "Mattina (5-10)", .th: "เช้า (5-10)", .id: "Pagi (5-10)", .vi: "Sáng (5-10)"]) }
    static var binDay: String { t(ja: "昼(10-16)", en: "Day (10-16)", [.zhHans: "白天（10-16）", .zhHant: "白天（10-16）", .ko: "낮(10-16)", .es: "Día (10-16)", .fr: "Jour (10-16)", .de: "Tag (10-16)", .ptBR: "Dia (10-16)", .it: "Giorno (10-16)", .th: "กลางวัน (10-16)", .id: "Siang (10-16)", .vi: "Ban ngày (10-16)"]) }
    static var binEvening: String { t(ja: "夕(16-19)", en: "Evening (16-19)", [.zhHans: "傍晚（16-19）", .zhHant: "傍晚（16-19）", .ko: "저녁(16-19)", .es: "Tarde (16-19)", .fr: "Soir (16-19)", .de: "Abend (16-19)", .ptBR: "Entardecer (16-19)", .it: "Sera (16-19)", .th: "เย็น (16-19)", .id: "Sore (16-19)", .vi: "Chiều tối (16-19)"]) }
    static var binNight: String { t(ja: "夜(19-5)", en: "Night (19-5)", [.zhHans: "夜晚（19-5）", .zhHant: "夜晚（19-5）", .ko: "밤(19-5)", .es: "Noche (19-5)", .fr: "Nuit (19-5)", .de: "Nacht (19-5)", .ptBR: "Noite (19-5)", .it: "Notte (19-5)", .th: "กลางคืน (19-5)", .id: "Malam (19-5)", .vi: "Ban đêm (19-5)"]) }

    // ── MessageSpeed labels ──
    static var speedSlow: String { t(ja: "遅い", en: "Slow", [.zhHans: "慢", .zhHant: "慢", .ko: "느림", .es: "Lento", .fr: "Lent", .de: "Langsam", .ptBR: "Lento", .it: "Lento", .th: "ช้า", .id: "Lambat", .vi: "Chậm"]) }
    static var speedNormal: String { t(ja: "普通", en: "Normal", [.zhHans: "普通", .zhHant: "普通", .ko: "보통", .es: "Normal", .fr: "Normal", .de: "Normal", .ptBR: "Normal", .it: "Normale", .th: "ปกติ", .id: "Normal", .vi: "Bình thường"]) }
    static var speedFast: String { t(ja: "速い", en: "Fast", [.zhHans: "快", .zhHant: "快", .ko: "빠름", .es: "Rápido", .fr: "Rapide", .de: "Schnell", .ptBR: "Rápido", .it: "Veloce", .th: "เร็ว", .id: "Cepat", .vi: "Nhanh"]) }
    static var speedInstant: String { t(ja: "即時", en: "Instant", [.zhHans: "即时", .zhHant: "即時", .ko: "즉시", .es: "Instantáneo", .fr: "Instantané", .de: "Sofort", .ptBR: "Instantâneo", .it: "Istantaneo", .th: "ทันที", .id: "Instan", .vi: "Tức thì"]) }

    // ── MessageTone labels ──
    static var toneLow: String { t(ja: "低", en: "Low", [.zhHans: "低", .zhHant: "低", .ko: "낮음", .es: "Bajo", .fr: "Bas", .de: "Niedrig", .ptBR: "Baixo", .it: "Basso", .th: "ต่ำ", .id: "Rendah", .vi: "Thấp"]) }
    static var toneHigh: String { t(ja: "高", en: "High", [.zhHans: "高", .zhHant: "高", .ko: "높음", .es: "Alto", .fr: "Élevé", .de: "Hoch", .ptBR: "Alto", .it: "Alto", .th: "สูง", .id: "Tinggi", .vi: "Cao"]) }

    // ── 時間帯フレーズ ──
    static var phrasesByPhase: [String: [String]] {
        [
            "morning": [
                t(ja: "朝の光がやさしく\n届きますように", en: "May the morning\nlight be kind", [.zhHans: "愿清晨的光\n温柔落下", .zhHant: "願清晨的光\n溫柔落下", .ko: "아침의 빛이\n다정하길", .es: "Que la luz de la manana\nsea amable", .fr: "Que la lumiere du matin\nsoit douce", .de: "Moege das Morgenlicht\nsanft sein", .ptBR: "Que a luz da manha\nseja gentil", .it: "Che la luce del mattino\nsia gentile", .th: "ขอให้แสงยามเช้า\nอ่อนโยนกับคุณ", .id: "Semoga cahaya pagi\nterasa lembut", .vi: "Mong anh sang buoi sang\nthat diu dang"]),
                t(ja: "やわらかな始まりに\nなりますように", en: "A soft beginning\nfor your heart", [.zhHans: "愿今天有个\n温柔开场", .zhHant: "願今天有個\n溫柔開場", .ko: "부드러운 시작이\n되길 바라요", .es: "Un comienzo suave\npara tu corazon", .fr: "Un debut tout en douceur\npour ton coeur", .de: "Ein sanfter Beginn\nfuer dein Herz", .ptBR: "Um comeco suave\npara o seu coracao", .it: "Un inizio lieve\nper il tuo cuore", .th: "ขอให้เป็นการเริ่มต้น\nที่อ่อนโยน", .id: "Semoga awal hari ini\nterasa lembut", .vi: "Mong khoi dau hom nay\nthat nhe nhang"]),
                t(ja: "心がすっと\n整いますように", en: "May this hour feel\nclear and calm", [.zhHans: "愿这一刻\n清澈安稳", .zhHant: "願這一刻\n清澈安穩", .ko: "이 시간이\n맑고 고요하길", .es: "Que esta hora se sienta\nclara y serena", .fr: "Que cette heure soit\nclaire et paisible", .de: "Moege sich diese Stunde\nklar und ruhig anfuehlen", .ptBR: "Que esta hora pareca\nclara e calma", .it: "Che quest'ora sia\nchiara e calma", .th: "ขอให้ชั่วโมงนี้\nชัดเจนและสงบ", .id: "Semoga saat ini\nterasa jernih dan tenang", .vi: "Mong khoanh khac nay\nthat trong va yen"]),
                t(ja: "静かな希望がそばに\nありますように", en: "May small hope\nfind you", [.zhHans: "愿微小的希望\n悄悄来到你身边", .zhHant: "願微小的希望\n悄悄來到你身邊", .ko: "작은 희망이\n곁에 머물길", .es: "Que una pequena esperanza\nte encuentre", .fr: "Qu'un petit espoir\nte trouve", .de: "Moege eine kleine Hoffnung\ndich finden", .ptBR: "Que uma pequena esperanca\nencontre voce", .it: "Che una piccola speranza\nti raggiunga", .th: "ขอให้ความหวังเล็ก ๆ\nมาหาคุณ", .id: "Semoga harapan kecil\nmenemukanmu", .vi: "Mong mot chut hy vong\nse tim den ban"])
            ],
            "daytime": [
                t(ja: "この時間がやさしく\n流れますように", en: "May this time\nflow gently", [.zhHans: "愿这段时间\n温柔流动", .zhHant: "願這段時間\n溫柔流動", .ko: "이 시간이\n부드럽게 흐르길", .es: "Que este momento\nfluya con suavidad", .fr: "Que ce moment\ns'ecoule doucement", .de: "Moege diese Zeit\nsanft fliessen", .ptBR: "Que este tempo\nflua suavemente", .it: "Che questo tempo\nscorra dolcemente", .th: "ขอให้ช่วงเวลานี้\nไหลไปอย่างอ่อนโยน", .id: "Semoga waktu ini\nmengalir lembut", .vi: "Mong khoang thoi gian nay\ntrôi that nhe"]),
                t(ja: "ひとつずつ、穏やかに\n進めますように", en: "One quiet step\nat a time", [.zhHans: "愿你能一步一步\n平静前行", .zhHant: "願你能一步一步\n平靜前行", .ko: "하나씩 차분하게\n나아가길", .es: "Un paso sereno\na la vez", .fr: "Un pas paisible\na la fois", .de: "Ein ruhiger Schritt\nnach dem anderen", .ptBR: "Um passo tranquilo\npor vez", .it: "Un passo tranquillo\nalla volta", .th: "ค่อย ๆ ก้าวไป\nอย่างสงบ", .id: "Satu langkah tenang\nsetiap saat", .vi: "Tung buoc nho\nthat binh yen"]),
                t(ja: "心に静かな余白が\nありますように", en: "A little calm in the\nmiddle of today", [.zhHans: "愿今天中途也有\n一点安静留白", .zhHant: "願今天途中也有\n一點安靜留白", .ko: "오늘 한가운데에도\n작은 고요가 있길", .es: "Un poco de calma\nen medio del dia", .fr: "Un peu de calme\nau milieu du jour", .de: "Ein wenig Ruhe\nmitten im Tag", .ptBR: "Um pouco de calma\nno meio do dia", .it: "Un po' di calma\nnel mezzo della giornata", .th: "ขอให้กลางวันวันนี้\nมีความสงบสักนิด", .id: "Sedikit tenang\ndi tengah hari ini", .vi: "Mong giua ngay nay\nvan co chut yen"]),
                t(ja: "小さな安らぎが\n見つかりますように", en: "A peaceful rhythm\nfor now", [.zhHans: "愿此刻有一种\n平和节奏", .zhHant: "願此刻有一種\n平和節奏", .ko: "지금 이 순간\n평온한 리듬이 있길", .es: "Un ritmo sereno\npor ahora", .fr: "Un rythme paisible\npour maintenant", .de: "Ein friedlicher Rhythmus\nfuer jetzt", .ptBR: "Um ritmo tranquilo\npor agora", .it: "Un ritmo sereno\nper adesso", .th: "ขอให้ตอนนี้มี\nจังหวะที่สงบ", .id: "Irama damai\nuntuk saat ini", .vi: "Mot nhip dieu yen binh\nluc nay"])
            ],
            "evening": [
                t(ja: "このひとときが温かく\nありますように", en: "May this light turn\nwarm and soft", [.zhHans: "愿这道光\n温暖又柔和", .zhHant: "願這道光\n溫暖又柔和", .ko: "이 빛이\n따뜻하고 부드럽길", .es: "Que esta luz se vuelva\ncalida y suave", .fr: "Que cette lumiere devienne\nchaude et douce", .de: "Moege dieses Licht\nwarm und sanft werden", .ptBR: "Que esta luz fique\nquente e suave", .it: "Che questa luce diventi\ncalda e morbida", .th: "ขอให้แสงยามนี้\nอบอุ่นและอ่อนโยน", .id: "Semoga cahaya ini\nhangat dan lembut", .vi: "Mong anh sang nay\nam ap va diu"]),
                t(ja: "やわらかな余韻に\n包まれますように", en: "A gentle color\nfor this hour", [.zhHans: "愿这一小时\n染上温柔颜色", .zhHant: "願這一小時\n染上溫柔顏色", .ko: "이 시간에\n부드러운 색이 머물길", .es: "Un color suave\npara esta hora", .fr: "Une couleur douce\npour cette heure", .de: "Eine sanfte Farbe\nfuer diese Stunde", .ptBR: "Uma cor suave\npara esta hora", .it: "Un colore delicato\nper quest'ora", .th: "ขอให้ชั่วโมงนี้มี\nสีสันที่นุ่มนวล", .id: "Warna lembut\nuntuk waktu ini", .vi: "Mot sac mau diu\ncho khoanh khac nay"]),
                t(ja: "気持ちが少し軽く\nなりますように", en: "May your mind\nsettle lightly", [.zhHans: "愿心绪\n慢慢安定下来", .zhHant: "願心緒\n慢慢安定下來", .ko: "마음이\n가볍게 가라앉길", .es: "Que tu mente\nse aquiete suavemente", .fr: "Que ton esprit\nse pose legerement", .de: "Moege dein Geist\nsanft zur Ruhe kommen", .ptBR: "Que sua mente\nse acalme de leve", .it: "Che la tua mente\nsi plachi con dolcezza", .th: "ขอให้ใจของคุณ\nค่อย ๆ สงบลง", .id: "Semoga pikiranmu\nperlahan tenang", .vi: "Mong tam tri ban\nlang xuong nhe nhang"]),
                t(ja: "そっと安らぐ時間に\nなりますように", en: "Quiet comfort\nfor now", [.zhHans: "愿此刻有一份\n安静安慰", .zhHant: "願此刻有一份\n安靜安慰", .ko: "지금 이 순간\n조용한 위로가 있길", .es: "Un consuelo sereno\npor ahora", .fr: "Un reconfort paisible\npour maintenant", .de: "Stiller Trost\nfuer jetzt", .ptBR: "Um conforto calmo\npor agora", .it: "Un conforto quieto\nper adesso", .th: "ขอให้ตอนนี้มี\nความสบายใจเงียบ ๆ", .id: "Ketenangan yang menenangkan\nuntuk saat ini", .vi: "Mot su an ui nho\nluc nay"])
            ],
            "night": [
                t(ja: "夜の静けさがやさしく\n寄り添いますように", en: "May the night\nhold you gently", [.zhHans: "愿夜色\n温柔陪伴你", .zhHant: "願夜色\n溫柔陪伴你", .ko: "밤이\n다정하게 감싸주길", .es: "Que la noche\nte abrace con suavidad", .fr: "Que la nuit\nte tienne doucement", .de: "Moege die Nacht\ndich sanft umhuellen", .ptBR: "Que a noite\nte abrace com suavidade", .it: "Che la notte\nti accolga con dolcezza", .th: "ขอให้ค่ำคืนนี้\nโอบกอดคุณอย่างอ่อนโยน", .id: "Semoga malam\nmemelukmu lembut", .vi: "Mong dem nay\nom lay ban that em"]),
                t(ja: "穏やかな空気に\n包まれますように", en: "A quiet sky for\nquiet thoughts", [.zhHans: "愿安静的天空\n承载安静的思绪", .zhHant: "願安靜的天空\n承載安靜的思緒", .ko: "고요한 생각 위에\n고요한 하늘이 있길", .es: "Un cielo sereno\npara pensamientos serenos", .fr: "Un ciel paisible\npour des pensees paisibles", .de: "Ein stiller Himmel\nfuer stille Gedanken", .ptBR: "Um ceu quieto\npara pensamentos quietos", .it: "Un cielo quieto\nper pensieri quieti", .th: "ท้องฟ้าเงียบสงบ\nสำหรับความคิดที่สงบ", .id: "Langit tenang\nuntuk pikiran tenang", .vi: "Bau troi yen tinh\ncho nhung suy nghi yen"]),
                t(ja: "この時間に安らぎが\nありますように", en: "May this hour\nfeel peaceful", [.zhHans: "愿这一小时\n宁静安稳", .zhHant: "願這一小時\n寧靜安穩", .ko: "이 시간이\n평화롭길", .es: "Que esta hora\nse sienta en paz", .fr: "Que cette heure\nsoit paisible", .de: "Moege sich diese Stunde\nfriedlich anfuehlen", .ptBR: "Que esta hora\npareca tranquila", .it: "Che quest'ora\nsia serena", .th: "ขอให้ชั่วโมงนี้\nเต็มไปด้วยความสงบ", .id: "Semoga saat ini\nterasa damai", .vi: "Mong khoanh khac nay\nthat binh yen"]),
                t(ja: "静かな安心が\n続きますように", en: "Quiet and gentle,\njust for now", [.zhHans: "只愿此刻\n安静而温柔", .zhHant: "只願此刻\n安靜而溫柔", .ko: "지금 이 순간만은\n조용하고 다정하길", .es: "En silencio y con suavidad,\nsolo por ahora", .fr: "Paisible et doux,\npour l'instant", .de: "Still und sanft,\nnur fuer jetzt", .ptBR: "Quieto e gentil,\nso por agora", .it: "Quieto e gentile,\nsolo per ora", .th: "ขอให้ตอนนี้\nเงียบและอ่อนโยน", .id: "Tenang dan lembut,\nuntuk saat ini", .vi: "That yen va diu dang,\nchi trong luc nay"])
            ]
        ]
    }

    static var reminderTitle: String { t(ja: "つぶやきバブル", en: "Whisper Bubble", [.zhHans: "轻语泡泡", .zhHant: "輕語泡泡", .ko: "속삭임 버블", .es: "Burbuja de susurro", .fr: "Bulle de murmure", .de: "Flüsterblase", .ptBR: "Bolha de sussurro", .it: "Bolla del sussurro", .th: "บับเบิลกระซิบ", .id: "Gelembung bisikan", .vi: "Bong bóng thì thầm"]) }
    static var reminderBody: String { t(ja: "今日の気持ちを、そっと流してみませんか。", en: "Would you like to let today's feelings drift softly?", [.zhHans: "要不要把今天的心情，轻轻放出去呢？", .zhHant: "要不要把今天的心情，輕輕放出去呢？", .ko: "오늘의 마음을 조용히 흘려보내 볼까요?", .es: "Te gustaria dejar flotar suavemente tus sentimientos de hoy?", .fr: "Envie de laisser doucement flotter les emotions d'aujourd'hui ?", .de: "Moechtest du die Gefuehle von heute sanft treiben lassen?", .ptBR: "Que tal deixar os sentimentos de hoje flutuarem suavemente?", .it: "Vuoi lasciare andare dolcemente i sentimenti di oggi?", .th: "อยากปล่อยความรู้สึกของวันนี้ให้ลอยไปเบา ๆ ไหม", .id: "Mau membiarkan perasaan hari ini mengalir pelan?", .vi: "Ban co muon de cam xuc hom nay khe troi di khong?"]) }
    static var paywallFeatureAdFreeTitle: String { t(ja: "広告フリー", en: "Ad-free", [.zhHans: "无广告", .zhHant: "無廣告", .ko: "광고 없음", .es: "Sin anuncios", .fr: "Sans pub", .de: "Werbefrei", .ptBR: "Sem anuncios", .it: "Senza pubblicita", .th: "ไม่มีโฆษณา", .id: "Tanpa iklan", .vi: "Khong quang cao"]) }
    static var paywallFeatureAdFreeSubtitle: String { t(ja: "シームレスな体験を", en: "Seamless experience", [.zhHans: "更顺畅的体验", .zhHant: "更順暢的體驗", .ko: "끊김 없는 경험", .es: "Experiencia fluida", .fr: "Experience fluide", .de: "Nahtloses Erlebnis", .ptBR: "Experiencia fluida", .it: "Esperienza fluida", .th: "ประสบการณ์ที่ลื่นไหล", .id: "Pengalaman tanpa jeda", .vi: "Trai nghiem lien mach"]) }
    static var paywallFeatureBubbleCountTitle: String { t(ja: "バブルの数変更（0個〜10個）", en: "Bubble count (0-10)", [.zhHans: "气泡数量调整（0到10）", .zhHant: "泡泡數量調整（0到10）", .ko: "버블 수 변경(0~10개)", .es: "Cantidad de burbujas (0-10)", .fr: "Nombre de bulles (0 a 10)", .de: "Anzahl der Blasen (0-10)", .ptBR: "Quantidade de bolhas (0-10)", .it: "Numero di bolle (0-10)", .th: "จำนวนบับเบิล (0-10)", .id: "Jumlah gelembung (0-10)", .vi: "So bong bong (0-10)"]) }
    static var paywallFeatureBubbleCountSubtitle: String { t(ja: "多くても、少なくても", en: "More or less, as you like", [.zhHans: "多一点少一点都可以", .zhHant: "多一點少一點都可以", .ko: "많아도 적어도 마음대로", .es: "Mas o menos, como quieras", .fr: "Plus ou moins, comme tu veux", .de: "Mehr oder weniger, wie du magst", .ptBR: "Mais ou menos, como quiser", .it: "Di piu o di meno, come preferisci", .th: "มากหรือน้อยตามใจคุณ", .id: "Lebih banyak atau sedikit sesukamu", .vi: "Nhieu hay it tuy ban"]) }
    static var paywallFeatureBackgroundTitle: String { t(ja: "プレミアム背景解放", en: "Premium backgrounds", [.zhHans: "解锁高级背景", .zhHant: "解鎖高級背景", .ko: "프리미엄 배경 해금", .es: "Fondos premium", .fr: "Fonds premium", .de: "Premium-Hintergruende", .ptBR: "Fundos premium", .it: "Sfondi premium", .th: "ปลดล็อกฉากหลังพรีเมียม", .id: "Latar premium", .vi: "Nen premium"]) }
    static var paywallFeatureBackgroundSubtitle: String { t(ja: "泡の向こうに、もうひとつの景色", en: "Another scene beyond the bubbles", [.zhHans: "泡泡之外，还有另一片风景", .zhHant: "泡泡之外，還有另一片風景", .ko: "버블 너머의 또 다른 풍경", .es: "Otro paisaje mas alla de las burbujas", .fr: "Un autre decor au-dela des bulles", .de: "Eine weitere Szene jenseits der Blasen", .ptBR: "Outra paisagem alem das bolhas", .it: "Un altro scenario oltre le bolle", .th: "อีกฉากหนึ่งที่อยู่นอกเหนือจากบับเบิล", .id: "Pemandangan lain di balik gelembung", .vi: "Mot khung canh khac o phia sau nhung bong bong"]) }
    static var paywallFeatureFilterTitle: String { t(ja: "暴言・汚言フィルター", en: "Profanity filter", [.zhHans: "不当词过滤", .zhHant: "不當詞過濾", .ko: "비속어 필터", .es: "Filtro de lenguaje ofensivo", .fr: "Filtre anti-grossieretes", .de: "Schimpfwortfilter", .ptBR: "Filtro de palavroes", .it: "Filtro volgarita", .th: "ตัวกรองคำหยาบ", .id: "Filter kata kasar", .vi: "Bo loc tu tuc"]) }
    static var paywallFeatureFilterSubtitle: String { t(ja: "自分の見たい投稿だけに絞る", en: "Focus only on what you want to read", [.zhHans: "只看你想看的内容", .zhHant: "只看你想看的內容", .ko: "보고 싶은 글만 집중해서 보기", .es: "Enfocate solo en lo que quieres leer", .fr: "Concentre-toi seulement sur ce que tu veux lire", .de: "Konzentriere dich nur auf das, was du lesen moechtest", .ptBR: "Foque apenas no que voce quer ler", .it: "Concentrati solo su cio che vuoi leggere", .th: "โฟกัสเฉพาะโพสต์ที่คุณอยากอ่าน", .id: "Fokus hanya pada yang ingin kamu baca", .vi: "Chi doc nhung gi ban muon doc"]) }
    static var paywallFeatureEditTitle: String { t(ja: "バブルの内容編集", en: "Edit your bubble text", [.zhHans: "编辑气泡内容", .zhHant: "編輯泡泡內容", .ko: "버블 내용 수정", .es: "Editar tu texto", .fr: "Modifier ton texte", .de: "Blasentext bearbeiten", .ptBR: "Editar texto da bolha", .it: "Modifica il testo della bolla", .th: "แก้ไขข้อความในบับเบิล", .id: "Edit isi gelembung", .vi: "Chinh sua noi dung bong bong"]) }
    static var paywallFeatureEditSubtitle: String { t(ja: "気づいたとき、書きなおせばいい", en: "Refine your words anytime", [.zhHans: "想改的时候，随时重写就好", .zhHant: "想改的時候，隨時重寫就好", .ko: "생각났을 때 언제든 고치면 돼요", .es: "Pulir tus palabras cuando quieras", .fr: "Affinez vos mots a tout moment", .de: "Feile deine Worte jederzeit nach", .ptBR: "Ajuste suas palavras a qualquer momento", .it: "Ritocca le tue parole quando vuoi", .th: "ปรับแก้คำของคุณได้ทุกเมื่อ", .id: "Perbaiki kata-katamu kapan saja", .vi: "Chinh lai cau chu bat cu luc nao"]) }

    // ── 初期メッセージ ──
    static var initialMessages: [String] {
        lang == .ja ? [
            "朝からコーヒーで一息 ☕️",
            "散歩してたら風が気持ちよかった",
            "今日も一日がんばろう",
            "小さな幸せを見つけたいな",
            "お昼ごはん、何にしようかな 🍜",
            "ちょっと疲れた…でも大丈夫",
            "推しの新曲が最高すぎる 🎶",
            "誰かと話したい気分",
            "新しいことに挑戦してみたい",
            "あの景色が忘れられない",
            "なんとなく空を見上げてしまった 🌌",
            "今日はのんびり過ごすつもり",
            "頑張ってる人って本当にすごい",
            "夕焼けがきれいだった 🌇",
            "やりたいことが多すぎて迷う",
            "ちょっと落ち込んでるけど前を向きたい",
            "おやすみ前にひとこと…今日もありがとう"
        ] : [
            "Morning coffee break ☕️",
            "The breeze felt nice on my walk",
            "Let's do our best today",
            "I want to find small joys",
            "What should I have for lunch? 🍜",
            "A bit tired... but I'm OK",
            "That new song is amazing 🎶",
            "I feel like talking to someone",
            "I want to try something new",
            "I can't forget that view",
            "Just looked up at the sky 🌌",
            "Planning a chill day today",
            "People who work hard are truly amazing",
            "The sunset was beautiful 🌇",
            "Too many things I want to do",
            "Feeling a bit down, but moving forward",
            "Before bed... thanks for today"
        ]
    }

    // ── フィルター設定 ──
    static var filterSettingsTitle: String { t(ja: "フィルター設定", en: "Filter", [.zhHans: "过滤设置", .zhHant: "篩選設定", .ko: "필터 설정", .es: "Filtro", .fr: "Filtre", .de: "Filter", .ptBR: "Filtro", .it: "Filtro", .th: "ตัวกรอง", .id: "Filter", .vi: "Bộ lọc"]) }
    static var filterSettingsSubtitle: String { t(ja: "暴言・汚言の表示を制御", en: "Control display of offensive words", [.zhHans: "控制攻击性词语的显示", .zhHant: "控制冒犯字詞的顯示", .ko: "공격적인 표현 표시 제어", .es: "Controla la visualización de palabras ofensivas", .fr: "Contrôle l'affichage des mots offensants", .de: "Anzeige anstößiger Wörter steuern", .ptBR: "Controla a exibição de palavras ofensivas", .it: "Controlla la visualizzazione di parole offensive", .th: "ควบคุมการแสดงคำไม่เหมาะสม", .id: "Atur tampilan kata kasar", .vi: "Kiểm soát hiển thị từ ngữ xúc phạm"]) }
    static var refineWhisperHint: String { t(ja: "つぶやきの空気感を保ったまま、言葉を整えられます。", en: "Refine your whisper without losing its mood.", [.zhHans: "在保留轻语氛围的同时，帮你润饰文字。", .zhHant: "在保留輕語氛圍的同時，幫你潤飾文字。", .ko: "속삭임의 분위기를 유지한 채 문장을 다듬을 수 있어요.", .es: "Pulimos tu susurro sin perder su ambiente.", .fr: "Affinez votre murmure sans perdre son ambiance.", .de: "Verfeinere dein Flüstern, ohne seine Stimmung zu verlieren.", .ptBR: "Refine seu sussurro sem perder o clima dele.", .it: "Affina il tuo sussurro senza perderne l'atmosfera.", .th: "ปรับถ้อยคำของเสียงกระซิบโดยยังคงบรรยากาศเดิมไว้", .id: "Rapikan bisikanmu tanpa menghilangkan suasananya.", .vi: "Chỉnh lại lời thì thầm mà vẫn giữ nguyên bầu không khí của nó."]) }
    static var visibility: String { t(ja: "公開設定", en: "Visibility", [.zhHans: "可见性", .zhHant: "公開設定", .ko: "공개 설정", .es: "Visibilidad", .fr: "Visibilité", .de: "Sichtbarkeit", .ptBR: "Visibilidade", .it: "Visibilità", .th: "การมองเห็น", .id: "Visibilitas", .vi: "Quyền riêng tư"]) }
    static var `public`: String { t(ja: "公開", en: "Public", [.zhHans: "公开", .zhHant: "公開", .ko: "공개", .es: "Público", .fr: "Public", .de: "Öffentlich", .ptBR: "Público", .it: "Pubblico", .th: "สาธารณะ", .id: "Publik", .vi: "Công khai"]) }
    static var `private`: String { t(ja: "非公開", en: "Private", [.zhHans: "私密", .zhHant: "非公開", .ko: "비공개", .es: "Privado", .fr: "Privé", .de: "Privat", .ptBR: "Privado", .it: "Privato", .th: "ส่วนตัว", .id: "Privat", .vi: "Riêng tư"]) }
    static var tags: String { t(ja: "タグ", en: "Tags", [.zhHans: "标签", .zhHant: "標籤", .ko: "태그", .es: "Etiquetas", .fr: "Tags", .de: "Tags", .ptBR: "Tags", .it: "Tag", .th: "แท็ก", .id: "Tag", .vi: "Thẻ"]) }
    static var addQuietLabel: String { t(ja: "静かなラベルを追加", en: "Add a quiet label", [.zhHans: "添加安静标签", .zhHant: "新增安靜標籤", .ko: "조용한 라벨 추가", .es: "Añadir una etiqueta tranquila", .fr: "Ajouter une étiquette discrète", .de: "Ein stilles Label hinzufügen", .ptBR: "Adicionar um rótulo discreto", .it: "Aggiungi un'etichetta discreta", .th: "เพิ่มป้ายกำกับแบบเงียบ ๆ", .id: "Tambahkan label yang tenang", .vi: "Thêm nhãn nhẹ nhàng"]) }
    static var addTag: String { t(ja: "タグを追加", en: "Add tag", [.zhHans: "添加标签", .zhHant: "新增標籤", .ko: "태그 추가", .es: "Añadir etiqueta", .fr: "Ajouter un tag", .de: "Tag hinzufügen", .ptBR: "Adicionar tag", .it: "Aggiungi tag", .th: "เพิ่มแท็ก", .id: "Tambah tag", .vi: "Thêm thẻ"]) }
    static var loading: String { t(ja: "読み込み中...", en: "Loading...", [.zhHans: "加载中...", .zhHant: "載入中...", .ko: "불러오는 중...", .es: "Cargando...", .fr: "Chargement...", .de: "Wird geladen...", .ptBR: "Carregando...", .it: "Caricamento...", .th: "กำลังโหลด...", .id: "Memuat...", .vi: "Đang tải..."]) }
    static var loadMore: String { t(ja: "さらに表示", en: "Load more", [.zhHans: "加载更多", .zhHant: "載入更多", .ko: "더 보기", .es: "Cargar más", .fr: "Voir plus", .de: "Mehr laden", .ptBR: "Carregar mais", .it: "Carica altro", .th: "โหลดเพิ่ม", .id: "Muat lagi", .vi: "Tải thêm"]) }
    static var allTags: String { t(ja: "すべて", en: "All tags", [.zhHans: "全部标签", .zhHant: "所有標籤", .ko: "모든 태그", .es: "Todas", .fr: "Tous les tags", .de: "Alle Tags", .ptBR: "Todas as tags", .it: "Tutti i tag", .th: "แท็กทั้งหมด", .id: "Semua tag", .vi: "Tất cả thẻ"]) }
    static var tagsLabel: String { t(ja: "タグ：", en: "Tags:", [.zhHans: "标签：", .zhHant: "標籤：", .ko: "태그:", .es: "Etiquetas:", .fr: "Tags :", .de: "Tags:", .ptBR: "Tags:", .it: "Tag:", .th: "แท็ก:", .id: "Tag:", .vi: "Thẻ:"]) }
    static var deleteTag: String { t(ja: "タグを削除", en: "Delete tag", [.zhHans: "删除标签", .zhHant: "刪除標籤", .ko: "태그 삭제", .es: "Eliminar etiqueta", .fr: "Supprimer le tag", .de: "Tag löschen", .ptBR: "Excluir tag", .it: "Elimina tag", .th: "ลบแท็ก", .id: "Hapus tag", .vi: "Xóa thẻ"]) }
    static var makePublic: String { t(ja: "公開にする", en: "Make Public", [.zhHans: "设为公开", .zhHant: "設為公開", .ko: "공개로 설정", .es: "Hacer público", .fr: "Rendre public", .de: "Öffentlich machen", .ptBR: "Tornar público", .it: "Rendi pubblico", .th: "ตั้งเป็นสาธารณะ", .id: "Jadikan publik", .vi: "Đặt thành công khai"]) }
    static var makePrivate: String { t(ja: "非公開にする", en: "Make Private", [.zhHans: "设为私密", .zhHant: "設為非公開", .ko: "비공개로 설정", .es: "Hacer privado", .fr: "Rendre privé", .de: "Privat machen", .ptBR: "Tornar privado", .it: "Rendi privato", .th: "ตั้งเป็นส่วนตัว", .id: "Jadikan privat", .vi: "Đặt thành riêng tư"]) }
    static var random: String { t(ja: "ランダム", en: "Random", [.zhHans: "随机", .zhHant: "隨機", .ko: "랜덤", .es: "Aleatorio", .fr: "Aléatoire", .de: "Zufällig", .ptBR: "Aleatório", .it: "Casuale", .th: "สุ่ม", .id: "Acak", .vi: "Ngẫu nhiên"]) }
    static var randomMixHint: String { t(ja: "複数タップでランダムミックス！", en: "Tap multiple colors for random mix!", [.zhHans: "点选多种颜色即可随机混合！", .zhHant: "點選多種顏色即可隨機混合！", .ko: "여러 색을 탭하면 랜덤 믹스가 돼요!", .es: "Toca varios colores para mezclarlos al azar.", .fr: "Touchez plusieurs couleurs pour un mélange aléatoire.", .de: "Tippe mehrere Farben für einen Zufallsmix an.", .ptBR: "Toque em várias cores para criar uma mistura aleatória.", .it: "Tocca più colori per un mix casuale.", .th: "แตะหลายสีเพื่อสุ่มผสมสี", .id: "Ketuk beberapa warna untuk campuran acak.", .vi: "Chạm nhiều màu để trộn ngẫu nhiên."]) }
    static var randomDailyHint: String { t(ja: "ランダムを選ぶと、1日1回切り替わります。", en: "Random changes once per day.", [.zhHans: "选择随机后，会每天切换一次。", .zhHant: "選擇隨機後，會每天切換一次。", .ko: "랜덤을 고르면 하루에 한 번 바뀌어요.", .es: "Si eliges aleatorio, cambiará una vez al día.", .fr: "En mode aléatoire, cela change une fois par jour.", .de: "Bei Zufall wechselt es einmal pro Tag.", .ptBR: "No modo aleatório, muda uma vez por dia.", .it: "Con Casuale cambia una volta al giorno.", .th: "ถ้าเลือกสุ่ม ระบบจะเปลี่ยนวันละครั้ง", .id: "Jika memilih acak, akan berubah sekali per hari.", .vi: "Nếu chọn ngẫu nhiên, sẽ đổi một lần mỗi ngày."]) }
    static var add: String { t(ja: "追加", en: "Add", [.zhHans: "添加", .zhHant: "新增", .ko: "추가", .es: "Añadir", .fr: "Ajouter", .de: "Hinzufügen", .ptBR: "Adicionar", .it: "Aggiungi", .th: "เพิ่ม", .id: "Tambah", .vi: "Thêm"]) }
    static var yourTag: String { t(ja: "タグ名", en: "Your tag", [.zhHans: "标签名", .zhHant: "標籤名稱", .ko: "태그 이름", .es: "Tu etiqueta", .fr: "Votre tag", .de: "Dein Tag", .ptBR: "Sua tag", .it: "Il tuo tag", .th: "ชื่อแท็ก", .id: "Tag Anda", .vi: "Thẻ của bạn"]) }
    static var tagLimitReached: String { t(ja: "タグの上限に達しました", en: "Tag limit reached", [.zhHans: "已达到标签上限", .zhHant: "已達到標籤上限", .ko: "태그 한도에 도달했어요", .es: "Has alcanzado el límite de etiquetas", .fr: "Limite de tags atteinte", .de: "Tag-Limit erreicht", .ptBR: "Limite de tags atingido", .it: "Limite tag raggiunto", .th: "ถึงจำนวนแท็กสูงสุดแล้ว", .id: "Batas tag tercapai", .vi: "Đã đạt giới hạn thẻ"]) }
    static var watchAdToUnlock: String { t(ja: "広告を見て解放する", en: "Watch Ad to Unlock", [.zhHans: "观看广告后解锁", .zhHant: "觀看廣告後解鎖", .ko: "광고를 보고 해제", .es: "Ver anuncio para desbloquear", .fr: "Regarder une pub pour débloquer", .de: "Werbung ansehen zum Freischalten", .ptBR: "Ver anúncio para desbloquear", .it: "Guarda un annuncio per sbloccare", .th: "ดูโฆษณาเพื่อปลดล็อก", .id: "Tonton iklan untuk membuka", .vi: "Xem quảng cáo để mở khóa"]) }
    static var agreed: String { t(ja: "同意済み", en: "Agreed", [.zhHans: "已同意", .zhHant: "已同意", .ko: "동의함", .es: "Aceptado", .fr: "Accepte", .de: "Zugestimmt", .ptBR: "Concordado", .it: "Accettato", .th: "ยอมรับแล้ว", .id: "Setuju", .vi: "Đã đồng ý"]) }
    static var tapToAgree: String { t(ja: "タップして同意", en: "Tap to agree", [.zhHans: "点按表示同意", .zhHant: "點按表示同意", .ko: "탭해서 동의", .es: "Toca para aceptar", .fr: "Touchez pour accepter", .de: "Tippen zum Zustimmen", .ptBR: "Toque para concordar", .it: "Tocca per accettare", .th: "แตะเพื่อยอมรับ", .id: "Ketuk untuk setuju", .vi: "Chạm để đồng ý"]) }
    static var whisperLabel: String { t(ja: "つぶやき/Whisper", en: "Whisper", [.zhHans: "轻语", .zhHant: "輕語", .ko: "속삭임", .es: "Susurro", .fr: "Murmure", .de: "Fluestern", .ptBR: "Sussurro", .it: "Sussurro", .th: "เสียงกระซิบ", .id: "Bisikan", .vi: "Loi thi tham"]) }
    static var freeTagLimitMessage: String { t(ja: "無料ユーザーはタグを3個まで作成できます。広告を見ると追加できます。", en: "Free users can create up to 3 tags. Watch a short ad to add more.", [.zhHans: "免费用户最多可创建 3 个标签，观看短广告后可继续添加。", .zhHant: "免費使用者最多可建立 3 個標籤，觀看短廣告後可繼續新增。", .ko: "무료 사용자는 태그를 최대 3개까지 만들 수 있어요. 짧은 광고를 보면 더 추가할 수 있습니다.", .es: "Los usuarios gratuitos pueden crear hasta 3 etiquetas. Mira un anuncio corto para añadir más.", .fr: "Les utilisateurs gratuits peuvent creer jusqu'a 3 tags. Regardez une courte pub pour en ajouter davantage.", .de: "Kostenlose Nutzer koennen bis zu 3 Tags erstellen. Sieh dir eine kurze Werbung an, um mehr hinzuzufuegen.", .ptBR: "Usuários gratuitos podem criar até 3 tags. Assista a um anúncio curto para adicionar mais.", .it: "Gli utenti gratuiti possono creare fino a 3 tag. Guarda un breve annuncio per aggiungerne altri.", .th: "ผู้ใช้ฟรีสร้างแท็กได้สูงสุด 3 รายการ ดูโฆษณาสั้น ๆ เพื่อเพิ่มได้อีก", .id: "Pengguna gratis dapat membuat hingga 3 tag. Tonton iklan singkat untuk menambah lagi.", .vi: "Người dùng miễn phí có thể tạo tối đa 3 thẻ. Xem quảng cáo ngắn để thêm nữa."]) }
    static var unlockFullExperience: String { t(ja: "すべての機能を解放しよう", en: "Unlock the full experience", [.zhHans: "解锁完整体验", .zhHant: "解鎖完整體驗", .ko: "모든 기능을 해제하세요", .es: "Desbloquea toda la experiencia", .fr: "Debloquez l'experience complete", .de: "Schalte das volle Erlebnis frei", .ptBR: "Desbloqueie a experiencia completa", .it: "Sblocca l'esperienza completa", .th: "ปลดล็อกประสบการณ์ทั้งหมด", .id: "Buka pengalaman penuh", .vi: "Mo khoa toan bo trai nghiem"]) }
    static var best: String { t(ja: "おすすめ", en: "BEST", [.zhHans: "推荐", .zhHant: "推薦", .ko: "추천", .es: "MEJOR", .fr: "MEILLEUR", .de: "BEST", .ptBR: "MELHOR", .it: "TOP", .th: "แนะนำ", .id: "TERBAIK", .vi: "DE XUAT"]) }
    static var continueLabel: String { t(ja: "はじめる", en: "Continue", [.zhHans: "继续", .zhHant: "繼續", .ko: "계속", .es: "Continuar", .fr: "Continuer", .de: "Fortfahren", .ptBR: "Continuar", .it: "Continua", .th: "ดำเนินการต่อ", .id: "Lanjutkan", .vi: "Tiep tuc"]) }
    static var restorePurchases: String { t(ja: "購入を復元", en: "Restore Purchases", [.zhHans: "恢复购买", .zhHant: "恢復購買", .ko: "구매 복원", .es: "Restaurar compras", .fr: "Restaurer les achats", .de: "Kaeufe wiederherstellen", .ptBR: "Restaurar compras", .it: "Ripristina acquisti", .th: "กู้คืนการซื้อ", .id: "Pulihkan pembelian", .vi: "Khoi phuc giao dich"]) }
    static var loadingPlans: String { t(ja: "プランを読み込み中...", en: "Loading plans...", [.zhHans: "正在加载方案...", .zhHant: "正在載入方案...", .ko: "플랜을 불러오는 중...", .es: "Cargando planes...", .fr: "Chargement des offres...", .de: "Plaene werden geladen...", .ptBR: "Carregando planos...", .it: "Caricamento piani...", .th: "กำลังโหลดแพลน...", .id: "Memuat paket...", .vi: "Dang tai goi..."]) }
    static var noPlansAvailable: String { t(ja: "現在利用可能なプランがありません。", en: "No plans available right now.", [.zhHans: "目前没有可用方案。", .zhHant: "目前沒有可用方案。", .ko: "현재 이용 가능한 플랜이 없습니다.", .es: "No hay planes disponibles en este momento.", .fr: "Aucune offre disponible pour le moment.", .de: "Derzeit sind keine Plaene verfuegbar.", .ptBR: "Nenhum plano disponivel no momento.", .it: "Nessun piano disponibile al momento.", .th: "ขณะนี้ยังไม่มีแพลนที่ใช้งานได้", .id: "Tidak ada paket yang tersedia saat ini.", .vi: "Hien tai khong co goi nao kha dung."]) }
    static var purchaseFailed: String { t(ja: "購入に失敗しました。再度お試しください。", en: "Purchase failed. Please try again.", [.zhHans: "购买失败，请重试。", .zhHant: "購買失敗，請再試一次。", .ko: "구매에 실패했습니다. 다시 시도해 주세요.", .es: "La compra fallo. Intentalo de nuevo.", .fr: "L'achat a echoue. Veuillez reessayer.", .de: "Kauf fehlgeschlagen. Bitte versuche es erneut.", .ptBR: "Falha na compra. Tente novamente.", .it: "Acquisto non riuscito. Riprova.", .th: "การซื้อไม่สำเร็จ โปรดลองอีกครั้ง", .id: "Pembelian gagal. Silakan coba lagi.", .vi: "Mua khong thanh cong. Vui long thu lai."]) }
    static var restoreFailed: String { t(ja: "復元に失敗しました。再度お試しください。", en: "Restore failed. Please try again.", [.zhHans: "恢复失败，请重试。", .zhHant: "恢復失敗，請再試一次。", .ko: "복원에 실패했습니다. 다시 시도해 주세요.", .es: "La restauracion fallo. Intentalo de nuevo.", .fr: "La restauration a echoue. Veuillez reessayer.", .de: "Wiederherstellung fehlgeschlagen. Bitte erneut versuchen.", .ptBR: "Falha ao restaurar. Tente novamente.", .it: "Ripristino non riuscito. Riprova.", .th: "การกู้คืนไม่สำเร็จ โปรดลองอีกครั้ง", .id: "Pemulihan gagal. Silakan coba lagi.", .vi: "Khoi phuc that bai. Vui long thu lai."]) }
    static var noActiveSubscription: String { t(ja: "有効なサブスクリプションが見つかりませんでした。", en: "No active subscription was found.", [.zhHans: "未找到有效订阅。", .zhHant: "找不到有效訂閱。", .ko: "활성 구독을 찾을 수 없습니다.", .es: "No se encontro una suscripcion activa.", .fr: "Aucun abonnement actif trouve.", .de: "Kein aktives Abo gefunden.", .ptBR: "Nenhuma assinatura ativa encontrada.", .it: "Nessun abbonamento attivo trovato.", .th: "ไม่พบการสมัครสมาชิกที่ใช้งานอยู่", .id: "Tidak ditemukan langganan aktif.", .vi: "Khong tim thay goi dang ky dang hoat dong."]) }
    static var noCurrentUserError: String { t(ja: "現在のユーザーが見つかりません。もう一度お試しください。", en: "We couldn't find the current user. Please try again.", [.zhHans: "找不到当前用户，请再试一次。", .zhHant: "找不到目前的使用者，請再試一次。", .ko: "현재 사용자를 찾을 수 없습니다. 다시 시도해 주세요.", .es: "No pudimos encontrar al usuario actual. Intentalo de nuevo.", .fr: "Impossible de trouver l'utilisateur actuel. Veuillez reessayer.", .de: "Der aktuelle Nutzer konnte nicht gefunden werden. Bitte erneut versuchen.", .ptBR: "Nao foi possivel encontrar o usuario atual. Tente novamente.", .it: "Impossibile trovare l'utente corrente. Riprova.", .th: "ไม่พบผู้ใช้ปัจจุบัน โปรดลองอีกครั้ง", .id: "Kami tidak dapat menemukan pengguna saat ini. Silakan coba lagi.", .vi: "Khong tim thay nguoi dung hien tai. Vui long thu lai."]) }
    static var paywallHeroTitle: String { t(ja: "つぶやきを\nもっと自由に", en: "Whisper more freely", [.zhHans: "让轻语\n更自由一些", .zhHant: "讓輕語\n更自由一些", .ko: "속삭임을\n더 자유롭게", .es: "Susurra\ncon mas libertad", .fr: "Murmurez\nplus librement", .de: "Fluestere\nfreier", .ptBR: "Sussurre\ncom mais liberdade", .it: "Sussurra\ncon piu liberta", .th: "กระซิบได้\nอย่างอิสระยิ่งขึ้น", .id: "Berbisik\nlebih bebas", .vi: "Thi tham\nmot cach tu do hon"]) }
    static var paywallAgreementNote: String { t(ja: "登録を行うことで、利用規約とプライバシーポリシーに同意したものとみなされます。", en: "By subscribing, you agree to the Terms of Use and Privacy Policy.", [.zhHans: "订阅即表示你同意使用条款与隐私政策。", .zhHant: "訂閱即表示你同意使用條款與隱私權政策。", .ko: "구독하면 이용 약관 및 개인정보 처리방침에 동의한 것으로 간주됩니다.", .es: "Al suscribirte, aceptas los Terminos de uso y la Politica de privacidad.", .fr: "En vous abonnant, vous acceptez les Conditions d'utilisation et la Politique de confidentialite.", .de: "Mit dem Abo stimmst du den Nutzungsbedingungen und der Datenschutzrichtlinie zu.", .ptBR: "Ao assinar, voce concorda com os Termos de Uso e a Politica de Privacidade.", .it: "Abbonandoti accetti i Termini di utilizzo e l'Informativa sulla privacy.", .th: "เมื่อสมัครสมาชิก ถือว่าคุณยอมรับข้อกำหนดการใช้งานและนโยบายความเป็นส่วนตัว", .id: "Dengan berlangganan, Anda menyetujui Ketentuan Penggunaan dan Kebijakan Privasi.", .vi: "Khi dang ky, ban dong y voi Dieu khoan su dung va Chinh sach quyen rieng tu."]) }
    static var yearlyPlan: String { t(ja: "年間", en: "Yearly", [.zhHans: "年度", .zhHant: "年度", .ko: "연간", .es: "Anual", .fr: "Annuel", .de: "Jaehrlich", .ptBR: "Anual", .it: "Annuale", .th: "รายปี", .id: "Tahunan", .vi: "Hang nam"]) }
    static var monthlyPlan: String { t(ja: "毎月", en: "Monthly", [.zhHans: "每月", .zhHant: "每月", .ko: "월간", .es: "Mensual", .fr: "Mensuel", .de: "Monatlich", .ptBR: "Mensal", .it: "Mensile", .th: "รายเดือน", .id: "Bulanan", .vi: "Hang thang"]) }
    static var weeklyPlan: String { t(ja: "毎週", en: "Weekly", [.zhHans: "每周", .zhHant: "每週", .ko: "주간", .es: "Semanal", .fr: "Hebdomadaire", .de: "Woechentlich", .ptBR: "Semanal", .it: "Settimanale", .th: "รายสัปดาห์", .id: "Mingguan", .vi: "Hang tuan"]) }
    static var lifetimePlan: String { t(ja: "買い切り", en: "Lifetime", [.zhHans: "永久", .zhHant: "永久", .ko: "평생", .es: "Vitalicio", .fr: "A vie", .de: "Lebenslang", .ptBR: "Vitalicio", .it: "A vita", .th: "ตลอดชีพ", .id: "Seumur hidup", .vi: "Tron doi"]) }
    static var yearlyPlanSubtitle: String { t(ja: "ここを日常にしたい方へ", en: "For people who make this a ritual", [.zhHans: "适合想把这里变成日常的人", .zhHant: "適合想把這裡變成日常的人", .ko: "이곳을 일상처럼 쓰고 싶은 분께", .es: "Para quienes quieren hacer de esto una rutina", .fr: "Pour ceux qui veulent en faire un rituel", .de: "Fuer Menschen, die dies zur Gewohnheit machen wollen", .ptBR: "Para quem quer tornar isso um ritual diario", .it: "Per chi vuole farne un'abitudine", .th: "สำหรับคนที่อยากให้ที่นี่เป็นส่วนหนึ่งของทุกวัน", .id: "Untuk yang ingin menjadikan ini bagian dari keseharian", .vi: "Danh cho nhung ai muon bien noi nay thanh thoi quen hang ngay"]) }
    static var monthlyPlanSubtitle: String { t(ja: "気軽に試したい方へ", en: "Try with flexibility", [.zhHans: "适合想轻松试用的人", .zhHant: "適合想輕鬆試用的人", .ko: "가볍게 써보고 싶은 분께", .es: "Para probar con flexibilidad", .fr: "Pour essayer en toute flexibilite", .de: "Zum flexiblen Ausprobieren", .ptBR: "Para experimentar com flexibilidade", .it: "Per provare con flessibilita", .th: "สำหรับคนที่อยากลองใช้อย่างสบาย ๆ", .id: "Untuk mencoba dengan fleksibel", .vi: "De thu voi su linh hoat"]) }
    static var weeklyPlanSubtitle: String { t(ja: "短期で試したい方へ", en: "Short-term trial", [.zhHans: "适合短期体验", .zhHant: "適合短期體驗", .ko: "짧게 체험해 보고 싶은 분께", .es: "Prueba a corto plazo", .fr: "Essai a court terme", .de: "Kurzfristig ausprobieren", .ptBR: "Teste de curto prazo", .it: "Prova a breve termine", .th: "สำหรับการลองใช้ระยะสั้น", .id: "Uji coba jangka pendek", .vi: "Dung thu ngan han"]) }
    static var lifetimePlanSubtitle: String { t(ja: "一度の購入でずっと", en: "One-time unlock", [.zhHans: "一次购买，长期解锁", .zhHant: "一次購買，長期解鎖", .ko: "한 번 구매로 계속", .es: "Desbloqueo de una sola vez", .fr: "Deblocage en un seul achat", .de: "Einmal kaufen, dauerhaft nutzen", .ptBR: "Desbloqueio com um unico pagamento", .it: "Sblocco con un solo acquisto", .th: "ซื้อครั้งเดียว ใช้งานได้ยาว", .id: "Buka sekali bayar", .vi: "Mo khoa chi voi mot lan mua"]) }
    static var showTranslation: String { t(ja: "翻訳を表示する", en: "Show translation", [.zhHans: "显示翻译", .zhHant: "顯示翻譯", .ko: "번역 보기", .es: "Mostrar traduccion", .fr: "Afficher la traduction", .de: "Uebersetzung anzeigen", .ptBR: "Mostrar traducao", .it: "Mostra traduzione", .th: "แสดงคำแปล", .id: "Tampilkan terjemahan", .vi: "Hien ban dich"]) }
    static var showOriginal: String { t(ja: "原文を表示する", en: "Show original", [.zhHans: "显示原文", .zhHant: "顯示原文", .ko: "원문 보기", .es: "Mostrar original", .fr: "Afficher l'original", .de: "Original anzeigen", .ptBR: "Mostrar original", .it: "Mostra originale", .th: "แสดงต้นฉบับ", .id: "Tampilkan asli", .vi: "Hien ban goc"]) }
    static var translatedText: String { t(ja: "翻訳文", en: "Translation", [.zhHans: "译文", .zhHant: "譯文", .ko: "번역문", .es: "Traduccion", .fr: "Traduction", .de: "Uebersetzung", .ptBR: "Traducao", .it: "Traduzione", .th: "คำแปล", .id: "Terjemahan", .vi: "Ban dich"]) }
    static func originalText(_ languageName: String?) -> String {
        return t(ja: "原文", en: "Original", [.zhHans: "原文", .zhHant: "原文", .ko: "원문", .es: "Original", .fr: "Original", .de: "Original", .ptBR: "Original", .it: "Originale", .th: "ต้นฉบับ", .id: "Asli", .vi: "Gốc"])
    }
    static var translating: String { t(ja: "翻訳中…", en: "Translating…", [.zhHans: "翻译中…", .zhHant: "翻譯中…", .ko: "번역 중…", .es: "Traduciendo…", .fr: "Traduction…", .de: "Übersetze…", .ptBR: "Traduzindo…", .it: "Traduco…", .th: "กำลังแปล…", .id: "Menerjemah…", .vi: "Đang dịch…"]) }
    static func translateAction(_ languageName: String?) -> String {
        return t(ja: "翻訳する", en: "Translate", [.zhHans: "翻译", .zhHant: "翻譯", .ko: "번역", .es: "Traducir", .fr: "Traduire", .de: "Übersetzen", .ptBR: "Traduzir", .it: "Traduci", .th: "แปล", .id: "Terjemah", .vi: "Dịch"])
    }
    static var translationReadyLabel: String { t(ja: "翻訳済み", en: "Translated", [.zhHans: "已翻译", .zhHant: "已翻譯", .ko: "번역됨", .es: "Traducido", .fr: "Traduit", .de: "Übersetzt", .ptBR: "Traduzido", .it: "Tradotto", .th: "แปลแล้ว", .id: "Diterjemahkan", .vi: "Đã dịch"]) }
    static func translationReady(_ languageName: String?) -> String {
        return translationReadyLabel
    }
    static var justNow: String { t(ja: "たった今", en: "Just now", [.zhHans: "刚刚", .zhHant: "剛剛", .ko: "방금 전", .es: "Ahora mismo", .fr: "A l'instant", .de: "Gerade eben", .ptBR: "Agora mesmo", .it: "Proprio ora", .th: "เมื่อสักครู่", .id: "Baru saja", .vi: "Vua xong"]) }
    static var aFewMinutesAgo: String { t(ja: "数分前", en: "A few min ago", [.zhHans: "几分钟前", .zhHant: "幾分鐘前", .ko: "몇 분 전", .es: "Hace unos minutos", .fr: "Il y a quelques minutes", .de: "Vor ein paar Minuten", .ptBR: "Ha alguns minutos", .it: "Pochi minuti fa", .th: "ไม่กี่นาทีก่อน", .id: "Beberapa menit lalu", .vi: "Vai phut truoc"]) }
    static var tenMinutesAgo: String { t(ja: "10分前", en: "10 min ago", [.zhHans: "10分钟前", .zhHant: "10 分鐘前", .ko: "10분 전", .es: "Hace 10 min", .fr: "Il y a 10 min", .de: "Vor 10 Min.", .ptBR: "Ha 10 min", .it: "10 min fa", .th: "10 นาทีที่แล้ว", .id: "10 menit lalu", .vi: "10 phut truoc"]) }
    static var thirtyMinutesAgo: String { t(ja: "30分前", en: "30 min ago", [.zhHans: "30分钟前", .zhHant: "30 分鐘前", .ko: "30분 전", .es: "Hace 30 min", .fr: "Il y a 30 min", .de: "Vor 30 Min.", .ptBR: "Ha 30 min", .it: "30 min fa", .th: "30 นาทีที่แล้ว", .id: "30 menit lalu", .vi: "30 phut truoc"]) }
    static var oneHourAgo: String { t(ja: "1時間前", en: "1 hour ago", [.zhHans: "1小时前", .zhHant: "1 小時前", .ko: "1시간 전", .es: "Hace 1 hora", .fr: "Il y a 1 heure", .de: "Vor 1 Stunde", .ptBR: "Ha 1 hora", .it: "1 ora fa", .th: "1 ชั่วโมงที่แล้ว", .id: "1 jam lalu", .vi: "1 gio truoc"]) }
    static var twoHoursAgo: String { t(ja: "2時間前", en: "2 hours ago", [.zhHans: "2小时前", .zhHant: "2 小時前", .ko: "2시간 전", .es: "Hace 2 horas", .fr: "Il y a 2 heures", .de: "Vor 2 Stunden", .ptBR: "Ha 2 horas", .it: "2 ore fa", .th: "2 ชั่วโมงที่แล้ว", .id: "2 jam lalu", .vi: "2 gio truoc"]) }
    static var fourHoursAgo: String { t(ja: "4時間前", en: "4 hours ago", [.zhHans: "4小时前", .zhHant: "4 小時前", .ko: "4시간 전", .es: "Hace 4 horas", .fr: "Il y a 4 heures", .de: "Vor 4 Stunden", .ptBR: "Ha 4 horas", .it: "4 ore fa", .th: "4 ชั่วโมงที่แล้ว", .id: "4 jam lalu", .vi: "4 gio truoc"]) }
    static var today: String { t(ja: "今日", en: "Today", [.zhHans: "今天", .zhHant: "今天", .ko: "오늘", .es: "Hoy", .fr: "Aujourd'hui", .de: "Heute", .ptBR: "Hoje", .it: "Oggi", .th: "วันนี้", .id: "Hari ini", .vi: "Hom nay"]) }
    static var yesterday: String { t(ja: "昨日", en: "Yesterday", [.zhHans: "昨天", .zhHant: "昨天", .ko: "어제", .es: "Ayer", .fr: "Hier", .de: "Gestern", .ptBR: "Ontem", .it: "Ieri", .th: "เมื่อวาน", .id: "Kemarin", .vi: "Hom qua"]) }
    static func daysAgo(_ count: Int) -> String {
        switch lang {
        case .ja: return "\(count)日前"
        case .zhHans: return "\(count)天前"
        case .zhHant: return "\(count)天前"
        case .ko: return "\(count)일 전"
        case .es: return "Hace \(count) dias"
        case .fr: return "Il y a \(count) jours"
        case .de: return "Vor \(count) Tagen"
        case .ptBR: return "Ha \(count) dias"
        case .it: return "\(count) giorni fa"
        case .th: return "\(count) วันที่แล้ว"
        case .id: return "\(count) hari lalu"
        case .vi: return "\(count) ngay truoc"
        case .en: return "\(count) days ago"
        }
    }
    static var oneWeekAgo: String { t(ja: "1週間前", en: "1 week ago", [.zhHans: "1周前", .zhHant: "1 週前", .ko: "1주 전", .es: "Hace 1 semana", .fr: "Il y a 1 semaine", .de: "Vor 1 Woche", .ptBR: "Ha 1 semana", .it: "1 settimana fa", .th: "1 สัปดาห์ที่แล้ว", .id: "1 minggu lalu", .vi: "1 tuan truoc"]) }
    static var overAWeekAgo: String { t(ja: "1週間以上前", en: "Over a week ago", [.zhHans: "一周以上前", .zhHant: "一週以上前", .ko: "1주 이상 전", .es: "Hace mas de una semana", .fr: "Il y a plus d'une semaine", .de: "Vor ueber einer Woche", .ptBR: "Ha mais de uma semana", .it: "Piu di una settimana fa", .th: "มากกว่า 1 สัปดาห์ที่แล้ว", .id: "Lebih dari seminggu lalu", .vi: "Hon mot tuan truoc"]) }
    static var splashMorning: String { t(ja: "いい日になりますように", en: "Hope today turns out gently for you", [.zhHans: "愿今天温柔以待", .zhHant: "願今天溫柔以待", .ko: "좋은 하루가 되길", .es: "Que hoy sea un buen día", .fr: "Que cette journée soit douce", .de: "Möge der Tag sanft beginnen", .ptBR: "Que hoje seja um bom dia", .it: "Che sia una giornata serena", .th: "ขอให้วันนี้เป็นวันที่ดี", .id: "Semoga hari ini menyenangkan", .vi: "Mong hôm nay sẽ thật tốt đẹp"]) }
    static var splashDaytime: String { t(ja: "ひと息つける時間になりますように", en: "Hope you find a moment to breathe", [.zhHans: "愿你找到片刻喘息", .zhHant: "願你找到片刻喘息", .ko: "잠시 쉬어갈 수 있기를", .es: "Que encuentres un momento de calma", .fr: "Puissiez-vous trouver un instant de répit", .de: "Mögest du einen Moment zum Durchatmen finden", .ptBR: "Que você encontre um momento de paz", .it: "Che tu possa trovare un momento di respiro", .th: "ขอให้ได้พักหายใจสักครู่", .id: "Semoga kamu menemukan waktu untuk bernapas", .vi: "Mong bạn tìm được phút giây thư giãn"]) }
    static var splashEvening: String { t(ja: "今日の余韻がやさしく残りますように", en: "Hope today's afterglow stays soft", [.zhHans: "愿今天的余韵温柔留存", .zhHant: "願今天的餘韻溫柔留存", .ko: "오늘의 여운이 부드럽게 남기를", .es: "Que el recuerdo de hoy sea cálido", .fr: "Que l'écho de cette journée reste doux", .de: "Möge das Nachleuchten des Tages sanft bleiben", .ptBR: "Que a lembrança de hoje permaneça suave", .it: "Che il ricordo di oggi resti dolce", .th: "ขอให้ความรู้สึกดี ๆ ของวันนี้คงอยู่", .id: "Semoga sisa hari ini terasa hangat", .vi: "Mong dư vị hôm nay còn đọng lại dịu dàng"]) }
    static var splashNight: String { t(ja: "今夜が静かでやさしい時間になりますように", en: "Hope tonight feels quiet and kind", [.zhHans: "愿今夜宁静而温柔", .zhHant: "願今夜寧靜而溫柔", .ko: "오늘 밤이 고요하고 따뜻하기를", .es: "Que esta noche sea tranquila y amable", .fr: "Que cette nuit soit calme et douce", .de: "Möge diese Nacht still und sanft sein", .ptBR: "Que esta noite seja calma e gentil", .it: "Che questa notte sia quieta e gentile", .th: "ขอให้คืนนี้เงียบสงบและอ่อนโยน", .id: "Semoga malam ini tenang dan lembut", .vi: "Mong đêm nay yên bình và dịu dàng"]) }

    static func backgroundName(_ type: BackgroundType) -> String {
        switch type {
        case .lighthouse:   return t(ja: "灯台と海", en: "Lighthouse and Sea", [.zhHans: "灯塔与海", .zhHant: "燈塔與海", .ko: "등대와 바다", .es: "Faro y mar", .fr: "Phare et mer", .de: "Leuchtturm und Meer", .ptBR: "Farol e mar", .it: "Faro e mare", .th: "ประภาคารและทะเล", .id: "Mercusuar dan laut", .vi: "Hải đăng và biển"])
        case .lonePath:     return t(ja: "一本道", en: "Lone Road", [.zhHans: "一条路", .zhHant: "一條路", .ko: "외길", .es: "Camino solitario", .fr: "Route solitaire", .de: "Einsame Straße", .ptBR: "Estrada solitária", .it: "Strada solitaria", .th: "ถนนสายเดียว", .id: "Jalan sunyi", .vi: "Con đường đơn độc"])
        case .cafe:         return t(ja: "カフェ", en: "Cafe", [.zhHans: "咖啡馆", .zhHant: "咖啡館", .ko: "카페", .es: "Cafe", .fr: "Cafe", .de: "Café", .ptBR: "Café", .it: "Caffè", .th: "คาเฟ่", .id: "Kafe", .vi: "Quan cà phê"])
        case .sunlitLeaves: return t(ja: "木漏れ日", en: "Sunlit Leaves", [.zhHans: "树影阳光", .zhHant: "樹影陽光", .ko: "나뭇잎 사이 햇살", .es: "Luz entre hojas", .fr: "Lumiere entre les feuilles", .de: "Licht zwischen den Blaettern", .ptBR: "Luz entre folhas", .it: "Luce tra le foglie", .th: "แสงลอดใบไม้", .id: "Cahaya sela daun", .vi: "Nang qua tan la"])
        case .slope:        return t(ja: "坂道", en: "Slope", [.zhHans: "坡道", .zhHant: "坡道", .ko: "언덕길", .es: "Cuesta", .fr: "Pente", .de: "Abhang", .ptBR: "Ladeira", .it: "Pendio", .th: "ทางลาด", .id: "Lereng", .vi: "Dốc"])
        case .horizon:      return t(ja: "水平線", en: "Horizon", [.zhHans: "地平线", .zhHant: "地平線", .ko: "수평선", .es: "Horizonte", .fr: "Horizon", .de: "Horizont", .ptBR: "Horizonte", .it: "Orizzonte", .th: "เส้นขอบฟ้า", .id: "Horizon", .vi: "Đường chân trời"])
        case .balcony:      return t(ja: "ベランダ", en: "Balcony", [.zhHans: "阳台", .zhHant: "陽台", .ko: "베란다", .es: "Balcon", .fr: "Balcon", .de: "Balkon", .ptBR: "Varanda", .it: "Balcone", .th: "ระเบียง", .id: "Balkon", .vi: "Ban cong"])
        case .windmillHill: return t(ja: "風車と丘", en: "Windmill Hill", [.zhHans: "风车与山丘", .zhHant: "風車與山丘", .ko: "풍차와 언덕", .es: "Molino y colina", .fr: "Moulin et colline", .de: "Windmuehlenhuegel", .ptBR: "Moinho e colina", .it: "Mulino e collina", .th: "กังหันลมกับเนินเขา", .id: "Kincir dan bukit", .vi: "Coi xay gio va doi"])
        case .cherryMirror: return t(ja: "桜と水鏡", en: "Cherry and Reflection", [.zhHans: "樱花与水镜", .zhHant: "櫻花與水鏡", .ko: "벚꽃과 수면", .es: "Cerezos y reflejo", .fr: "Cerisiers et reflet", .de: "Kirschblueten und Spiegelung", .ptBR: "Cerejeiras e reflexo", .it: "Ciliegi e riflesso", .th: "ซากุระกับเงาสะท้อนน้ำ", .id: "Sakura dan pantulan", .vi: "Hoa anh dao va mat nuoc"])
        case .snowLamp:     return t(ja: "雪と街灯", en: "Snow and Lamp", [.zhHans: "雪与街灯", .zhHant: "雪與街燈", .ko: "눈과 가로등", .es: "Nieve y farol", .fr: "Neige et lampadaire", .de: "Schnee und Strassenlaterne", .ptBR: "Neve e poste de luz", .it: "Neve e lampione", .th: "หิมะกับโคมไฟถนน", .id: "Salju dan lampu jalan", .vi: "Tuyet va den duong"])
        }
    }

    static func shapeName(_ type: ShapeType) -> String {
        switch type {
        case .glossyBubble: return t(ja: "バブル", en: "Bubble", [.zhHans: "气泡", .zhHant: "泡泡", .ko: "버블", .es: "Burbuja", .fr: "Bulle", .de: "Blase", .ptBR: "Bolha", .it: "Bolla", .th: "บับเบิล", .id: "Gelembung", .vi: "Bong bong"])
        case .simpleBubble: return t(ja: "丸型", en: "Round", [.zhHans: "圆形", .zhHant: "圓形", .ko: "원형", .es: "Redonda", .fr: "Ronde", .de: "Rund", .ptBR: "Redonda", .it: "Rotonda", .th: "ทรงกลม", .id: "Bulat", .vi: "Tron"])
        case .speechBubble: return t(ja: "吹き出し", en: "Speech", [.zhHans: "对话框", .zhHant: "對話框", .ko: "말풍선", .es: "Bocadillo", .fr: "Bulle de dialogue", .de: "Sprechblase", .ptBR: "Balao", .it: "Fumetto", .th: "กล่องคำพูด", .id: "Balon percakapan", .vi: "Bong thoai"])
        case .heart: return t(ja: "ハート", en: "Heart", [.zhHans: "爱心", .zhHant: "愛心", .ko: "하트", .es: "Corazon", .fr: "Coeur", .de: "Herz", .ptBR: "Coracao", .it: "Cuore", .th: "หัวใจ", .id: "Hati", .vi: "Trai tim"])
        case .star: return t(ja: "星型", en: "Star", [.zhHans: "星形", .zhHant: "星形", .ko: "별 모양", .es: "Estrella", .fr: "Etoile", .de: "Stern", .ptBR: "Estrela", .it: "Stella", .th: "ดาว", .id: "Bintang", .vi: "Ngoi sao"])
        case .snowflake: return t(ja: "雪の結晶", en: "Snowflake", [.zhHans: "雪花", .zhHant: "雪花", .ko: "눈송이", .es: "Copo de nieve", .fr: "Flocon", .de: "Schneeflocke", .ptBR: "Floco de neve", .it: "Fiocco di neve", .th: "เกล็ดหิมะ", .id: "Keping salju", .vi: "Bong tuyet"])
        }
    }

    static func bubbleColorName(_ color: BubbleColor) -> String {
        switch color {
        case .pastelBlue: return t(ja: "スカイブルー", en: "Sky Blue", [.zhHans: "天空蓝", .zhHant: "天空藍", .ko: "스카이 블루", .es: "Azul cielo", .fr: "Bleu ciel", .de: "Himmelblau", .ptBR: "Azul-celeste", .it: "Azzurro cielo", .th: "ฟ้าสว่าง", .id: "Biru langit", .vi: "Xanh troi"])
        case .pastelPink: return t(ja: "ピンク", en: "Pink", [.zhHans: "粉色", .zhHant: "粉紅", .ko: "핑크", .es: "Rosa", .fr: "Rose", .de: "Pink", .ptBR: "Rosa", .it: "Rosa", .th: "ชมพู", .id: "Merah muda", .vi: "Hong"])
        case .pastelPurple: return t(ja: "ラベンダー", en: "Lavender", [.zhHans: "薰衣草紫", .zhHant: "薰衣草紫", .ko: "라벤더", .es: "Lavanda", .fr: "Lavande", .de: "Lavendel", .ptBR: "Lavanda", .it: "Lavanda", .th: "ลาเวนเดอร์", .id: "Lavender", .vi: "Oai huong"])
        case .pastelGreen: return t(ja: "ミント", en: "Mint", [.zhHans: "薄荷绿", .zhHant: "薄荷綠", .ko: "민트", .es: "Menta", .fr: "Menthe", .de: "Mint", .ptBR: "Menta", .it: "Menta", .th: "มิ้นต์", .id: "Mint", .vi: "Bac ha"])
        case .pastelOrange: return t(ja: "ピーチ", en: "Peach", [.zhHans: "蜜桃色", .zhHant: "蜜桃色", .ko: "피치", .es: "Melocoton", .fr: "Peche", .de: "Pfirsich", .ptBR: "Pessego", .it: "Pesca", .th: "พีช", .id: "Peach", .vi: "Dao"])
        case .pastelYellow: return t(ja: "レモン", en: "Lemon", [.zhHans: "柠檬黄", .zhHant: "檸檬黃", .ko: "레몬", .es: "Limon", .fr: "Citron", .de: "Zitrone", .ptBR: "Limao", .it: "Limone", .th: "เลมอน", .id: "Lemon", .vi: "Chanh"])
        case .pastelRed: return t(ja: "チェリー", en: "Cherry", [.zhHans: "樱桃红", .zhHant: "櫻桃紅", .ko: "체리", .es: "Cereza", .fr: "Cerise", .de: "Kirsche", .ptBR: "Cereja", .it: "Ciliegia", .th: "เชอร์รี่", .id: "Ceri", .vi: "Anh dao"])
        case .pastelMint: return t(ja: "ターコイズ", en: "Turquoise", [.zhHans: "青绿色", .zhHant: "青綠色", .ko: "터콰이즈", .es: "Turquesa", .fr: "Turquoise", .de: "Tuerkis", .ptBR: "Turquesa", .it: "Turchese", .th: "เทอร์ควอยซ์", .id: "Turkis", .vi: "Ngoc lam"])
        case .pastelTeal: return t(ja: "エメラルド", en: "Emerald", [.zhHans: "翡翠绿", .zhHant: "翡翠綠", .ko: "에메랄드", .es: "Esmeralda", .fr: "Emeraude", .de: "Smaragd", .ptBR: "Esmeralda", .it: "Smeraldo", .th: "มรกต", .id: "Emerald", .vi: "Luc bao"])
        case .pastelGray: return t(ja: "グレー", en: "Gray", [.zhHans: "灰色", .zhHant: "灰色", .ko: "회색", .es: "Gris", .fr: "Gris", .de: "Grau", .ptBR: "Cinza", .it: "Grigio", .th: "เทา", .id: "Abu-abu", .vi: "Xam"])
        case .pastelBeige: return t(ja: "ベージュ", en: "Beige", [.zhHans: "米色", .zhHant: "米色", .ko: "베이지", .es: "Beis", .fr: "Beige", .de: "Beige", .ptBR: "Bege", .it: "Beige", .th: "เบจ", .id: "Beige", .vi: "Be"])
        case .pastelNavy: return t(ja: "ネイビー", en: "Navy", [.zhHans: "海军蓝", .zhHant: "海軍藍", .ko: "네이비", .es: "Azul marino", .fr: "Bleu marine", .de: "Marineblau", .ptBR: "Azul-marinho", .it: "Blu navy", .th: "กรมท่า", .id: "Navy", .vi: "Xanh navy"])
        case .pastelCoral: return t(ja: "コーラル", en: "Coral", [.zhHans: "珊瑚色", .zhHant: "珊瑚色", .ko: "코랄", .es: "Coral", .fr: "Corail", .de: "Koralle", .ptBR: "Coral", .it: "Corallo", .th: "คอรัล", .id: "Coral", .vi: "San ho"])
        case .pastelOlive: return t(ja: "オリーブ", en: "Olive", [.zhHans: "橄榄色", .zhHant: "橄欖色", .ko: "올리브", .es: "Oliva", .fr: "Olive", .de: "Oliv", .ptBR: "Oliva", .it: "Oliva", .th: "โอลีฟ", .id: "Zaitun", .vi: "O liu"])
        case .black: return t(ja: "ブラック", en: "Black", [.zhHans: "黑色", .zhHant: "黑色", .ko: "블랙", .es: "Negro", .fr: "Noir", .de: "Schwarz", .ptBR: "Preto", .it: "Nero", .th: "ดำ", .id: "Hitam", .vi: "Den"])
        case .white: return t(ja: "ホワイト", en: "White", [.zhHans: "白色", .zhHant: "白色", .ko: "화이트", .es: "Blanco", .fr: "Blanc", .de: "Weiss", .ptBR: "Branco", .it: "Bianco", .th: "ขาว", .id: "Putih", .vi: "Trang"])
        }
    }

    // ── 日付フォーマット ──
    static var dateLocaleId: String { lang.localeIdentifier }
    static var dateFormat: String {
        switch lang {
        case .ja: return "yyyy年M月d日(E) HH:mm"
        case .zhHans: return "yyyy年M月d日(E) HH:mm"
        case .zhHant: return "yyyy年M月d日(E) HH:mm"
        case .ko: return "yyyy년 M월 d일 (E) HH:mm"
        case .es: return "d MMM yyyy (E) HH:mm"
        case .fr: return "d MMM yyyy (E) HH:mm"
        case .de: return "d. MMM yyyy (E) HH:mm"
        case .ptBR: return "d 'de' MMM 'de' yyyy (E) HH:mm"
        case .it: return "d MMM yyyy (E) HH:mm"
        case .th: return "d MMM yyyy (E) HH:mm"
        case .id: return "d MMM yyyy (E) HH:mm"
        case .vi: return "d MMM yyyy (E) HH:mm"
        case .en: return "MMM d, yyyy (E) h:mm a"
        }
    }
    static var timeFormat: String {
        switch lang {
        case .en: return "h:mm a"
        default: return "HH:mm"
        }
    }
    static var dayTitleFormat: String {
        switch lang {
        case .ja: return "yyyy年 M月 d日(E)"
        case .zhHans: return "yyyy年 M月 d日(E)"
        case .zhHant: return "yyyy年 M月 d日(E)"
        case .ko: return "yyyy년 M월 d일 (E)"
        case .es: return "d 'de' MMMM yyyy (E)"
        case .fr: return "d MMMM yyyy (E)"
        case .de: return "d. MMMM yyyy (E)"
        case .ptBR: return "d 'de' MMMM 'de' yyyy (E)"
        case .it: return "d MMMM yyyy (E)"
        case .th: return "d MMMM yyyy (E)"
        case .id: return "d MMMM yyyy (E)"
        case .vi: return "d MMMM yyyy (E)"
        case .en: return "MMMM d, yyyy (E)"
        }
    }
}

enum AudioPrefs {
    private static let ud = UserDefaults.standard

    static var bgmVolume: Float {
        get { ud.object(forKey: DefaultsKey.bgmVolume) as? Float ?? 0.8 }
        set { ud.set(newValue, forKey: DefaultsKey.bgmVolume) }
    }
    static var sfxVolume: Float {
        get { ud.object(forKey: DefaultsKey.sfxVolume) as? Float ?? 0.8 }
        set { ud.set(newValue, forKey: DefaultsKey.sfxVolume) }
    }
    static var bgmMuted: Bool {
        get { ud.object(forKey: DefaultsKey.bgmMuted) as? Bool ?? false }
        set { ud.set(newValue, forKey: DefaultsKey.bgmMuted) }
    }
    static var sfxMuted: Bool {
        get { ud.object(forKey: DefaultsKey.sfxMuted) as? Bool ?? false }
        set { ud.set(newValue, forKey: DefaultsKey.sfxMuted) }
    }
    static func registerDefaults() {
            UserDefaults.standard.register(defaults: [
                DefaultsKey.bgmVolume: 0.8,
                DefaultsKey.sfxVolume: 0.8,
                DefaultsKey.bgmMuted:  false,
                DefaultsKey.sfxMuted:  false,
            ])
        }
}

import UIKit

struct AppAudioBootstrap {
    static func apply() {
        // SFX
        let savedSFXVol = AudioPrefs.sfxMuted ? 0 : AudioPrefs.sfxVolume
        SFXManager.shared.volume = savedSFXVol
        SFXManager.shared.prime()

        // BGM
        let savedBGMVol = AudioPrefs.bgmMuted ? 0 : AudioPrefs.bgmVolume
        BGMManager.shared.volume = savedBGMVol
        // ここでBGMを自動再生しない設計なら何もしない。必要なら:
        // if !AudioPrefs.bgmMuted { BGMManager.shared.play(for: .someBackground) }
    }
}
// MARK: - Video Background View
struct VideoBackgroundView: UIViewRepresentable {
    let filename: String
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        guard let path = Bundle.main.path(forResource: filename, ofType: "mp4") else {
            return view
        }
        let player = AVQueuePlayer()
        let playerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.frame = UIScreen.main.bounds
        view.layer.addSublayer(playerLayer)
        let item = AVPlayerItem(url: URL(fileURLWithPath: path))
        let looper = AVPlayerLooper(player: player, templateItem: item)
        player.play()
        // ループ維持のため保持
        context.coordinator.player = player
        context.coordinator.looper = looper
        return view
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }
    class Coordinator {
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?
    }
}

// MARK: - Floating Cloud View
struct FloatingCloudView: View {
    @State private var offset: CGFloat = 0
    let cloudNumber: Int
    let screenWidth: CGFloat
    var body: some View {
        cloudShape
            .fill(
                LinearGradient(
                    colors: [ Color.white.opacity(0.95), Color.white.opacity(0.7) ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: 150, height: 60)
            .shadow(color: Color.black.opacity(0.1), radius: 5, y: 3)
            .offset(x: offset)
            .onAppear {
                withAnimation(.linear(duration: Double.random(in: 20...30)).repeatForever(autoreverses: false)) {
                    offset = screenWidth + 200
                }
            }
    }
    var cloudShape: some Shape {
        Path { path in
            path.addEllipse(in: CGRect(x: 0, y: 20, width: 50, height: 30))
            path.addEllipse(in: CGRect(x: 35, y: 5, width: 60, height: 40))
            path.addEllipse(in: CGRect(x: 70, y: 15, width: 50, height: 35))
        }
    }
}

// MARK: - Animated Star
struct AnimatedStar: View {
    let x: CGFloat
    let y: CGFloat
    @State private var opacity: Double = 0.3
    @State private var scale: CGFloat = 1.0
    var body: some View {
        StarShape()
            .fill(Color.white)
            .frame(width: 8, height: 8)
            .scaleEffect(scale)
            .opacity(opacity)
            .position(x: x, y: y)
            .onAppear {
                withAnimation(.easeInOut(duration: Double.random(in: 2...4)).repeatForever(autoreverses: true)) {
                    opacity = Double.random(in: 0.7...1.0)
                    scale = CGFloat.random(in: 1.2...1.8)
                }
            }
    }
}

// MARK: - ウィジェット共有データ
struct WidgetBubbleData: Codable {
    let message: String
    let timestamp: Date
    let colorName: String
    let shapeType: String      // ShapeType の case 名
    let tailLeft: Bool?        // 吹き出しテール向き（互換のため optional）
}

struct WidgetSharedPayload: Codable {
    let message: String
    let timestamp: Date
    let colorName: String
    let shapeType: String
    let tailLeft: Bool
    let backgroundTheme: String
    let backgroundRawType: String
    let backgroundCase: String
    let refreshToken: TimeInterval
    let backgroundFile: String
}


struct Bubble: Identifiable, Equatable {
    let id = UUID()
    var position: CGPoint
    var size: CGFloat
    var message: String
    var velocity: CGVector
    var isStar: Bool = false
    var rotation: Angle = .zero
    var rotationSpeed: Double = 0
    var basePosition: CGPoint
    var wobblePhase: Double = Double.random(in: 0...2 * .pi)
    var scaleX: CGFloat = 1.0
    var scaleY: CGFloat = 1.0
    var timestamp: Date = Date()
    var isMine: Bool = false
    var docId: String? = nil
    // ★ 追加：投稿者のユーザーID（通報・ブロック機能用）
    var userId: String? = nil
    // ★ 追加：バブルごとの個別カラー（複数選択からランダム割り当て）
    var bubbleColorType: BubbleColor = .pastelBlue
    // 吹き出しの三角：左向き(true) or 右向き(false)
    var tailLeft: Bool = Bool.random()
    var tags: [String] = []
    var isPrivate: Bool = false
}
// 安定キーを追加
extension Bubble {
    var stableKey: String { docId ?? id.uuidString }
}

private struct CachedMyBubbleEntry: Codable {
    var localId: String
    var docId: String?
    var message: String
    var timestamp: Date
    var tags: [String]
    var isPrivate: Bool
    var userId: String?

    enum CodingKeys: String, CodingKey {
        case localId, docId, message, timestamp, tags, isPrivate, userId
        case privateTags // 旧データ互換用
    }

    init(localId: String, docId: String?, message: String, timestamp: Date, tags: [String], isPrivate: Bool, userId: String?) {
        self.localId = localId
        self.docId = docId
        self.message = message
        self.timestamp = timestamp
        self.tags = tags
        self.isPrivate = isPrivate
        self.userId = userId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        localId = try c.decode(String.self, forKey: .localId)
        docId = try c.decodeIfPresent(String.self, forKey: .docId)
        message = try c.decode(String.self, forKey: .message)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
        let baseTags = (try? c.decode([String].self, forKey: .tags)) ?? []
        let oldPrivateTags = (try? c.decode([String].self, forKey: .privateTags)) ?? []
        tags = Array(Set(baseTags + oldPrivateTags))
        isPrivate = (try? c.decode(Bool.self, forKey: .isPrivate)) ?? false
        userId = try? c.decodeIfPresent(String.self, forKey: .userId)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(localId, forKey: .localId)
        try c.encodeIfPresent(docId, forKey: .docId)
        try c.encode(message, forKey: .message)
        try c.encode(timestamp, forKey: .timestamp)
        try c.encode(tags, forKey: .tags)
        try c.encode(isPrivate, forKey: .isPrivate)
        try c.encodeIfPresent(userId, forKey: .userId)
    }
}

final class TagStore: ObservableObject {
    static let shared = TagStore()

    @Published private(set) var library: [String] = []
    @Published private(set) var bubbleTagsByDocId: [String: [String]] = [:]
    // 各タグの「最終イベント時刻」。追加/再追加/削除のいずれでも更新される。
    @Published private(set) var tagTimestamps: [String: Date] = [:]
    // 削除済みタグのトゥームストーン。tagTimestamps[tag] の時刻が削除時刻を指す。
    @Published private(set) var deletedTags: Set<String> = []
    // 投稿画面でのみ非表示にするタグ。記憶画面側のライブラリには残る（端末ローカル）。
    @Published private(set) var hiddenInPostInput: Set<String> = []

    private let libraryKey = "private_custom_tag_library_v1"
    private let mappingKey = "private_custom_tag_mapping_v1"
    private let timestampsKey = "private_custom_tag_timestamps_v1"
    private let deletedKey = "private_custom_tag_deleted_v1"
    private let hiddenInPostInputKey = "private_custom_tag_hidden_post_input_v1"
    private var authReadyObserver: NSObjectProtocol?

    private init() {
        load()
        authReadyObserver = NotificationCenter.default.addObserver(
            forName: .authReady,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.syncWithCloudIfPossible()
        }
        DispatchQueue.main.async { [weak self] in
            self?.syncWithCloudIfPossible()
        }
    }

    func tags(for docId: String?) -> [String] {
        guard let docId else { return [] }
        return bubbleTagsByDocId[docId] ?? []
    }

    @discardableResult
    func addToLibrary(_ raw: String) -> String? {
        guard let normalized = normalize(raw) else { return nil }
        let now = Date()
        if !library.contains(normalized) {
            library.append(normalized)
        }
        deletedTags.remove(normalized)
        // 同名タグを再度追加したときは投稿画面にも復活させる
        hiddenInPostInput.remove(normalized)
        tagTimestamps[normalized] = now
        persist()
        syncLibraryToCloudIfPossible()
        return normalized
    }

    /// 投稿画面だけで当該タグを非表示にする。ライブラリ本体や他画面には影響しない。
    func hideFromPostInput(_ tag: String) {
        guard let normalized = normalize(tag) else { return }
        if hiddenInPostInput.insert(normalized).inserted {
            persist()
        }
    }

    /// 投稿画面での非表示を解除する（必要になった場合の手動復帰用）。
    func unhideFromPostInput(_ tag: String) {
        guard let normalized = normalize(tag) else { return }
        if hiddenInPostInput.remove(normalized) != nil {
            persist()
        }
    }

    func removeFromLibrary(_ tag: String) {
        let now = Date()
        // ライブラリ本体からは除去しない。
        // 記憶画面のタグ削除 = 「投稿からタグを外す＋メモリ表示から隠す」のみを意味し、
        // 投稿画面のタグ候補 (library) はユーザーが明示的に hideFromPostInput するまで保持する。
        deletedTags.insert(tag)
        tagTimestamps[tag] = now
        // 投稿のプライベートタグマッピングからも除去する
        var affectedDocIds: [String] = []
        for (docId, tags) in bubbleTagsByDocId where tags.contains(tag) {
            let filtered = tags.filter { $0 != tag }
            if filtered.isEmpty {
                bubbleTagsByDocId.removeValue(forKey: docId)
            } else {
                bubbleTagsByDocId[docId] = filtered
            }
            affectedDocIds.append(docId)
        }
        persist()
        syncLibraryToCloudIfPossible()
        for docId in affectedDocIds {
            syncTagsToCloudIfPossible(docId: docId)
        }
        // 投稿本体 (bubbles.tags) からもクラウド・ローカル双方で除去する
        stripTagFromUserBubbles(tag)
        NotificationCenter.default.post(
            name: .bubbleTagRemoved,
            object: nil,
            userInfo: ["tag": tag]
        )
    }

    /// 投稿側で使われているタグのうち、ライブラリに未登録の名前を自動的に library に追加する。
    /// 発生原因:
    ///   - オフライン投稿で bubble だけ先に保存されライブラリ同期が遅延した
    ///   - アカウント連携・マージ時の同期漏れ
    ///   - 古いバージョンのアプリで作成された bubbles.tags
    /// これを放置すると「記憶画面のタグ一覧に出てこないのにバブルにはタグが付く」状態になる。
    ///
    /// - Parameter tagNamesFromBubbles: 現在ロード済みのバブル配列から抽出したタグ名の集合。
    ///   呼び出し側で bubble.tags を全部 flatMap して渡す。
    func reconcileWithBubbleTags(_ tagNamesFromBubbles: Set<String>) {
        guard !tagNamesFromBubbles.isEmpty else { return }

        var added: [String] = []
        let now = Date()

        for raw in tagNamesFromBubbles {
            guard let normalized = normalize(raw) else { continue }
            if library.contains(normalized) { continue }
            // トゥームストーン入りのタグは復活させない（ユーザーが消したものを勝手に戻さない）
            if deletedTags.contains(normalized) { continue }

            library.append(normalized)
            tagTimestamps[normalized] = now
            added.append(normalized)
        }

        guard !added.isEmpty else { return }

        print("🩹 TagStore: reconciled \(added.count) orphan tag(s) into library: \(added)")
        persist()
        syncLibraryToCloudIfPossible()
    }

    private func stripTagFromUserBubbles(_ tag: String) {
        let userId = UserManager.shared.userId
        guard !userId.isEmpty else { return }
        let db = Firestore.firestore()
        db.collection("bubbles")
            .whereField("userId", isEqualTo: userId)
            .whereField("tags", arrayContains: tag)
            .getDocuments { snap, _ in
                guard let docs = snap?.documents, !docs.isEmpty else { return }
                let batch = db.batch()
                for doc in docs {
                    batch.updateData(
                        ["tags": FieldValue.arrayRemove([tag])],
                        forDocument: doc.reference
                    )
                }
                batch.commit { _ in }
            }
    }

    func moveTag(_ tag: String, before target: String) {
        guard tag != target,
              let fromIndex = library.firstIndex(of: tag),
              let targetIndex = library.firstIndex(of: target) else { return }

        var next = library
        let moved = next.remove(at: fromIndex)
        let adjustedTarget = fromIndex < targetIndex ? max(0, targetIndex - 1) : targetIndex
        next.insert(moved, at: adjustedTarget)
        library = next
        persist()
        syncLibraryToCloudIfPossible()
    }

    func setTags(_ tags: [String], for docId: String) {
        let cleaned = dedupe(tags.compactMap(normalize))
        let now = Date()
        if cleaned.isEmpty {
            bubbleTagsByDocId.removeValue(forKey: docId)
        } else {
            bubbleTagsByDocId[docId] = cleaned
            for tag in cleaned {
                if !library.contains(tag) {
                    library.append(tag)
                }
                deletedTags.remove(tag)
                tagTimestamps[tag] = now
            }
        }
        persist()
        syncLibraryToCloudIfPossible()
        syncTagsToCloudIfPossible(docId: docId)
    }

    private func normalize(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(12))
    }

    private func dedupe(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        return tags.filter { seen.insert($0).inserted }
    }

    private func load() {
        let defaults = UserDefaults.standard
        if let library = defaults.array(forKey: libraryKey) as? [String] {
            self.library = library
        }
        if let mapping = defaults.dictionary(forKey: mappingKey) as? [String: [String]] {
            self.bubbleTagsByDocId = mapping
        }
        if let raw = defaults.dictionary(forKey: timestampsKey) as? [String: Double] {
            self.tagTimestamps = raw.mapValues { Date(timeIntervalSince1970: $0) }
        }
        if let deleted = defaults.array(forKey: deletedKey) as? [String] {
            self.deletedTags = Set(deleted)
        }
        if let hidden = defaults.array(forKey: hiddenInPostInputKey) as? [String] {
            self.hiddenInPostInput = Set(hidden)
        }
    }

    private func persist() {
        let defaults = UserDefaults.standard
        defaults.set(library, forKey: libraryKey)
        defaults.set(bubbleTagsByDocId, forKey: mappingKey)
        let tsDict = tagTimestamps.mapValues { $0.timeIntervalSince1970 }
        defaults.set(tsDict, forKey: timestampsKey)
        defaults.set(Array(deletedTags), forKey: deletedKey)
        defaults.set(Array(hiddenInPostInput), forKey: hiddenInPostInputKey)
    }

    private func currentUID() -> String? {
        let uid = UserManager.shared.authUID
        return uid?.isEmpty == false ? uid : nil
    }

    private func syncWithCloudIfPossible() {
        guard let uid = currentUID() else { return }
        let db = Firestore.firestore()
        let libraryRef = db.collection("users").document(uid).collection("private_tag_meta").document("library")
        // ローカル状態のスナップショットをキャプチャしてバックグラウンドコールバック内の競合を避ける
        let localLibrarySnapshot = self.library
        let localTimestampsSnapshot = self.tagTimestamps
        let localDeletedSnapshot = self.deletedTags
        libraryRef.getDocument { [weak self] snap, _ in
            guard let self else { return }
            let data = snap?.data() ?? [:]
            let remoteLibrary = (data["tags"] as? [String]) ?? []
            let remoteTimestamps = Self.decodeTimestamps(data["timestamps"])
            let remoteDeleted = Set((data["deleted"] as? [String]) ?? [])

            let allTags = Set(localLibrarySnapshot)
                .union(remoteLibrary)
                .union(localDeletedSnapshot)
                .union(remoteDeleted)
                .union(localTimestampsSnapshot.keys)
                .union(remoteTimestamps.keys)

            var mergedTimestamps: [String: Date] = [:]
            var mergedDeleted = Set<String>()

            for tag in allTags {
                let localTs = localTimestampsSnapshot[tag]
                let remoteTs = remoteTimestamps[tag]
                let winningIsLocal: Bool
                switch (localTs, remoteTs) {
                case let (l?, r?):
                    winningIsLocal = l >= r
                    mergedTimestamps[tag] = max(l, r)
                case (let l?, nil):
                    winningIsLocal = true
                    mergedTimestamps[tag] = l
                case (nil, let r?):
                    winningIsLocal = false
                    mergedTimestamps[tag] = r
                case (nil, nil):
                    winningIsLocal = true
                }

                let localSaysDeleted = localDeletedSnapshot.contains(tag)
                let remoteSaysDeleted = remoteDeleted.contains(tag)
                let isDeleted: Bool
                if localTs == nil && remoteTs == nil {
                    // タイムスタンプが存在しない旧データは「片側でも削除済みなら削除」として扱う
                    isDeleted = localSaysDeleted || remoteSaysDeleted
                } else if winningIsLocal {
                    isDeleted = localSaysDeleted
                } else {
                    isDeleted = remoteSaysDeleted
                }

                if isDeleted {
                    mergedDeleted.insert(tag)
                }
            }

            // ライブラリはトゥームストーンに関係なくユニオンで保持する。
            // （記憶画面での削除は「投稿から剥がす」意味であり、投稿画面候補からは消さない）
            var mergedLibrary: [String] = []
            var seen = Set<String>()
            for tag in localLibrarySnapshot where seen.insert(tag).inserted {
                mergedLibrary.append(tag)
            }
            for tag in remoteLibrary where seen.insert(tag).inserted {
                mergedLibrary.append(tag)
            }

            DispatchQueue.main.async {
                self.library = mergedLibrary
                self.deletedTags = mergedDeleted
                self.tagTimestamps = mergedTimestamps

                // ライブラリから消えたタグは投稿側からも除去する
                var affected: [String] = []
                for (docId, tags) in self.bubbleTagsByDocId {
                    let filtered = tags.filter { !mergedDeleted.contains($0) }
                    if filtered.count != tags.count {
                        if filtered.isEmpty {
                            self.bubbleTagsByDocId.removeValue(forKey: docId)
                        } else {
                            self.bubbleTagsByDocId[docId] = filtered
                        }
                        affected.append(docId)
                    }
                }

                self.persist()
                self.syncLibraryToCloudIfPossible()
                for docId in affected {
                    self.syncTagsToCloudIfPossible(docId: docId)
                }

                // ライブラリ側の整合を取った後で投稿リンクを反映する
                self.reconcileBubbleLinksWithCloud(uid: uid)
            }
        }
    }

    private func reconcileBubbleLinksWithCloud(uid: String) {
        let deletedSnapshot = self.deletedTags
        let localMapSnapshot = self.bubbleTagsByDocId
        let db = Firestore.firestore()
        db.collection("users").document(uid).collection("private_tag_links").getDocuments { [weak self] snap, _ in
            guard let self, let documents = snap?.documents else { return }
            var mergedMap = localMapSnapshot
            var affected: [String] = []
            for doc in documents {
                let remoteRaw = (doc.data()["tags"] as? [String]) ?? []
                let remoteTags = self.dedupe(remoteRaw.compactMap(self.normalize))
                    .filter { !deletedSnapshot.contains($0) }
                let localTags = mergedMap[doc.documentID] ?? []
                let merged = self.dedupe(localTags + remoteTags)
                    .filter { !deletedSnapshot.contains($0) }
                if merged.isEmpty {
                    let hadLocal = mergedMap.removeValue(forKey: doc.documentID) != nil
                    if hadLocal || !remoteRaw.isEmpty {
                        affected.append(doc.documentID)
                    }
                } else if mergedMap[doc.documentID] != merged {
                    mergedMap[doc.documentID] = merged
                    affected.append(doc.documentID)
                }
            }
            DispatchQueue.main.async {
                self.bubbleTagsByDocId = mergedMap
                self.persist()
                for docId in affected {
                    self.syncTagsToCloudIfPossible(docId: docId)
                }
            }
        }
    }

    private static func decodeTimestamps(_ raw: Any?) -> [String: Date] {
        guard let map = raw as? [String: Any] else { return [:] }
        var result: [String: Date] = [:]
        for (k, v) in map {
            if let ts = v as? Timestamp {
                result[k] = ts.dateValue()
            } else if let d = v as? Date {
                result[k] = d
            } else if let n = v as? TimeInterval {
                result[k] = Date(timeIntervalSince1970: n)
            }
        }
        return result
    }

    private func syncLibraryToCloudIfPossible() {
        guard let uid = currentUID() else { return }
        let db = Firestore.firestore()
        let ref = db.collection("users").document(uid).collection("private_tag_meta").document("library")
        var tsMap: [String: Timestamp] = [:]
        for (tag, date) in tagTimestamps {
            tsMap[tag] = Timestamp(date: date)
        }
        // 全フィールドを上書きする（タイムスタンプやトゥームストーンが Firestore 側に残らないように）
        ref.setData([
            "tags": library,
            "timestamps": tsMap,
            "deleted": Array(deletedTags)
        ])
    }

    private func syncTagsToCloudIfPossible(docId: String) {
        guard let uid = currentUID() else { return }
        let db = Firestore.firestore()
        let ref = db.collection("users").document(uid).collection("private_tag_links").document(docId)
        let tags = bubbleTagsByDocId[docId] ?? []
        if tags.isEmpty {
            ref.delete()
        } else {
            ref.setData(["tags": tags], merge: true)
        }
    }
}

func formattedDate(from date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: L.dateLocaleId)
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = L.dateFormat
    return formatter.string(from: date)
}

func relativeTime(from date: Date) -> String {
    let now = Date()
    let seconds = Int(now.timeIntervalSince(date))
    let minutes = seconds / 60
    let hours = minutes / 60
    if minutes < 1       { return L.justNow }
    if minutes < 10      { return L.aFewMinutesAgo }
    if minutes < 30      { return L.tenMinutesAgo }
    if minutes < 60      { return L.thirtyMinutesAgo }

    if hours < 2         { return L.oneHourAgo }
    if hours < 4         { return L.twoHoursAgo }
    if hours < 8         { return L.fourHoursAgo }
    if hours < 24        { return L.today }

    // 過去
    let calendar = Calendar.current
    let dayDiff = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    if dayDiff <= 1      { return L.yesterday }
    if dayDiff <= 6      { return L.daysAgo(dayDiff) }
    if dayDiff <= 9      { return L.oneWeekAgo }
    return L.overAWeekAgo
}
func formattedDate2(from date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: L.dateLocaleId)
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = L.timeFormat
    return formatter.string(from: date)
}
func formatDay(from date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "dd"
    return formatter.string(from: date)
}
func formatMonth(from date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "MMM"
    formatter.locale = Locale(identifier: "en_US")
    return formatter.string(from: date).uppercased()
}

struct MiniBubble: Identifiable {
    let id = UUID()
    var position: CGPoint
    var size: CGFloat
    var opacity: Double
    var velocity: CGVector
    var isStar: Bool
    var rotation: Angle
    var rotationSpeed: Double
    // ★ 追加：ミニバブルの個別カラー
    var miniColor: BubbleColor = .pastelBlue
}

// MARK: - シェイプ
struct StarShape: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let points = 5
        let outerRadius = min(rect.width, rect.height) / 2
        let innerRadius = outerRadius * 0.5
        let angleIncrement = .pi * 2 / Double(points * 2)
        var path = Path()
        for i in 0..<(points * 2) {
            let radius = i % 2 == 0 ? outerRadius : innerRadius
            let angle = Double(i) * angleIncrement - .pi / 2
            let x = center.x + CGFloat(cos(angle)) * radius
            let y = center.y + CGFloat(sin(angle)) * radius
            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        path.closeSubpath()
        return path
    }
}

struct SnowflakeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        for i in 0..<6 {
            let angle = CGFloat(i) * CGFloat.pi / 3
            let dx = cos(angle) * radius
            let dy = sin(angle) * radius
            path.move(to: center)
            path.addLine(to: CGPoint(x: center.x + dx, y: center.y + dy))
            let branchLength = radius * 0.3
            for branchAngle in [-CGFloat.pi / 8, CGFloat.pi / 8] {
                let bx = cos(angle + branchAngle) * branchLength
                let by = sin(angle + branchAngle) * branchLength
                let midX = center.x + dx * 0.6
                let midY = center.y + dy * 0.6
                path.move(to: CGPoint(x: midX, y: midY))
                path.addLine(to: CGPoint(x: midX + bx, y: midY + by))
            }
        }
        return path
    }
}

struct SpeechBubbleShape: Shape {
    var tailLeft: Bool = true

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let r = min(w, h) * 0.22
        let tailH = h * 0.12
        let bodyBottom = h - tailH
        let tailW = w * 0.20
        let tailCenterX = tailLeft ? w * 0.24 : w * 0.76
        let tailLeftX = max(r + 2, tailCenterX - tailW * 0.5)
        let tailRightX = min(w - r - 2, tailCenterX + tailW * 0.5)
        let tailTip = CGPoint(x: tailCenterX, y: h * 0.98)

        var p = Path()
        p.move(to: CGPoint(x: r, y: 0))
        p.addLine(to: CGPoint(x: w - r, y: 0))
        p.addQuadCurve(to: CGPoint(x: w, y: r), control: CGPoint(x: w, y: 0))
        p.addLine(to: CGPoint(x: w, y: bodyBottom - r))
        p.addQuadCurve(to: CGPoint(x: w - r, y: bodyBottom), control: CGPoint(x: w, y: bodyBottom))
        p.addLine(to: CGPoint(x: tailRightX, y: bodyBottom))
        p.addLine(to: tailTip)
        p.addLine(to: CGPoint(x: tailLeftX, y: bodyBottom))
        p.addLine(to: CGPoint(x: r, y: bodyBottom))
        p.addQuadCurve(to: CGPoint(x: 0, y: bodyBottom - r), control: CGPoint(x: 0, y: bodyBottom))
        p.addLine(to: CGPoint(x: 0, y: r))
        p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: 0, y: 0))
        p.closeSubpath()
        return p
    }
}

struct HeartShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var path = Path()
        // 下端の尖り
        path.move(to: CGPoint(x: w * 0.5, y: h * 0.92))
        // 左下 → 左上カーブ
        path.addCurve(to: CGPoint(x: w * 0.0, y: h * 0.32),
                      control1: CGPoint(x: w * 0.12, y: h * 0.72),
                      control2: CGPoint(x: w * 0.0, y: h * 0.52))
        // 左上 → 上端カーブ（左のふくらみ）
        path.addCurve(to: CGPoint(x: w * 0.5, y: h * 0.22),
                      control1: CGPoint(x: w * 0.0, y: h * 0.08),
                      control2: CGPoint(x: w * 0.35, y: h * 0.08))
        // 上端 → 右上カーブ（右のふくらみ）
        path.addCurve(to: CGPoint(x: w * 1.0, y: h * 0.32),
                      control1: CGPoint(x: w * 0.65, y: h * 0.08),
                      control2: CGPoint(x: w * 1.0, y: h * 0.08))
        // 右上 → 右下 → 下端
        path.addCurve(to: CGPoint(x: w * 0.5, y: h * 0.92),
                      control1: CGPoint(x: w * 1.0, y: h * 0.52),
                      control2: CGPoint(x: w * 0.88, y: h * 0.72))
        path.closeSubpath()
        return path
    }
}

// MARK: - 背景タイプ
enum BackgroundType: String, CaseIterable, Identifiable {
    // --- フリー ---
    case horizon      = "horizon"         // 旧: city   / 鳥居 → 水平線
    case lonePath     = "lone_path"       // 旧: desert / 一本道
    case cafe         = "cafe"            // 旧: beach  / カフェ
    case sunlitLeaves = "sunlit_leaves"   // 旧: forest / 木漏れ日
    case slope        = "slope"           // 坂道
    // --- プレミアム ---
    case lighthouse   = "lighthouse"      // 旧: sunset / 水平線 → 灯台と海
    case balcony      = "balcony"         // 旧: urban  / ベランダ
    case windmillHill = "windmill_hill"   // 旧: stars  / 風車と丘
    case cherryMirror = "cherry_mirror"   // 旧: sakura / 桜と水鏡
    case snowLamp     = "snow_lamp"       // 旧: snowycity / 雪と街灯

    var id: String { rawValue }

    var displayName: String {
        L.backgroundName(self)
    }

    var icon: String {
        switch self {
        case .lighthouse:   return "sun.max"
        case .lonePath:     return "signpost.right"
        case .cafe:         return "cup.and.saucer.fill"
        case .sunlitLeaves: return "leaf"
        case .horizon:      return "house"
        case .slope:        return "mountain.2.fill"
        case .balcony:      return "building.2.fill"
        case .windmillHill: return "wind"
        case .cherryMirror: return "tree.fill"
        case .snowLamp:     return "snow"
        }
    }
}

extension BackgroundType {
    var bgmFileName: String? {
        switch self {
        case .lighthouse:   return "bgm_lighthouse"
        case .lonePath:     return "bgm_lone_path"
        case .cafe:         return "bgm_cafe"
        case .sunlitLeaves: return "bgm_sunlit_leaves"
        case .slope:        return "bgm_slope"
        case .horizon:      return "bgm_horizon"
        case .balcony:      return "bgm_balcony"
        case .windmillHill: return "bgm_windmill_hill"
        case .cherryMirror: return "bgm_cherry_mirror"
        case .snowLamp:     return "bgm_snow_lamp"
        }
    }
}
// MARK: - メッセージ速度
enum MessageSpeed: String, CaseIterable, Identifiable {
    case slow     // 遅い
    case normal   // 普通
    case fast     // 速い
    case instant  // 即時（効果音なし・即表示）

    var id: String { rawValue }

    var label: String {
        switch self {
        case .slow:    return L.speedSlow
        case .normal:  return L.speedNormal
        case .fast:    return L.speedFast
        case .instant: return L.speedInstant
        }
    }

    /// 1文字あたりの遅延（ナノ秒）
    var perCharDelay: UInt64 {
        switch self {
        case .slow:    return 90_000_000   // 0.09s
        case .normal:  return 50_000_000   // 0.05s（従来）
        case .fast:    return 25_000_000   // 0.025s
        case .instant: return 0            // 即時
        }
    }
}
import AVFoundation

import AVFoundation
import Foundation

//
//  SFXManager.swift
//  Short SFX manager with buffer prefetch + player pool
//

import Foundation
import AVFoundation

/// 効果音（SFX）をバッファ先読み＋プレイヤープールで鳴らすマネージャ
/// - 永続化:
///   - `AudioPrefs.sfxVolume` (0...1)
///   - `AudioPrefs.sfxMuted`  (Bool)
/// - 0% 漏れ対策:
///   - ミキサ音量が 0 なら再生自体をスキップ
///   - 0% 設定時に全 PlayerNode を stop/reset して、すでにキューされた短音も遮断
//
//  SFXManager.swift
//

import Foundation
import AVFoundation

/// 効果音（SFX）をバッファ先読み＋プレイヤープールで鳴らすマネージャ
/// - 永続化:
///   - `AudioPrefs.sfxVolume` (0...1)
///   - `AudioPrefs.sfxMuted`  (Bool)
/// - 0% 漏れ対策:
///   - ミキサ音量が 0 なら再生自体をスキップ
///   - 0% 設定時に全 PlayerNode を stop/reset して、すでにキューされた短音も遮断
import Foundation
import AVFoundation

/// 効果音（SFX）をバッファ先読み＋プレイヤープールで鳴らすマネージャ
/// - 永続化:
///   - `AudioPrefs.sfxVolume` (0...1)
///   - `AudioPrefs.sfxMuted`  (Bool)
/// - 0% 漏れ対策:
///   - ミキサ音量が 0 なら再生自体をスキップ
///   - 0% 設定時に全 PlayerNode を stop/reset して、すでにキューされた短音も遮断
import Foundation
import AVFoundation

/// 効果音（SFX）をバッファ先読み＋プレイヤープールで鳴らすマネージャ
/// - 永続化:
///   - `AudioPrefs.sfxVolume` (0...1)
///   - `AudioPrefs.sfxMuted`  (Bool)
/// - 0% 漏れ対策:
///   - ミキサ音量が 0 なら再生自体をスキップ
///   - 0% 設定時に全 PlayerNode を stop/reset して、すでにキューされた短音も遮断
final class SFXManager {
    private let outputCeiling: Float = 0.8
    private let volumeCurveExponent: Float = 1.3

    // MARK: - Singleton
    static let shared = SFXManager()

    // MARK: - Audio graph
    private let engine = AVAudioEngine()
    private let mainMixer = AVAudioMixerNode()

    // soundName -> 同時再生用プール
    private var players: [String: [AVAudioPlayerNode]] = [:]
    private var playIndex: [String: Int] = [:]
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var didWarmUp = false
    // 再生対象のファイル名（拡張子は共通 ext）
    private let sfxNames = [
        "ぱっ",
        "menu_click",
        "speech_tick",
        "menu_close",
        "send_message",
        "menu_click2",
        "menu_click3"      // ★ 新規追加
    ]
    private let ext = "wav"

    // 低/高 キー（プリレンダー後の別バッファとして保持）
    private let lowKey  = "speech_tick_low"
    private let highKey = "speech_tick_high"

    // 0% 漏れ防止のための閾値
    private let epsilon: Float = 0.0001

    // MARK: - 状態（永続化と同期）
    private(set) var isMuted: Bool = false

    /// UI の目標音量（ミュート中はミキサへ反映しない）
    var volume: Float = 0.8 {
        didSet {
            AudioPrefs.sfxVolume = volume
            applyOutputVolume(ramped: true)
        }
    }

    // MARK: - Init
    private init() {
        // 既定値登録→保存値反映
        AudioPrefs.registerDefaults()
        self.volume = AudioPrefs.sfxVolume
        self.isMuted = AudioPrefs.sfxMuted

        // Graph 構築
        engine.attach(mainMixer)
        engine.connect(mainMixer, to: engine.mainMixerNode, format: nil)
        applyOutputVolume(ramped: false)

        // セッション
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        // 安定化: IO バッファをやや長めに（必要に応じて微調整）
        try? session.setPreferredIOBufferDuration(0.023) // 23ms 目安
        try? session.setActive(true)

        // 割り込み・構成変更
        NotificationCenter.default.addObserver(self, selector: #selector(handleInterruption(_:)),
                                               name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleEngineConfigChange),
                                               name: .AVAudioEngineConfigurationChange, object: engine)
        // 既存: interruption / engine config change に加えて……
        NotificationCenter.default.addObserver(self, selector: #selector(handleMediaServicesReset(_:)),
                                               name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleRouteChange(_:)),
                                               name: AVAudioSession.routeChangeNotification, object: nil)

        // フォアグラウンド復帰での再アクティブ化
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.ensureReady()
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.ensureReady()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Public: 準備

    /// 初回呼び出しでエンジン起動・SFXの先読みなどを行う（何度呼んでも安全）
    func prime() {
        if engine.isRunning { return }

        // 1) バッファ読み込み & プレイヤープール再作成
        players.removeAll()
        playIndex.removeAll()
        buffers.removeAll()

        for name in sfxNames {
            guard let url = Bundle.main.url(forResource: name, withExtension: ext) else {
                print("SFX file missing:", name, ext); continue
            }
            do {
                let file = try AVAudioFile(forReading: url)
                guard let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                 frameCapacity: AVAudioFrameCount(file.length)) else { continue }
                try file.read(into: buf)
                buf.frameLength = AVAudioFrameCount(file.length)
                buffers[name] = buf

                let poolSize = (name == "speech_tick" || name == "menu_click2" || name == "menu_click3") ? 6 : 1
                var pool: [AVAudioPlayerNode] = []
                for _ in 0..<poolSize {
                    let p = AVAudioPlayerNode()
                    engine.attach(p)
                    engine.connect(p, to: mainMixer, format: buf.format)
                    pool.append(p)
                }
                players[name] = pool
                playIndex[name] = 0
            } catch {
                print("SFX preload error (\(name)):", error)
            }
        }

        // 2) speech_tick の低/高をオフラインでプリレンダー
        if let src = buffers["speech_tick"] {
            if let low = pitchRenderedBuffer(from: src, semitones: -6) {
                buffers[lowKey] = low
                var pool: [AVAudioPlayerNode] = []
                for _ in 0..<6 {
                    let p = AVAudioPlayerNode()
                    engine.attach(p)
                    engine.connect(p, to: mainMixer, format: low.format)
                    pool.append(p)
                }
                players[lowKey] = pool
                playIndex[lowKey] = 0
            }
            if let high = pitchRenderedBuffer(from: src, semitones: 0) {
                buffers[highKey] = high
                var pool: [AVAudioPlayerNode] = []
                for _ in 0..<6 {
                    let p = AVAudioPlayerNode()
                    engine.attach(p)
                    engine.connect(p, to: mainMixer, format: high.format)
                    pool.append(p)
                }
                players[highKey] = pool
                playIndex[highKey] = 0
            }
        }

        // 3) エンジン起動
        engine.prepare()
        do { try engine.start() } catch { print("AVAudioEngine start error:", error) }

        // 4) 初回だけフェードイン／以降は即可聴
        if !didWarmUp {
            didWarmUp = true
            warmUpAndFadeIn() // ← 初回のみ
        } else {
            // 復帰・再構築時はフェードなしで即可聴に
            mainMixer.outputVolume = outputVolumeValue()

            // ノード起床 & ごく短いサイレントで I/O をウォーム
            for pool in players.values {
                for p in pool where !p.isPlaying { p.play() }
            }
            if let any = buffers.values.first,
               let silent = makeSilentBuffer(format: any.format, frames: 256) {
                for pool in players.values { pool.first?.scheduleBuffer(silent, at: nil) }
            }
        }
    }

    // MARK: - Public: ミュート/音量

    /// ミュート切替（保存されます）
    func setMuted(_ muted: Bool) {
        guard muted != isMuted else { return }
        isMuted = muted
        AudioPrefs.sfxMuted = muted
        applyOutputVolume(ramped: true)
    }

    /// 音量を設定（0...1）。保存されます
    func setVolume(_ vol: Float) {
        volume = max(0, min(1, vol))
        // volume の didSet 内で保存＆反映済み
    }

    // MARK: - Public: 再生 API

    func playPop()              { play("ぱっ") }
    func playMenuClick()        { play("menu_click") }
    func playMenuClick2()       { play("menu_click2") }
    func playMenuClick3() { play("menu_click3") }
    func playSpeechTick()       { play("speech_tick") }     // 通常版
    func playSpeechTickLow()    { play(lowKey) }            // 低音版（プリレンダー）
    func playSpeechTickHigh()   { play(highKey) }           // 高音版（=通常と同高をプリレンダー）
    func playMenuClose()        { play("menu_close") }
    func sendMessage()          { play("send_message") }

    /// タイプライタ用ヘルパ（UI の MessageTone と連携）
    func playTypewriterTick(tone: MessageTone) {
        switch tone {
        case .low:  playSpeechTickLow()
        case .high: playSpeechTickHigh()
        }
    }

    // MARK: - Core play

    private func play(_ name: String) {
        if isMuted { return }

        guard let buf = buffers[name], let pool = players[name], !pool.isEmpty else {
            print("SFX not ready:", name); return
        }

        // ラウンドロビン
        let idx = (playIndex[name] ?? 0) % pool.count
        let player = pool[idx]
        playIndex[name] = (idx + 1) % pool.count

        if !player.isPlaying { player.play() }

        // 個別音量
        // 個別音量
        switch name {
        case "speech_tick", "speech_tick_low", "speech_tick_high":
            player.volume = 0.25
        case "menu_close", "menu_click2":
            player.volume = 0.7
        case "menu_click3":                // ★ 新規
            player.volume = 0.8             // ← 好きな値に調整
        case "ぱっ":                        // つぶやきバブル：デフォ0.8 → さらに+50%（1.2 は 1.0 にクリップされるため実効値 1.0）
            player.volume = 1.0
        default:
            player.volume = 1.0
        }

        player.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
    }

    // MARK: - Offline pitch rendering

    /// 指定バッファを「半音指定」でピッチ処理して新しい PCM バッファを返す（オフライン）
    /// - 方式: 一時エンジンを manual rendering で起動し、player->timePitch->mixer->output をレンダ
    // 置き換え版：SDK差を吸収するため success 以外は既定処理にまとめる
    private func pitchRenderedBuffer(from src: AVAudioPCMBuffer, semitones: Float) -> AVAudioPCMBuffer? {
        let outFormat = src.format
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: src.frameLength) else { return nil }

        let tempEngine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let tp = AVAudioUnitTimePitch()
        tp.pitch = semitones * 100.0
        tp.rate  = 1.0
        let mixer = AVAudioMixerNode()

        tempEngine.attach(player)
        tempEngine.attach(tp)
        tempEngine.attach(mixer)

        tempEngine.connect(player, to: tp, format: src.format)
        tempEngine.connect(tp, to: mixer, format: src.format)
        tempEngine.connect(mixer, to: tempEngine.mainMixerNode, format: src.format)

        do {
            try tempEngine.enableManualRenderingMode(.offline, format: src.format, maximumFrameCount: 4096)
            try tempEngine.start()
        } catch {
            print("Manual rendering setup error:", error)
            return nil
        }

        player.scheduleBuffer(src, at: nil, options: .interrupts, completionHandler: nil)
        player.play()

        guard let renderBuf = AVAudioPCMBuffer(pcmFormat: tempEngine.manualRenderingFormat,
                                               frameCapacity: tempEngine.manualRenderingMaximumFrameCount)
        else { tempEngine.stop(); return nil }

        var framesRemaining = AVAudioFrameCount(src.frameLength)
        var writePos: AVAudioFrameCount = 0

        while framesRemaining > 0 {
            let framesToRender = min(renderBuf.frameCapacity, framesRemaining)
            do {
                let status = try tempEngine.renderOffline(framesToRender, to: renderBuf)

                if status == .success {
                    // renderBuf.frameLength はエンジン側で設定される（= framesToRender 相当）
                    guard let srcPtrs = renderBuf.floatChannelData,
                          let dstPtrs = out.floatChannelData else { break }
                    let channels = Int(out.format.channelCount)
                    let frames = Int(renderBuf.frameLength)

                    // 書き込み範囲が溢れないように上限をクリップ
                    let writable = min(frames, Int(out.frameCapacity - writePos))

                    for c in 0..<channels {
                        let srcP = srcPtrs[c]
                        let dstP = dstPtrs[c] + Int(writePos)
                        dstP.assign(from: srcP, count: writable)
                    }
                    writePos += AVAudioFrameCount(writable)
                    framesRemaining = (framesRemaining > AVAudioFrameCount(writable)) ? (framesRemaining - AVAudioFrameCount(writable)) : 0
                } else {
                    // 互換性のため：success 以外は「次ループで再試行」
                    // 入力が尽きた/コンテキスト不可等は最終的に抜ける
                    if !player.isPlaying {
                        // 入力がもう来ない場合は終了
                        break
                    }
                    continue
                }
            } catch {
                print("renderOffline error:", error)
                break
            }
        }

        out.frameLength = writePos
        tempEngine.stop()
        return out
    }

    // MARK: - Helpers

    /// ミキサへ反映する実効音量（ミュート時は 0）
    private func outputVolumeValue() -> Float {
        guard !isMuted else { return 0.0 }
        let curved = pow(max(0, min(1, volume)), volumeCurveExponent)
        return curved * outputCeiling
    }

    /// 実効音量をミキサに反映。0% のときはスケジュール破棄も行う
    private func applyOutputVolume(ramped: Bool) {
        let v = outputVolumeValue()
        if v <= epsilon {
            rampMixerVolume(to: 0.0, duration: ramped ? 0.08 : 0.0)
            stopAndResetAllPlayers()
        } else {
            if ramped { rampMixerVolume(to: v, duration: 0.10) }
            else { mainMixer.outputVolume = v }
        }
    }

    /// 起動/再起動直後のウォームアップ＋フェードイン（全体）
    private func warmUpAndFadeIn() {
        let targetVol = outputVolumeValue()
        mainMixer.outputVolume = 0

        // 無音バッファ（やや長め）を用意
        if let anyBuf = buffers.values.first,
           let silent = makeSilentBuffer(format: anyBuf.format, frames: 1024) {
            for pool in players.values {
                for p in pool {
                    p.volume = 1.0
                    p.play()
                    // 2回程度流して十分にウォーム
                    p.scheduleBuffer(silent, at: nil, options: [], completionHandler: nil)
                    p.scheduleBuffer(silent, at: nil, options: [], completionHandler: nil)
                }
            }
        }

        // 少し待ってから滑らかにフェードイン
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.rampMixerVolume(to: targetVol, duration: 0.12)
        }
    }

    /// ミキサー音量の段階的変更（クリック抑制）
    private func rampMixerVolume(to target: Float, duration: TimeInterval, steps: Int = 8) {
        let start = mainMixer.outputVolume
        guard duration > 0, steps > 0 else { mainMixer.outputVolume = target; return }
        let stepTime = duration / Double(steps)
        for i in 1...steps {
            let t = Float(i) / Float(steps)
            let v = start + (target - start) * t
            DispatchQueue.main.asyncAfter(deadline: .now() + stepTime * Double(i)) { [weak self] in
                self?.mainMixer.outputVolume = v
            }
        }
    }

    private func stopAndResetAllPlayers() {
        for pool in players.values {
            for p in pool {
                p.stop()
                p.reset()
            }
        }
    }

    private func makeSilentBuffer(format: AVAudioFormat, frames: AVAudioFrameCount = 256) -> AVAudioPCMBuffer? {
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        b.frameLength = frames // 0 初期化＝無音
        return b
    }

    // MARK: - Notifications

    /// エンジン構成変更（ルート変更/出力切替など）
    @objc private func handleEngineConfigChange() {
        // 可能なら継続。止まっていたら再起動＋ウォーム
        if !engine.isRunning {
            do { try engine.start() } catch { print("Engine restart (config change) failed:", error) }
            applyOutputVolume(ramped: false)
            warmUpAndFadeIn()
        }
    }

    /// 割り込み
    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        switch type {
        case .began:
            // 何もしない（AVAudioEngine は生きている想定）
            break
        case .ended:
            // 再アクティブ化後、必要なら再起動＋ウォーム
            if !engine.isRunning {
                do { try engine.start() } catch { print("Engine restart failed:", error) }
            }
            applyOutputVolume(ramped: false)
            warmUpAndFadeIn()
        @unknown default:
            break
        }
    }
}
import AVFAudio
import UIKit

extension SFXManager {
    /// フォアグラウンド復帰/音声ルート変化後に「今すぐ鳴る」状態を必ず作る
    func ensureReady() {
        // 1) セッションを再アクティブ化（復帰直後の無音化を防止）
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true, options: [.notifyOthersOnDeactivation])

        // 2) グラフが壊れていたら再構築
        if !engine.isRunning || buffers.isEmpty || players.values.flatMap({ $0 }).isEmpty {
            rebuildGraph()
        } else {
            // エンジンが止まっていたら再起動
            if !engine.isRunning {
                do { try engine.start() } catch {
                    rebuildGraph()
                }
            }
        }

        // 3) 復帰直後は「即」可聴に（フェードしない）
        mainMixer.outputVolume = outputVolumeValue()

        // 4) プレイヤーを起こしてレイテンシをならす
        //    （バッファは prime() 済みなので play() だけでOK）
        for pool in players.values {
            for p in pool {
                if !p.isPlaying { p.play() }
            }
        }

        // 5) ほんの短い無音でI/Oをウォームアップ（初タップ取りこぼし防止）
        if let anyBuf = buffers.values.first, let silent = makeSilentBuffer(format: anyBuf.format, frames: 256) {
            for pool in players.values {
                pool.first?.scheduleBuffer(silent, at: nil, options: [], completionHandler: nil)
            }
        }
    }

    /// エンジン・ノード・接続・バッファを作り直す
    private func rebuildGraph() {
        engine.stop()

        // 既存ノードをデタッチ
        for pool in players.values {
            for p in pool {
                engine.detach(p)
            }
        }
        engine.detach(mainMixer)

        players.removeAll()
        playIndex.removeAll()
        buffers.removeAll()

        // メインミキサ再接続
        engine.attach(mainMixer)
        engine.connect(mainMixer, to: engine.mainMixerNode, format: nil)

        // バッファ/プレイヤープール再生成＋エンジン起動は prime() に任せる
        prime()
        // prime() 内でも start しているが、保険でもう一度。
        if !engine.isRunning {
            try? engine.start()
        }
        mainMixer.outputVolume = outputVolumeValue()
    }

    // Media Services がリセットされた時は完全再構築
    @objc fileprivate func handleMediaServicesReset(_ note: Notification) {
        rebuildGraph()
    }

    // ルート変更（イヤホン抜け等）後も即時復旧
    @objc fileprivate func handleRouteChange(_ note: Notification) {
        ensureReady()
    }
}
// どこか共通の場所（MessageSpeed の近くなど）に追加・置き換え
enum MessageTone: String, CaseIterable, Identifiable {
    case low, high
    var id: Self { self }
    var label: String {
        switch self {
        case .low:  return L.toneLow
        case .high: return L.toneHigh
        }
    }
}

// DefaultsKey にキーを追加
extension DefaultsKey {
    static let messageTone = "messageTone"
}

// MARK: - BGM
import AVFoundation

import AVFoundation
import Foundation

/// BGM の再生・フェード・ミュート管理
/// 依存:
/// - `AudioPrefs.bgmVolume: Float` / `AudioPrefs.bgmMuted: Bool`
/// - `BackgroundType.bgmFileName: String?` （拡張子無しのファイル名）
final class BGMManager {
    private let outputCeiling: Float = 0.8
    private let volumeCurveExponent: Float = 1.3

    // MARK: - Singleton
    static let shared = BGMManager()

    // MARK: - AVAudioPlayer 管理
    private var currentPlayer: AVAudioPlayer?
    private var nextPlayer: AVAudioPlayer?
    private var fadeTimer: Timer?
    private var currentFileKey: String?
    private var lastBackground: BackgroundType?

    // MARK: - 状態
    private(set) var isMuted: Bool = false

    /// ユーザーが指定した目標音量（0...1）
    /// ミュート中はプレイヤーに反映されません
    var volume: Float = 0.8 {
        didSet {
            AudioPrefs.bgmVolume = volume
            guard !isMuted else { return }
            currentPlayer?.volume = effectiveVolume
        }
    }

    private var effectiveVolume: Float {
        pow(max(0, min(1, volume)), volumeCurveExponent) * outputCeiling
    }

    // 再生する音源の拡張子（バンドル内）
    private let fileExtension = "mp3"

    // MARK: - Init
    private init() {
        // 既定値登録→保存値読み込み
        AudioPrefs.registerDefaults()
        self.volume  = AudioPrefs.bgmVolume
        self.isMuted = AudioPrefs.bgmMuted

        // セッション設定（他アプリの音と共存）
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? session.setActive(true)

        // ルート変更/割り込み（任意：安全側）
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(handleRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification, object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        fadeTimer?.invalidate()
    }

    // MARK: - Public API

    /// 背景タイプに紐づく BGM を再生。`background.bgmFileName == nil` なら停止。
    // BGMManager 内： play(for:) を差し替え
    func play(for background: BackgroundType, fadeDuration: TimeInterval = 0.8) {
        lastBackground = background
        guard let base = background.bgmFileName else {
            stop(fadeOut: true, duration: fadeDuration)
            return
        }

        // ▼ 夜判定：20:10〜翌05:00 を夜扱い
        let now = Date()
        let cal = Calendar(identifier: .gregorian)
        let h = cal.component(.hour, from: now)
        let m = cal.component(.minute, from: now)
        // 18:00以降 or 翌05:00未満を夜とする
        let isNight: Bool = (h > 19) || (h == 19 && m >= 0) || (h < 5)

        // ▼ 夜用の "_night" 付きを優先（存在しなければ通常へフォールバック）
        let nightCandidate = base + "_night"
        let chosen = (isNight && Bundle.main.url(forResource: nightCandidate, withExtension: fileExtension) != nil)
            ? nightCandidate
            : base

        // すでに同じ曲を再生中なら何もしない
        if currentFileKey == chosen, currentPlayer?.isPlaying == true { return }

        play(fileName: chosen, fadeDuration: fadeDuration)
    }

    /// ファイル名（拡張子なし）指定で再生
    func play(fileName: String, fadeDuration: TimeInterval = 0.8) {
        // ミュートなら「プレイヤーを作らず」静かに状態だけ更新
        guard !isMuted else {
            currentFileKey = fileName
            currentPlayer?.pause()
            currentPlayer?.volume = 0
            return
        }

        // すでに同じ曲を再生中なら何もしない
        if currentFileKey == fileName, currentPlayer?.isPlaying == true { return }

        // URL 取得
        guard let url = Bundle.main.url(forResource: fileName, withExtension: fileExtension) else {
            print("BGM file not found:", fileName, fileExtension)
            return
        }

        // 次のプレイヤー作成→クロスフェード
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.prepareToPlay()
            player.volume = 0
            player.play()

            // 旧 next を破棄
            nextPlayer?.stop()
            nextPlayer = player

            crossfade(to: player, duration: fadeDuration)
            currentFileKey = fileName
        } catch {
            print("BGM create error:", error)
        }
    }

    /// 明示的に停止
    func stop(fadeOut: Bool = true, duration: TimeInterval = 0.6) {
        fadeTimer?.invalidate()

        guard fadeOut, let cur = currentPlayer, cur.isPlaying else {
            currentPlayer?.stop(); currentPlayer = nil
            nextPlayer?.stop();     nextPlayer = nil
            currentFileKey = nil
            return
        }

        fade(from: cur.volume, to: 0, duration: duration) { [weak self] in
            self?.currentPlayer?.stop()
            self?.currentPlayer = nil
            self?.currentFileKey = nil
        }
    }

    /// ミュート切替（保存されます）
    func setMuted(_ muted: Bool, fadeDuration: TimeInterval = 0.25) {
        guard muted != isMuted else { return }
        isMuted = muted
        AudioPrefs.bgmMuted = muted

        fadeTimer?.invalidate()

        if muted {
            // フェードアウトして一時停止
            if let p = currentPlayer, p.isPlaying {
                fade(from: p.volume, to: 0, duration: max(0.05, fadeDuration)) { [weak self] in
                    self?.currentPlayer?.pause()
                }
            }
        } else {
            // 既存プレイヤーがあればフェードイン。なければ最後の背景で再生再開
            if let p = currentPlayer {
                if !p.isPlaying { p.play() }
                p.volume = 0
                fade(from: 0, to: effectiveVolume, duration: fadeDuration, completion: nil)
            } else if let last = lastBackground {
                // サクッと復帰
                play(for: last, fadeDuration: max(0.15, fadeDuration))
            } else if let key = currentFileKey {
                play(fileName: key, fadeDuration: max(0.15, fadeDuration))
            }
        }
    }

    // MARK: - 内部処理（フェード）

    private func crossfade(to newPlayer: AVAudioPlayer, duration: TimeInterval) {
        fadeTimer?.invalidate()

        let steps = max(8, Int(duration * 30)) // 約30fps相当
        let interval = duration / Double(steps)
        var i = 0

        let oldStart = currentPlayer?.volume ?? 0
        newPlayer.volume = 0

        // 現在のプレイヤーは保持（段階的に下げる）
        let oldPlayer = currentPlayer

        fadeTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] t in
            guard let self = self else { t.invalidate(); return }
            i += 1
            let progress = min(1.0, Double(i) / Double(steps))

            // 新プレイヤーを音量 up（ミュート中なら 0 のまま）
            newPlayer.volume = self.isMuted ? 0 : Float(progress) * self.effectiveVolume

            // 旧プレイヤーは down
            oldPlayer?.volume = oldStart * Float(1.0 - progress)

            if progress >= 1.0 {
                t.invalidate()
                // 旧を止めて置換
                oldPlayer?.stop()
                self.currentPlayer = newPlayer
                self.nextPlayer = nil
            }
        }
    }

    private func fade(from: Float, to: Float, duration: TimeInterval, completion: (() -> Void)?) {
        fadeTimer?.invalidate()
        let steps = max(8, Int(duration * 30))
        let interval = duration / Double(steps)
        var i = 0

        fadeTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] t in
            guard let self = self, let p = self.currentPlayer else { t.invalidate(); completion?(); return }
            i += 1
            let progress = min(1.0, Double(i) / Double(steps))
            let v = from + (to - from) * Float(progress)
            p.volume = self.isMuted ? 0 : v
            if progress >= 1.0 {
                t.invalidate()
                completion?()
            }
        }
    }

    // MARK: - AVAudioSession Notifications

    @objc private func handleInterruption(_ note: Notification) {
        guard let info = note.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        switch type {
        case .began:
            // 中断時は一時停止（状態は保持）
            currentPlayer?.pause()
        case .ended:
            // ほかのオーディオ優先の終了後に復帰（ミュートでなければ）
            let wasMuted = isMuted
            if !wasMuted {
                if let p = currentPlayer {
                    p.play()
                    p.volume = 0
                    fade(from: 0, to: effectiveVolume, duration: 0.25, completion: nil)
                } else if let last = lastBackground {
                    play(for: last, fadeDuration: 0.25)
                }
            }
        @unknown default:
            break
        }
    }

    @objc private func handleRouteChange(_ note: Notification) {
        // ルート変更時も「必要なら」軽く復帰（任意）
        guard !isMuted else { return }
        if let p = currentPlayer, !p.isPlaying {
            p.play()
        }
    }
}
// BGMManager.swift の末尾どこでもOK
extension BGMManager {
    /// 直前の背景テーマで「いまの時刻」に合う曲へ切り替え（同曲なら何もしない）
    func refreshByTime(fade: TimeInterval = 0.6) {
        if let last = lastBackground { play(for: last, fadeDuration: fade) }
    }
}

enum ThemeAccent: String, CaseIterable, Identifiable {
    case pastelBlue
    case pastelPink
    case pastelPurple
    case pastelGreen
    case pastelOrange
    case pastelYellow
    case pastelRed
    case pastelMint
    case pastelTeal
    case pastelGray
    case pastelBeige
    case pastelNavy
    case pastelCoral
    case pastelOlive
    case black

    var id: String { rawValue }

    var displayName: String {
        bubbleColor.displayName
    }

    var color: Color {
        bubbleColor.color
    }

    private var bubbleColor: BubbleColor {
        switch self {
        case .pastelBlue: return .pastelBlue
        case .pastelPink: return .pastelPink
        case .pastelPurple: return .pastelPurple
        case .pastelGreen: return .pastelGreen
        case .pastelOrange: return .pastelOrange
        case .pastelYellow: return .pastelYellow
        case .pastelRed: return .pastelRed
        case .pastelMint: return .pastelMint
        case .pastelTeal: return .pastelTeal
        case .pastelGray: return .pastelGray
        case .pastelBeige: return .pastelBeige
        case .pastelNavy: return .pastelNavy
        case .pastelCoral: return .pastelCoral
        case .pastelOlive: return .pastelOlive
        case .black: return .black
        }
    }

    static var current: ThemeAccent {
        return .black
    }
}
// MARK: - バブル形
enum ShapeType: String, CaseIterable, Identifiable {
    case glossyBubble = "バブル"
    case simpleBubble = "丸型" // ← 元コードのまま
    case speechBubble = "吹き出し"
    case heart = "ハート"
    case star = "星型"
    case snowflake = "雪の結晶"
    var id: String { rawValue }
    var displayName: String {
        L.shapeName(self)
    }
    var icon: String {
        switch self {
        case .glossyBubble: return "circle"
        case .simpleBubble: return "circlebadge"
        case .speechBubble: return "ellipsis.bubble"
        case .heart:        return "heart.fill"
        case .star: return "star"
        case .snowflake: return "snowflake"
        }
    }
}

// MARK: - 色
enum BubbleColor: String, CaseIterable, Identifiable {
    case pastelBlue    = "スカイブルー"
    case pastelPink    = "ピンク"
    case pastelPurple  = "ラベンダー"
    case pastelGreen   = "ミント"
    case pastelOrange  = "ピーチ"
    case pastelYellow  = "レモン"

    case pastelRed     = "チェリー"
    case pastelMint    = "ターコイズ"
    case pastelTeal    = "エメラルド"
    case pastelGray    = "グレー"
    case pastelBeige   = "ベージュ"
    case pastelNavy    = "ネイビー"

    // ★追加2色（計14色）
    case pastelCoral   = "コーラル"
    case pastelOlive   = "オリーブ"

    // ★最後にブラック・ホワイト（含めて16色）
    case black         = "ブラック"
    case white         = "ホワイト"

    var id: String { rawValue }

    var displayName: String {
        L.bubbleColorName(self)
    }

    var color: Color {
        let base: Color = {
            switch self {
            case .pastelBlue:   return Color(red: 0.64, green: 0.84, blue: 0.97)
            case .pastelPink:   return Color(red: 1.00, green: 0.76, blue: 0.84)
            case .pastelPurple: return Color(red: 0.78, green: 0.71, blue: 0.97)
            case .pastelGreen:  return Color(red: 0.71, green: 0.97, blue: 0.79)
            case .pastelOrange: return Color(red: 1.00, green: 0.82, blue: 0.64)
            case .pastelYellow: return Color(red: 1.00, green: 0.93, blue: 0.62)

            case .pastelRed:    return Color(red: 1.00, green: 0.64, blue: 0.64)
            case .pastelMint:   return Color(red: 0.60, green: 0.97, blue: 0.90)
            case .pastelTeal:   return Color(red: 0.64, green: 0.92, blue: 0.80)
            case .pastelGray:   return Color(red: 0.82, green: 0.84, blue: 0.90)
            case .pastelBeige:  return Color(red: 0.97, green: 0.89, blue: 0.74)
            case .pastelNavy:   return Color(red: 0.64, green: 0.71, blue: 0.97)

            case .pastelCoral:  return Color(red: 1.00, green: 0.70, blue: 0.64)
            case .pastelOlive:  return Color(red: 0.78, green: 0.86, blue: 0.54)

            case .black:        return Color.black
            case .white:        return Color.white
            }
        }()

        switch self {
        case .black, .white:
            return base
        default:
            return boostedSaturation(base, amount: 1.32, brightnessLift: 0.04)
        }
    }

    private func boostedSaturation(_ color: Color, amount: CGFloat, brightnessLift: CGFloat) -> Color {
        let ui = UIColor(color)
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard ui.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return color }
        let ns = min(max(s * amount, 0), 1)
        let nb = min(max(b + brightnessLift, 0), 1)
        return Color(hue: Double(h), saturation: Double(ns), brightness: Double(nb), opacity: Double(a))
    }

    /// 選択されたカラーセットからランダムに1色を返す
    static func randomFrom(_ colors: Set<BubbleColor>) -> BubbleColor {
        guard !colors.isEmpty else { return .pastelBlue }
        return Array(colors).randomElement() ?? .pastelBlue
    }

    /// カラーセットを保存用文字列に変換
    static func encode(_ colors: Set<BubbleColor>) -> String {
        colors.map(\.rawValue).joined(separator: ",")
    }

    /// 保存用文字列からカラーセットを復元
    static func decode(_ string: String) -> Set<BubbleColor> {
        guard !string.isEmpty else { return [.pastelBlue] }
        let colors = string.split(separator: ",").compactMap { raw in
            BubbleColor(rawValue: String(raw))
        }
        return colors.isEmpty ? [.pastelBlue] : Set(colors)
    }
}
// ===== Typography Tokens =====
import SwiftUI

extension Font {
    // A: クラシックRPG寄り
    static func rpgTitle(_ size: CGFloat) -> Font {
        .custom("ShipporiMincho-Regular", size: size, relativeTo: .title3)
    }
    static func diaryBody(_ size: CGFloat) -> Font {
        .custom("ZenMaruGothic-Regular", size: size, relativeTo: .body)
    }
    static func diaryBodyEmph(_ size: CGFloat) -> Font {
        .custom("ZenMaruGothic-Medium", size: size, relativeTo: .body)
    }

    // B: 8bitレトロ寄り
    static func pixelTitle(_ size: CGFloat) -> Font {
        .custom("DotGothic16-Regular", size: size, relativeTo: .title3)
    }
    static func roundedUI(_ size: CGFloat) -> Font {
        .custom("ZenMaruGothic-Regular", size: size, relativeTo: .body)
    }

    // C: 日記寄り
    static func brushTitle(_ size: CGFloat) -> Font {
        .custom("YujiSyuku-Regular", size: size, relativeTo: .title3)
    }
    static func paperBody(_ size: CGFloat) -> Font {
        .custom("KiwiMaru-Regular", size: size, relativeTo: .body)
    }
}

extension View {
    func rpgKerningTitle() -> some View { kerning(0.6) }      // 明朝は少し広め
    func diaryKerningBody() -> some View { kerning(0.0) }     // 本文は詰めない
    func monoDigits() -> some View { fontWidth(.expanded).monospacedDigit() }
}
// ===== RPG Window Style =====
// ===== RPG Window Style =====
private struct RPGWindow<Content: View, Trailing: View>: View {
    let title: String
    let headerHeight: CGFloat
    let showOuterBorder: Bool
    let animateHeaderLine: Bool
    let contentScrimOpacity: Double
    let inkColor: Color
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content

    init(
        title: String,
        headerHeight: CGFloat = 44, // ← 固定高さでブレをなくす
        showOuterBorder: Bool = false,
        animateHeaderLine: Bool = true,
        contentScrimOpacity: Double = 0.05,
        inkColor: Color = .white,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.headerHeight = headerHeight
        self.showOuterBorder = showOuterBorder
        self.animateHeaderLine = animateHeaderLine
        self.contentScrimOpacity = contentScrimOpacity
        self.inkColor = inkColor
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(spacing: 0) {
            // タイトルバー（高さ固定）
            // タイトルバー
            // タイトルバー
            HStack(spacing: 8) {


                // タイトルの見た目（RPG × 日記 っぽく）
                Text(title)
                    .font(.rpgTitle(13))
                    .rpgKerningTitle()
                    .foregroundStyle(inkColor)

                Spacer()

                HStack(spacing: 10) { trailing() }
            }
            .padding(.horizontal, 12)
            .frame(height: headerHeight, alignment: .center)
            .contentShape(Rectangle())
            .onTapGesture { }
            .background(Color.clear)
            .overlay(
                HeaderBottomRunningLine(animate: animateHeaderLine, inkColor: inkColor),
                alignment: .bottom
            )

            // コンテンツ（余白ゼロで包む→ブレの種を減らす）
            VStack(spacing: 0) {
                content()
            }
            .background(
                Rectangle()
                    .fill(.black.opacity(contentScrimOpacity))
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(inkColor.opacity(0.82), lineWidth: 1.8)
                .opacity(showOuterBorder ? 1 : 0)
        )
    }
}

private struct HeaderBottomRunningLine: View {
    let animate: Bool
    let inkColor: Color
    @State private var progress: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)

            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(inkColor.opacity(0.78))
                    .frame(width: max(1, width * (animate ? progress : 1)), height: 1)

                if animate && progress > 0 && progress < 0.999 {
                    Circle()
                        .fill(inkColor.opacity(0.95))
                        .frame(width: 3, height: 3)
                        .offset(x: max(0, width * progress - 1), y: -1)
                        .shadow(color: inkColor.opacity(0.55), radius: 2)
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottomLeading)
            .onAppear {
                if animate {
                    progress = 0
                    DispatchQueue.main.async {
                        withAnimation(.easeOut(duration: 0.42)) {
                            progress = 1
                        }
                    }
                } else {
                    progress = 1
                }
            }
        }
        .frame(height: 3)
        .allowsHitTesting(false)
    }
}
// AppColor.swift などに
import SwiftUI

enum AppColor {
    /// 基本のシアン（Hue=0.51 はシアン系）
    static let cyanBase = Color.white

    /// シアンを HSB で作るユーティリティ
    static func white(b: Double = 1.0, a: Double = 1.0) -> Color {
        Color(white: b).opacity(a)
    }
}
private struct CursorIndicator: View {
    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let period: Double = 1.2
            let w = 2 * .pi / period

            // 幾何用(CGFloat)と色用(Double)を分けて計算
            let swing = CGFloat(sin(w * t))                // -1...1

            Image(systemName: "arrowtriangle.right.fill")
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.white)
                .offset(x: swing * 4.0)                    // 横ゆらゆら
        }
    }
}

// ========== 縦メニュー用スタイル ==========
private struct CommandMenuPanel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(.white.opacity(0.04), lineWidth: 1)
            )
            .overlay(LightSweep().opacity(0.35).clipShape(RoundedRectangle(cornerRadius: 14)))
    }
}
private extension View { func commandMenuPanel() -> some View { modifier(CommandMenuPanel()) } }

// 小物：セパレータ（光る細線）
private struct GlowDivider: View {
    @State private var lineProgress: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                // トリムアニメーション線
                Rectangle()
                    .fill(LinearGradient(colors: [.white.opacity(0.8), .white.opacity(0.1)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: w * lineProgress, height: 1)

                // 先端の光
                if lineProgress > 0 && lineProgress < 0.999 {
                    Circle()
                        .fill(.white.opacity(0.9))
                        .frame(width: 4, height: 4)
                        .shadow(color: .white.opacity(0.6), radius: 3)
                        .offset(x: w * lineProgress - 2)
                }
            }
        }
        .frame(height: 4)
        .padding(.horizontal, 8)
        .onAppear {
            lineProgress = 0
            withAnimation(.easeInOut(duration: 0.45).delay(0.1)) {
                lineProgress = 1.0
            }
        }
    }
}

private struct EyelidMaskShape: Shape {
    enum Lid {
        case top
        case bottom
    }

    let lid: Lid
    var progress: CGFloat

    func path(in rect: CGRect) -> Path {
        let clamped = max(0, min(1, progress))
        let lidLift = rect.height * (0.56 * clamped)
        let edgeBulge = rect.height * (0.012 + 0.13 * pow(clamped, 0.82))

        switch lid {
        case .top:
            let edgeY = rect.midY - lidLift
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: edgeY))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX, y: edgeY),
                control: CGPoint(x: rect.midX, y: edgeY - edgeBulge)
            )
            path.closeSubpath()
            return path
        case .bottom:
            let edgeY = rect.midY + lidLift
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: edgeY))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX, y: edgeY),
                control: CGPoint(x: rect.midX, y: edgeY + edgeBulge)
            )
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
            return path
        }
    }
}

private enum DiaryFilter: String, CaseIterable, Identifiable {
    case all, liked, mine, morning, daytime, evening, night, status, villager
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .all:      return L.filterAll
        case .liked:    return L.filterLiked
        case .mine:     return L.filterMine
        case .morning:  return L.filterMorning
        case .daytime:  return L.filterDaytime
        case .evening:  return L.filterEvening
        case .night:    return L.filterNight
        case .status:   return L.filterStatus
        case .villager: return L.filterVillager
        }
    }
    var icon: String {
        switch self {
        case .all:      return "list.bullet"
        case .liked:    return "star.fill"
        case .mine:     return "person.fill"
        case .morning:  return "sunrise.fill"
        case .daytime:  return "sun.max.fill"
        case .evening:  return "sunset.fill"
        case .night:    return "moon.stars.fill"
        case .status:   return "star.leadinghalf.filled" // iOS17+
        case .villager: return "theatermasks.fill"
        }
    }
}

// ★ 編集用の簡易シート
private struct EditBubbleSheet: View {
    @Binding var text: String
    @Binding var selectedTags: Set<String>
    @Binding var isPrivatePost: Bool
    var isSaving: Bool = false
    var onCancel: () -> Void
    var onSave: () -> Void

    @FocusState private var isFocused: Bool
    @FocusState private var isCustomTagFocused: Bool
    @StateObject private var keyboard = KeyboardObserver()
    @StateObject private var tagStore = TagStore.shared
    @State private var editorWidth: CGFloat = 0
    @State private var committedEditorText: String = ""
    @State private var customTagDraft = ""
    @State private var isAddingTag = false

    private let maxChars = 280
    private let maxTagChars = 20

    var body: some View {
        ZStack {
            ZStack {
                RPGBackdrop()
                    .brightness(0.02)
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.26),
                        Color.black.opacity(0.54)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .ignoresSafeArea()

            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    if keyboard.height > 0 {
                        dismissKeyboard()
                    } else {
                        requestClose()
                    }
                }

            GeometryReader { geo in
                let isCompact = max(geo.size.width, geo.size.height) <= 667
                let keyboardUp = keyboard.height > 0
                let panelWidth = min(680, geo.size.width - 32)
                let keyboardInset = max(0, keyboard.height)
                let availableHeight = geo.size.height - keyboardInset
                let panelMaxHeight = max(360, min(geo.size.height - 110, availableHeight - 20))
                let topPadding: CGFloat = keyboardUp ? 18 : 70
                let bottomPadding: CGFloat = keyboardUp ? 12 : 24
                let minEditorHeight: CGFloat = isCompact ? 120 : 164
                let maxEditorHeight = max(minEditorHeight, panelMaxHeight - (isCompact ? 290 : 340))
                let editorTextForHeight = isFocused ? committedEditorText : text
                let dynamicEditorHeight = isFocused
                    ? minEditorHeight
                    : editorHeight(
                        text: editorTextForHeight,
                        width: editorWidth,
                        isCompact: isCompact,
                        minHeight: minEditorHeight,
                        maxHeight: maxEditorHeight
                    )

                VStack(spacing: 14) {
                    RPGWindow(
                        title: L.editPost,
                        contentScrimOpacity: 0.0,
                        trailing: {
                            CloseButton(action: requestClose)
                        },
                        content: {
                            VStack(spacing: 0) {
                                ScrollView(showsIndicators: false) {
                                    VStack(alignment: .leading, spacing: 12) {
                                        Text(L.refineWhisperHint)
                                            .font(.custom("ZenMaruGothic-Regular", size: 12))
                                            .foregroundStyle(.white.opacity(0.58))

                                        editorPanel(dynamicEditorHeight: dynamicEditorHeight, isCompact: isCompact)
                                        privacyPanel(isCompact: isCompact)
                                        tagsPanel(isCompact: isCompact)
                                    }
                                }
                                .scrollDismissesKeyboard(.interactively)
                                .padding(.horizontal, 10)
                                .padding(.top, 10)
                                .frame(maxWidth: panelWidth, maxHeight: .infinity, alignment: .top)

                                // 保存バーは ScrollView の外に固定。
                                // キーボード表示中でもスクロール状態でも常にタップ可能にする。
                                VStack(spacing: isCompact ? 4 : 5) {
                                    GeometryReader { g in
                                        let progress = min(Double(text.count) / Double(maxChars), 1.0)
                                        ZStack(alignment: .leading) {
                                            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.15))
                                            RoundedRectangle(cornerRadius: 4)
                                                .fill(Color.white.opacity(0.95))
                                                .frame(width: g.size.width * progress)
                                        }
                                    }
                                    .frame(height: isCompact ? 4 : 5)

                                    HStack(spacing: isCompact ? 8 : 10) {
                                        Text("\(text.count)/\(maxChars)")
                                            .font(.footnote)
                                            .monospacedDigit()
                                            .foregroundStyle(text.count >= maxChars ? .red : .white.opacity(0.8))
                                            .frame(width: 58, alignment: .trailing)

                                        Spacer()

                                        Button { dismissKeyboard() } label: {
                                            Label(L.hideKeyboard, systemImage: "keyboard.chevron.compact.down")
                                                .labelStyle(.iconOnly)
                                                .imageScale(.medium)
                                                .foregroundStyle(.white.opacity(0.9))
                                                .padding(isCompact ? 4 : 6)
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            dismissKeyboard()
                                            onSave()
                                        } label: {
                                            HStack(spacing: isCompact ? 6 : 8) {
                                                if isSaving {
                                                    ProgressView()
                                                        .progressViewStyle(.circular)
                                                        .tint(.white)
                                                } else {
                                                    Image(systemName: "checkmark")
                                                }
                                                Text(L.save)
                                                    .font(AppFont.body)
                                                    .fontWeight(.semibold)
                                            }
                                            .padding(.horizontal, isCompact ? 14 : 16)
                                            .padding(.vertical, isCompact ? 7 : 9)
                                            .whisperSendButtonGlass(isActive: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving)
                                            .foregroundStyle(.white)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                                        .opacity((text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving) ? 0.5 : 1)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.bottom, 10)
                                .padding(.top, 6)
                            }
                            .frame(maxWidth: panelWidth, maxHeight: .infinity, alignment: .top)
                        }
                    )
                    .frame(maxWidth: panelWidth, maxHeight: panelMaxHeight, alignment: .top)

                    Spacer(minLength: keyboardUp ? 4 : 24)
                }
                .padding(.horizontal, 12)
                .padding(.top, topPadding)
                .padding(.bottom, bottomPadding)
                .animation(.easeInOut(duration: 0.25), value: keyboardUp)
            }
        }
        .presentationBackground(.clear)
        .ignoresSafeArea(.keyboard)
        .onAppear {
            committedEditorText = text
            isAddingTag = !selectedTags.isEmpty
            AnalyticsService.screenView("edit_bubble_sheet")
        }
    }

    private func editorPanel(dynamicEditorHeight: CGFloat, isCompact: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.custom("ZenMaruGothic-Regular", size: 16))
                .focused($isFocused)
                .tint(.white)
                .frame(height: dynamicEditorHeight)
                .padding(isCompact ? 10 : 12)
                .foregroundColor(.white)
                .scrollContentBackground(.hidden)
                .onChange(of: text) { _, new in
                    if new.count > maxChars { text = String(new.prefix(maxChars)) }
                }

            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(L.postPlaceholder)
                    .font(.custom("ZenMaruGothic-Regular", size: 16))
                    .foregroundStyle(.white.opacity(0.45))
                    .padding(.top, isCompact ? 16 : 20)
                    .padding(.leading, isCompact ? 14 : 18)
                    .allowsHitTesting(false)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { editorWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, newWidth in
                        editorWidth = newWidth
                    }
            }
        )
        .editSheetSurface()
    }

    private func privacyPanel(isCompact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            editSectionTitle(L.visibility)
            HStack(spacing: 10) {
                privacyChip(title: L.public, systemImage: "lock.open", isSelected: !isPrivatePost) {
                    isPrivatePost = false
                }
                privacyChip(title: L.private, systemImage: "lock.fill", isSelected: isPrivatePost) {
                    isPrivatePost = true
                }
                Spacer(minLength: 0)
            }
        }
        .padding(isCompact ? 12 : 14)
        .editSheetSurface()
    }

    private func tagsPanel(isCompact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            editSectionTitle(L.tags)

            if !tagStore.library.isEmpty || !selectedTags.isEmpty {
                FlexibleTagWrap(
                    tags: Array(Set(tagStore.library + Array(selectedTags))).sorted(),
                    selectedTags: $selectedTags
                )
            }

            if isAddingTag {
                HStack(spacing: 8) {
                    TextField(L.addQuietLabel, text: $customTagDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .focused($isCustomTagFocused)
                        .font(.custom("ZenMaruGothic-Regular", size: 13))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.white.opacity(0.06))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .stroke(Color.white.opacity(0.14), lineWidth: 0.8)
                        )
                        .onChange(of: customTagDraft) { _, newValue in
                            if newValue.count > maxTagChars {
                                customTagDraft = String(newValue.prefix(maxTagChars))
                            }
                        }

                    Button(action: addTag) {
                        Image(systemName: "plus")
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(customTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(customTagDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                }
            }

            Button {
                isAddingTag = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    isCustomTagFocused = true
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus.circle.fill")
                    Text(L.addTag)
                        .font(.custom("ZenMaruGothic-Regular", size: 12))
                }
                .foregroundStyle(.white.opacity(0.88))
            }
            .buttonStyle(.plain)
        }
        .padding(isCompact ? 12 : 14)
        .editSheetSurface()
    }

    private func editSectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.custom("ZenMaruGothic-Regular", size: 11))
            .foregroundStyle(.white.opacity(0.56))
            .tracking(0.3)
    }

    private func privacyChip(title: String, systemImage: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .medium))
                Text(title)
                    .font(.custom("ZenMaruGothic-Regular", size: 11))
            }
            .foregroundStyle(isSelected ? Color.white : .white.opacity(0.82))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Capsule(style: .continuous)
                    .fill(isSelected ? unifiedSelectionFill(true) : Color.white.opacity(0.06))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(isSelected ? unifiedSelectionStroke(true) : Color.white.opacity(0.14), lineWidth: isSelected ? 1.25 : 0.8)
            )
            .shadow(color: unifiedSelectionShadow(isSelected), radius: 10, y: 0)
        }
        .buttonStyle(.plain)
    }

    private struct FlexibleTagWrap: View {
        let tags: [String]
        @Binding var selectedTags: Set<String>

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(rows, id: \.self) { row in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(row, id: \.self) { tag in
                                let selected = selectedTags.contains(tag)
                                Button {
                                    if selected {
                                        selectedTags.remove(tag)
                                    } else {
                                        selectedTags.insert(tag)
                                    }
                                } label: {
                                    Text(tag)
                                        .font(.roundedUI(11))
                                        .fontWeight(selected ? .bold : .regular)
                                        .foregroundStyle(selected ? Color.white : .white.opacity(0.82))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(selected ? unifiedSelectionFill(true) : Color.white.opacity(0.06))
                                        )
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .stroke(selected ? unifiedSelectionStroke(true) : Color.white.opacity(0.14), lineWidth: selected ? 1.25 : 0.8)
                                        )
                                        .shadow(color: unifiedSelectionShadow(selected), radius: 10, y: 0)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 2)
                    }
                }
            }
        }

        private var rows: [[String]] {
            stride(from: 0, to: tags.count, by: 4).map { start in
                Array(tags[start..<min(start + 4, tags.count)])
            }
        }
    }

    private func addTag() {
        guard let created = tagStore.addToLibrary(customTagDraft) else { return }
        selectedTags.insert(created)
        customTagDraft = ""
        isAddingTag = true
    }

    private func dismissKeyboard() {
        committedEditorText = text
        isFocused = false
        isCustomTagFocused = false
        forceEndEditing()
    }

    private func requestClose() {
        forceEndEditing()
        onCancel()
    }

    private func forceEndEditing() {
        isFocused = false
        isCustomTagFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .forEach { $0.endEditing(true) }
    }

    private func editorHeight(text: String, width: CGFloat, isCompact: Bool, minHeight: CGFloat, maxHeight: CGFloat) -> CGFloat {
        guard width > 0 else { return minHeight }
        let horizontalPadding: CGFloat = isCompact ? 20 : 24
        let textViewportWidth = max(width - horizontalPadding, 0)
        let verticalPadding: CGFloat = isCompact ? 22 : 28
        let desiredHeight = measuredTextHeight(
            for: text.isEmpty ? " " : text,
            width: textViewportWidth,
            font: editorUIFont
        ) + verticalPadding
        return min(max(desiredHeight, minHeight), maxHeight)
    }

    private func measuredTextHeight(for text: String, width: CGFloat, font: UIFont) -> CGFloat {
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return ceil(bounds.height)
    }

    private var editorUIFont: UIFont {
        UIFont(name: "ZenMaruGothic-Regular", size: 16) ?? .systemFont(ofSize: 16)
    }
}

private struct EditSheetSurfaceModifier: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    func body(content: Content) -> some View {
        content
            .background(
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color(.sRGB, red: 0.08, green: 0.12, blue: 0.20, opacity: 0.94),
                            Color(.sRGB, red: 0.05, green: 0.08, blue: 0.15, opacity: 0.90)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            )
            .overlay(
                shape.stroke(
                    LinearGradient(
                        colors: [
                            .white.opacity(0.20),
                            .white.opacity(0.08)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
            )
            .shadow(color: .black.opacity(0.32), radius: 14, y: 8)
    }
}

private extension View {
    func editSheetSurface() -> some View {
        modifier(EditSheetSurfaceModifier())
    }
}


// MARK: - ルートビュー（RPG Diary Overlay）

// MARK: - DiaryOverlayView (Full-height)

import SwiftUI

import SwiftUI
// 確認アラート用
private enum ConfirmAction: Identifiable {
    case delete(Bubble)
    case unlike(docId: String, bubble: Bubble)

    var id: String {
        switch self {
        case .delete(let b): return "del:\(b.id)"
        case .unlike(let id, _): return "unlike:\(id)"
        }
    }
}


import SwiftUI

struct NoBounceScrollView<Content: View>: UIViewRepresentable {
    let content: Content
    let showsIndicators: Bool
    let axis: Axis.Set

    init(_ axis: Axis.Set = .vertical, showsIndicators: Bool = false, @ViewBuilder content: () -> Content) {
        self.axis = axis
        self.showsIndicators = showsIndicators
        self.content = content()
    }

    final class Coordinator {
        let host: UIHostingController<Content>
        init(host: UIHostingController<Content>) { self.host = host }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(host: UIHostingController(rootView: content))
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.bounces = false
        scroll.alwaysBounceVertical = false
        scroll.alwaysBounceHorizontal = false
        scroll.showsVerticalScrollIndicator = showsIndicators && axis.contains(.vertical)
        scroll.showsHorizontalScrollIndicator = showsIndicators && axis.contains(.horizontal)
        scroll.keyboardDismissMode = .interactive  // ひっぱりでキーボード閉じ
        scroll.contentInsetAdjustmentBehavior = .never

        let host = context.coordinator.host
        host.view.translatesAutoresizingMaskIntoConstraints = false
        host.view.backgroundColor = .clear

        scroll.addSubview(host.view)

        // Auto Layout: contentLayoutGuide/ frameLayoutGuide で中身を張る
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),

            // スクロール方向と直交方向はフレームに合わせる
            axis.contains(.vertical)
            ? host.view.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
            : host.view.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])

        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        // 中身を更新
        context.coordinator.host.rootView = content
        // 念押しで常に無効
        scroll.bounces = false
        scroll.alwaysBounceVertical = false
        scroll.alwaysBounceHorizontal = false
    }
}
// ===== ローカル簡易カウンタ =====
enum LocalAnalyticsCounters {
    private static let ud = UserDefaults.standard
    private enum Key {
        static let bubblePops = "analytics_bubble_pops"
    }

    static var totalBubblePops: Int {
        ud.integer(forKey: Key.bubblePops)
    }

    static func incrementBubblePop() {
        let n = ud.integer(forKey: Key.bubblePops) + 1
        ud.set(n, forKey: Key.bubblePops)
    }
}
// 軌跡の曲線と光粒
private struct TrailGlyph: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let p0 = CGPoint(x: w*0.15, y: h*0.78)
            let p1 = CGPoint(x: w*0.85, y: h*0.22)
            let c  = CGPoint(x: w*0.70, y: h*0.95) // 制御点（カーブの膨らみ）

            // 曲線
            Path { path in
                path.move(to: p0)
                path.addQuadCurve(to: p1, control: c)
            }
            .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round))

            // 少し太いグロー
            Path { path in
                path.move(to: p0)
                path.addQuadCurve(to: p1, control: c)
            }
            .stroke(.white.opacity(0.25), lineWidth: 5)
            .blur(radius: 2)
            .blendMode(.plusLighter)

            // 軌跡上の光粒
            let ts: [CGFloat] = [0.15, 0.38, 0.62, 0.82]
            ForEach(ts, id: \.self) { t in
                let pt = quadPoint(t: t, p0: p0, p1: p1, c: c)
                Circle()
                    .fill(.white)
                    .frame(width: 3, height: 3)
                    .position(pt)
                    .overlay(
                        Circle()
                            .stroke(.white.opacity(0.6), lineWidth: 1)
                            .blur(radius: 0.6)
                    )
            }
        }
    }

    // 2次ベジェ上の点
    private func quadPoint(t: CGFloat, p0: CGPoint, p1: CGPoint, c: CGPoint) -> CGPoint {
        let u = 1 - t
        let x = u*u*p0.x + 2*u*t*c.x + t*t*p1.x
        let y = u*u*p0.y + 2*u*t*c.y + t*t*p1.y
        return CGPoint(x: x, y: y)
    }
}

// 軌跡アイコン＋中央に日数
private struct TrailBadgeIcon: View {
    let count: Int
    var body: some View {
        ZStack {
            Circle().fill(.white.opacity(0.10))
            TrailGlyph()
                .padding(6)
        }
        .frame(width: 34, height: 34)
    }
}

// 既存ピルに合わせた“軌跡”用
private struct MetricTrailVertical: View {
    let value: Int
    var body: some View {
        VStack(spacing: 10) {
            TrailBadgeIcon(count: value)
            Text("\(value)")
                            .monospacedDigit()
                            .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.18), lineWidth: 1)
        )
    }
}
#if DEBUG
func debugDumpMine(_ where_: String, bubbles: [Bubble], likedDocIds: Set<String>) {
    let uid = UserManager.shared.userId
    let myPosts = bubbles.filter { $0.isMine }
    let myIds   = myPosts.compactMap { $0.docId }

    print("🐛 [\(where_)]")
    print("   uid:", uid)
    print("   total bubbles:", bubbles.count)
    print("   myPostCount:", myPosts.count)
    print("   givenLikesCount:", likedDocIds.count)
    print("   myDocIds:", myIds.sorted())
}
#endif
// ===== ステータスダッシュボード（フォント統一：RPGSectionと同じ / アイコン person.fill, heart.fill） =====
private struct StatusDashboard: View {
    let bubbles: [Bubble]
    let likedDocIds: Set<String>
    // StatusDashboard 内
    private var activeDaysCount: Int {
        let days = Set(myPosts.map { Calendar.current.startOfDay(for: $0.timestamp) })
        return days.count
    }
    // ===== 時間帯バケット =====
    private enum DayBin: String, CaseIterable, Identifiable {
        case morning, daytime, evening, night
        var id: String { rawValue }
        var label: String {
            switch self {
            case .morning: return L.binMorning
            case .daytime: return L.binDay
            case .evening: return L.binEvening
            case .night:   return L.binNight
            }
        }
        static func of(_ date: Date) -> DayBin {
            let h = Calendar.current.component(.hour, from: date)
            switch h {
            case 5..<10:  return .morning
            case 10..<16: return .daytime
            case 16..<19: return .evening
            default:      return .night
            }
        }
    }

    // ===== 集計 =====
    private var myPosts: [Bubble] { bubbles.filter { $0.isMine } }
    private var myPostCount: Int { myPosts.count }
    private var givenLikesCount: Int { likedDocIds.count }

    private var timeBins: [(DayBin, Int)] {
        let counts = Dictionary(grouping: myPosts, by: { DayBin.of($0.timestamp) })
            .mapValues { $0.count }
        return DayBin.allCases.map { ($0, counts[$0] ?? 0) }
    }

    private var totalBubblePops: Int { LocalAnalyticsCounters.totalBubblePops }

    // ===== UI =====
    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {

                // === 上部メトリクス ===
                HStack(spacing: 10) {
                    // 既存：自分の投稿
                    VStack(spacing: 6) {
                        Text(L.myPosts)
                            .font(.rpgTitle(12)).rpgKerningTitle()
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 0)
                        MetricPillVertical(value: myPostCount, systemImage: "person.fill")
                    }

                    // 既存：お気に入り
                    VStack(spacing: 6) {
                        Text(L.givenLikes)
                            .font(.rpgTitle(12)).rpgKerningTitle()
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 0)
                        MetricPillVertical(value: givenLikesCount, systemImage: "star.fill")
                    }

                    
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 2)

                // === 時間帯ヒストグラム ===
                RPGSection(title: L.postTimeDistribution) {
                    SimpleBars(
                        items: timeBins.map { ($0.0.label, $0.1) }
                    )
                }
                // === ★新規：軌跡（日数）セクション ===
                RPGSection(title: L.postDays) {
                    
                        MetricTrailVertical(value: activeDaysCount)
                        
                        
                    
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 12)
        }
        .onAppear {
            let my = bubbles.filter { $0.isMine }.count
            let liked = likedDocIds.count
            #if DEBUG
            print("🐛 [Dash] onAppear  uid=\(UserManager.shared.userId)  myPostCount=\(my)  givenLikesCount=\(liked)  total=\(bubbles.count)")
            #endif
        }
    }
}

// ====== 部品：メトリクス（縦並びピル） ======
private struct MetricPillVertical: View {
    let value: Int
    let systemImage: String

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle().fill(.white.opacity(0.10))
                Image(systemName: systemImage)
                    .imageScale(.medium)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)

            Text("\(value)")
               
                .foregroundStyle(.white)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(12)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.18), lineWidth: 1)
        )
    }
}

// ====== 部品：RPGセクション ======
private struct RPGSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    @AppStorage(DefaultsKey.themeAccent) private var themeAccentRaw: String = ThemeAccent.black.rawValue
    var body: some View {
        let accent = ThemeAccent(rawValue: themeAccentRaw)?.color ?? ThemeAccent.black.color
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.rpgTitle(12))
                    .rpgKerningTitle()
                    .foregroundStyle(.white)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(accent.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
            content()
                .padding(10)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.18), lineWidth: 1)
                )
        }
    }
}

// ====== 部品：横棒グラフ ======

// ====== 部品：横棒グラフ ======
private struct SimpleBars: View {
    let items: [(String, Int)] // (ラベル, 値)
    var body: some View {
        let maxV = max(1, items.map { $0.1 }.max() ?? 1)
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<items.count, id: \.self) { i in
                let label = items[i].0
                let value = items[i].1
                HStack(spacing: 8) {
                    Text(label)
                        .font(.roundedUI(11))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 84, alignment: .leading)
                    GeometryReader { geo in
                        let w = geo.size.width * CGFloat(value) / CGFloat(maxV)
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.12))
                            Capsule().fill(AppColor.white(a: 0.85)).frame(width: max(2, w))
                        }
                    }
                    .frame(height: 12)
                    Text("\(value)")
                        .font(.roundedUI(11))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 36, alignment: .trailing)
                }
                .frame(height: 18)
            }
        }
    }
}


import SwiftUI

import SwiftUI
import RevenueCat
import RevenueCatUI

struct DiaryOverlayView: View {
    @Binding var showDiaryOverlay: Bool
    let bubbles: [Bubble]
    let likedDocIds: Set<String>
    let blockedUserIds: Set<String>
    let onDelete: (Bubble) -> Void
    var onEdited: ((Bubble, String, [String], Bool) -> Void)? = nil
    var onTogglePrivate: ((Bubble) -> Void)? = nil
    var onBlock: ((String) -> Void)? = nil
    var onHidePost: ((String) -> Void)? = nil
    var phase: BubbleSNSView.DayPhase = .from()

    // RevenueCat
    @EnvironmentObject var premiumStatus: PremiumStatus
    @State private var showSubscribeAlert: Bool = false
    @State private var showPaywall: Bool = false

    // 時間帯別スタイル
    private var phaseStyle: BubbleSNSView.DiaryPhaseStyle {
        .from(phase)
    }

    // 脈動アニメーション用
    @State private var pulseBrightness: Double = 0

    // 共通トップインセット
    private let listTopInset: CGFloat = 6
    @State private var showCalendarPopup = false

    private var hasLocalData: Bool {
        !bubbles.isEmpty
    }

    // フィルタ・選択
    @State private var filter: DiaryFilter = .all
    @State private var selection: UUID? = nil
    @State private var groupedCache: [GroupedDay] = []
    @State private var groupedItemCount: Int = 0
    @State private var hasMoreDiaryRows: Bool = false
    @State private var displayLimit: Int = 120
    @State private var selectedTagFilters: Set<String> = []
    @State private var cachedDiaryTags: [String] = []

    private let diaryPageSize: Int = 120
    var hasMoreRemoteRows: Bool = false
    var isLoadingRemoteRows: Bool = false
    var onLoadMoreRemote: (() -> Void)? = nil
    @StateObject private var tagStore = TagStore.shared

    // 検索＆カレンダー
    @State private var searchQuery = ""
    @State private var debouncedSearchQuery = ""
    @State private var searchDebounceTask: Task<Void, Never>? = nil
    @State private var selectedDate: Date? = nil
    @State private var tempCalendarDate = Date()
    @FocusState private var isSearchFocused: Bool

    // 編集シート
    @State private var editTarget: Bubble? = nil
    @State private var editText = ""
    @State private var editSelectedTags: Set<String> = []
    @State private var editIsPrivate = false
    @State private var editIsSaving = false
    @State private var editSaveError: String? = nil
    @State private var confirmAction: ConfirmAction? = nil

    // 通報・ブロック
    @State private var reportTarget: Bubble? = nil
    @State private var showReportSheet = false
    @State private var showReportSuccessAlert = false
    @State private var showBlockConfirmAlert = false
    @State private var blockTarget: Bubble? = nil

    @State private var diarySweepPhase: CGFloat = -1.2
    @State private var phaseTopGlowBreath: Double = 0.0
    @State private var eveningBeamXRatio: CGFloat = 0.20
    @State private var eveningBeamWidthRatio: CGFloat = 0.19
    @State private var eveningBeamAlphaBase: Double = 0.18
    @State private var eveningBeamTiltRatio: CGFloat = 0.36
    @State private var eveningBeamPhase: Double = 0.6
    @State private var morningFogSeedX1: CGFloat = 0.28
    @State private var morningFogSeedX2: CGFloat = 0.56
    @State private var morningFogSeedX3: CGFloat = 0.74
    @State private var morningFogSeedY: CGFloat = 0.70
    @State private var eveningDustSeeds: [EveningDustSeed] = []
    @State private var nightAuraXJitter: [CGFloat] = []
    @State private var nightAuraYJitter: [CGFloat] = []
    @State private var nightAuraPhaseJitter: [Double] = []
    @State private var nightAuraSpeedJitter: [Double] = []

    // Utils
    private let cal = Calendar(identifier: .gregorian)
    private func sameDay(_ a: Date, _ b: Date) -> Bool { cal.isDate(a, inSameDayAs: b) }

    init(
        showDiaryOverlay: Binding<Bool>,
        bubbles: [Bubble],
        likedDocIds: Set<String>,
        blockedUserIds: Set<String>,
        hasMoreRemoteRows: Bool = false,
        isLoadingRemoteRows: Bool = false,
        onLoadMoreRemote: (() -> Void)? = nil,
        onDelete: @escaping (Bubble) -> Void,
        onEdited: ((Bubble, String, [String], Bool) -> Void)? = nil,
        onTogglePrivate: ((Bubble) -> Void)? = nil,
        onBlock: ((String) -> Void)? = nil,
        onHidePost: ((String) -> Void)? = nil,
        phase: BubbleSNSView.DayPhase = .from()
    ) {
        self._showDiaryOverlay = showDiaryOverlay
        self.bubbles = bubbles
        self.likedDocIds = likedDocIds
        self.blockedUserIds = blockedUserIds
        self.hasMoreRemoteRows = hasMoreRemoteRows
        self.isLoadingRemoteRows = isLoadingRemoteRows
        self.onLoadMoreRemote = onLoadMoreRemote
        self.onDelete = onDelete
        self.onEdited = onEdited
        self.onTogglePrivate = onTogglePrivate
        self.onBlock = onBlock
        self.onHidePost = onHidePost
        self.phase = phase
    }

    // 今日の自分の投稿を取得
    private var todayPosts: [Bubble] {
        return bubbles
            .filter { $0.isMine }
            .filter { cal.isDateInToday($0.timestamp) }
            .sorted { $0.timestamp > $1.timestamp }
    }

    // DateFormatters
    private static var dayTitleFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: L.dateLocaleId)
        f.dateFormat = L.dayTitleFormat
        return f
    }
    private static var mediumDateFormatter: DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: L.dateLocaleId)
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }

    // グルーピング（日単位）
    private func buildGrouped() -> ([GroupedDay], Int) {
        if filter == .status { return ([], 0) }
        let hiddenIds = HiddenPostsManager.getHiddenIds()
        let base = bubbles
            // ブロックされたユーザーの投稿を除外
            .filter { bubble in
                guard let userId = bubble.userId else { return true }
                return !blockedUserIds.contains(userId)
            }
            // 非表示にした投稿を除外
            .filter { bubble in
                guard let docId = bubble.docId else { return true }
                return !hiddenIds.contains(docId)
            }
        let baseFiltered: [Bubble] = {
            switch filter {
            case .all:      return base
            case .liked:    return base.filter { bubble in
                guard !bubble.isMine else { return false }
                guard let id = bubble.docId else { return false }
                return likedDocIds.contains(id)
            }
            case .mine:     return base.filter { $0.isMine }
            case .morning:  return base.filter { BubbleSNSView.DayPhase.from($0.timestamp) == .morning }
            case .daytime:  return base.filter { BubbleSNSView.DayPhase.from($0.timestamp) == .daytime }
            case .evening:  return base.filter { BubbleSNSView.DayPhase.from($0.timestamp) == .evening }
            case .night:    return base.filter { BubbleSNSView.DayPhase.from($0.timestamp) == .night }
            case .status:   return []
            case .villager: return []
            }
        }()
        let q = debouncedSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let textFiltered = q.isEmpty ? baseFiltered : baseFiltered.filter { $0.message.lowercased().contains(q) }
        let tagFiltered: [Bubble] = {
            guard !selectedTagFilters.isEmpty else { return textFiltered }
            return textFiltered.filter { bubble in
                guard bubble.isMine else { return false }
                return !Set(bubble.tags).isDisjoint(with: selectedTagFilters)
            }
        }()
        let dateFiltered: [Bubble] = {
            guard let d = selectedDate else { return tagFiltered }
            return tagFiltered.filter { sameDay($0.timestamp, d) }
        }()
        let total = dateFiltered.count
        let limited = dateFiltered.prefix(max(0, displayLimit))

        var groups: [GroupedDay] = []
        var indexByDay: [Date: Int] = [:]
        groups.reserveCapacity(16)

        for bubble in limited {
            let day = cal.startOfDay(for: bubble.timestamp)
            if let idx = indexByDay[day] {
                var g = groups[idx]
                g.items.append(bubble)
                groups[idx] = g
            } else {
                indexByDay[day] = groups.count
                groups.append(
                    GroupedDay(
                        date: day,
                        title: Self.dayTitleFormatter.string(from: day),
                        items: [bubble]
                    )
                )
            }
        }

        return (groups, total)
    }

    private func refreshGroupedCache() {
        let (next, totalCount) = buildGrouped()
        groupedCache = next
        groupedItemCount = min(totalCount, max(0, displayLimit))
        hasMoreDiaryRows = groupedItemCount < totalCount
    }

    private func resetDiaryPaging() {
        displayLimit = diaryPageSize
    }

    private func loadMoreDiaryRows() {
        displayLimit += diaryPageSize
        refreshGroupedCache()
    }

    private var diaryInk: Color { .white }
    private var diaryInkSoft: Color { .white.opacity(0.76) }
    private var diaryInkFaint: Color { .white.opacity(0.82) }

    @ViewBuilder
    private func diaryRowView(_ b: Bubble, isMine: Bool, isLiked: Bool, rowPhase: BubbleSNSView.DayPhase) -> some View {
        DiaryListRow(
            bubble: b,
            isLiked: isLiked,
            selected: false,
            onTap: {},
            phase: rowPhase,
            onEdit: isMine ? { target in
                if premiumStatus.isPremium {
                    editTarget = target
                    editText = target.message
                    editSelectedTags = Set(target.tags)
                    editIsPrivate = target.isPrivate
                } else {
                    showSubscribeAlert = true
                }
            } : nil,
            onDelete: isMine ? {
                confirmAction = .delete(b)
            } : nil,
            onTogglePrivate: isMine ? { target in
                onTogglePrivate?(target)
            } : nil,
            onUnlike: (!isMine && isLiked) ? {
                if let id = b.docId {
                    confirmAction = .unlike(docId: id, bubble: b)
                }
            } : nil,
            onReport: !isMine ? { target in
                reportTarget = target
                showReportSheet = true
            } : nil,
            onBlock: !isMine ? { target in
                blockTarget = target
                showBlockConfirmAlert = true
            } : nil
        )
    }

    @ViewBuilder
    private var diaryBaseLayer: some View {
        ZStack {
            SharedOverlayBackdrop {
                if phase == .night {
                    diaryDriftingLights
                    diaryNightTopGlowLayer
                }
            }
            // ===== 時間帯の世界観オーバーレイ =====
            diaryPhaseAtmosphere
                .ignoresSafeArea()
                .allowsHitTesting(false)

            // ===== 光演出（夜はカーテン、それ以外は浮遊光） =====
            if phase == .night {
                ZStack {
                    diaryNightDiveGradient
                    diaryNightFantasyAura
                }
            } else {
                ZStack {
                    diaryPhaseDiveGradient
                    if phase != .daytime {
                        diaryTopBreathingGlow
                    }
                    if phase == .morning {
                        diaryMorningAirFlow
                        diaryMorningDawnBand
                    }
                    if phase == .daytime {
                        diaryDaytimeDustParticles
                    }
                    if phase == .evening {
                        diaryEveningSunbeams
                        diaryEveningDustParticles
                    }
                    if phase != .daytime {
                        diaryDriftingLights
                    }
                }
            }

            GeometryReader { geo in
                let isCompact   = geo.size.width < 380
                let panelWidth  = min(680, geo.size.width - 32)
                let panelHeight = geo.size.height
                let isSE3 = UIScreen.main.nativeBounds.width <= 750

                VStack(spacing: 18) {
                    RPGWindow(
                        title: L.memoryTitle,
                        showOuterBorder: true,
                        animateHeaderLine: true,
                        inkColor: diaryInk,
                        trailing: {
                            HStack(spacing: 12) {
                                Button {
                                    isSearchFocused = false
                                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                                    to: nil, from: nil, for: nil)
                                    tempCalendarDate = selectedDate ?? Date()
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.9)) {
                                        showCalendarPopup = true
                                    }
                                } label: {
                                    Image(systemName: "calendar").foregroundStyle(diaryInk)
                                        .font(.system(size: 18, weight: .thin))
                                }
                                .buttonStyle(.plain)

                                Button {
                                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                                    dismissKeyboardThenCloseOverlay()
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 18, weight: .regular))
                                        .foregroundStyle(diaryInk)
                                        .frame(width: 36, height: 36)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L.accessClose)
                                .highPriorityGesture(
                                    TapGesture().onEnded {
                                        dismissKeyboardThenCloseOverlay()
                                    }
                                )
                            }
                        },
                        content: {
                            content(isCompact: isCompact, isSE3: isSE3, maxHeight: panelHeight)
                                .frame(maxWidth: panelWidth)
                        }
                    )
                    .padding(.horizontal, 12)
                    .padding(.top, 70)
                    .contentShape(Rectangle())

                    Spacer(minLength: 24)
                }
            }
        }
    }

    private var diaryNightTopGlowLayer: some View {
        diaryTopBreathingGlow
            .frame(height: 280)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .mask(
                LinearGradient(
                    colors: [.white, .white.opacity(0.96), .white.opacity(0.42), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 280)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            )
            .allowsHitTesting(false)
    }

    var body: some View {
        AnyView(diaryReactiveLayer)
        .trackScreen("diary")
        // === カレンダーポップアップ ===
        .overlay {
            if showCalendarPopup {
                ZStack {
                    Color.black.opacity(0.45)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.95)) {
                                showCalendarPopup = false
                            }
                        }

                    CalendarPopup(
                        tempDate: $tempCalendarDate,
                        onClear: {
                            selectedDate = nil
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.95)) {
                                showCalendarPopup = false
                            }
                        },
                        onApply: {
                            selectedDate = tempCalendarDate
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.95)) {
                                showCalendarPopup = false
                            }
                        },
                        onClose: {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.95)) {
                                showCalendarPopup = false
                            }
                        }
                    )
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                    .zIndex(2)
                }
                .transition(.opacity)
                .zIndex(1)
            }
        }

        // 編集シート
        .fullScreenCover(item: $editTarget) { target in
            EditBubbleSheet(
                text: $editText,
                selectedTags: $editSelectedTags,
                isPrivatePost: $editIsPrivate,
                isSaving: editIsSaving,
                onCancel: { editTarget = nil },
                onSave: {
                    guard let id = target.docId else { editTarget = nil; return }
                    let newText = editText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !newText.isEmpty else { editTarget = nil; return }
                    let newTags = Array(editSelectedTags).sorted()
                    let newIsPrivate = editIsPrivate

                    editIsSaving = true
                    FirestoreService.updateBubble(
                        docId: id,
                        newMessage: newText,
                        tags: newTags,
                        isPrivate: newIsPrivate
                    ) { result in
                        DispatchQueue.main.async {
                            editIsSaving = false
                            switch result {
                            case .success:
                                TagStore.shared.setTags(newTags, for: id)
                                onEdited?(target, newText, newTags, newIsPrivate)
                                editTarget = nil
                            case .failure(let err):
                                print("update error:", err)
                                AnalyticsService.recordNonFatal(err, context: [
                                    "where": "updateBubble",
                                    "docId": id
                                ])
                                // シートは閉じずエラー表示してリトライ可能にする
                                editSaveError = err.localizedDescription
                            }
                        }
                    }
                }
            )
            .alert(L.error, isPresented: Binding(
                get: { editSaveError != nil },
                set: { if !$0 { editSaveError = nil } }
            )) {
                Button(L.ok, role: .cancel) { editSaveError = nil }
            } message: {
                Text(editSaveError ?? "")
            }
        }

        // アラート & Paywall
        .alert(L.premiumFeature, isPresented: $showSubscribeAlert) {
            Button(L.close, role: .cancel) {}
            Button(L.viewPlan) {
                showPaywall = true
            }
        } message: {
            Text(L.editPremiumNote)
        }
        .fullScreenCover(isPresented: $showPaywall) {
            PaywallViewWithTerms()
                .environmentObject(premiumStatus)
        }
        .onChange(of: showPaywall) { newValue in
            if newValue {
                AnalyticsService.paywallViewed(source: "bubble_overlay")
            }
            if newValue == false {
                premiumStatus.refresh()
            }
        }

        // 削除やお気に入り解除の確認
        .alert(L.confirm, isPresented: Binding(
            get: { confirmAction != nil },
            set: { if !$0 { confirmAction = nil } }
        ), presenting: confirmAction) { action in
            switch action {
            case .delete(let target):
                Button(L.cancel, role: .cancel) {
                    confirmAction = nil
                }
                Button(L.delete, role: .destructive) {
                    onDelete(target)
                    confirmAction = nil
                }

            case .unlike(let docId, _):
                Button(L.cancel, role: .cancel) {
                    confirmAction = nil
                }
                Button(L.remove, role: .destructive) {
                    let uid = UserManager.shared.userId
                    LikeService.unlikeAndDecrement(docId: docId, by: uid) { _ in
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    confirmAction = nil
                }
            }
        } message: { action in
            switch action {
            case .delete:
                Text(L.cannotUndo)
            case .unlike:
                Text(L.removeLike)
            }
        }

        // 通報シート
        .sheet(isPresented: $showReportSheet) {
            if let target = reportTarget {
                ReportReasonSheet(
                    bubble: target,
                    onReport: { reason in
                        guard let docId = target.docId,
                              let reportedUserId = target.userId else {
                            showReportSheet = false
                            return
                        }
                        let reporterUserId = UserManager.shared.userId
                        ReportService.reportContent(
                            docId: docId,
                            reportedUserId: reportedUserId,
                            reporterUserId: reporterUserId,
                            reason: reason
                        ) { _ in
                            // 通報後、即座に投稿を非表示にする
                            HiddenPostsManager.hide(docId: docId)
                            onHidePost?(docId)
                        }
                        showReportSheet = false
                        showReportSuccessAlert = true
                    },
                    onCancel: {
                        showReportSheet = false
                    }
                )
            }
        }

        // 通報成功アラート
        .alert(L.reportAccepted, isPresented: $showReportSuccessAlert) {
            Button(L.ok, role: .cancel) {}
        } message: {
            Text(L.reportAcceptedMessage)
        }

        // ブロック確認アラート
        .alert(L.blockConfirm, isPresented: $showBlockConfirmAlert) {
            Button(L.cancel, role: .cancel) {
                blockTarget = nil
            }
            Button(L.block, role: .destructive) {
                if let target = blockTarget, let blockedUserId = target.userId {
                    let uid = UserManager.shared.userId
                    BlockService.blockUser(blockedUserId: blockedUserId, by: uid) { _ in
                        onBlock?(blockedUserId)
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                }
                blockTarget = nil
            }
        } message: {
            Text(L.blockConfirmMessage)
        }
    }

    private var diaryReactiveLayer: some View {
        diaryBaseLayer
            .transition(.opacity)
            .onAppear {
                debouncedSearchQuery = searchQuery
                randomizeEveningBeam()
                randomizeMorningFog()
                randomizeEveningDustSeeds()
                randomizeNightAuraJitter()
                refreshDiaryTags()
                refreshGroupedCache()
                diarySweepPhase = -1.2
                withAnimation(.linear(duration: 4.4).repeatForever(autoreverses: false)) {
                    diarySweepPhase = 1.2
                }
                withAnimation(.easeInOut(duration: 3.5).repeatForever(autoreverses: true)) {
                    pulseBrightness = 1
                }
                withAnimation(.easeInOut(duration: 5.4).repeatForever(autoreverses: true)) {
                    phaseTopGlowBreath = 1
                }
            }
            .onDisappear {
                searchDebounceTask?.cancel()
                searchDebounceTask = nil
            }
            .onChange(of: bubbles) { _, _ in refreshDiaryTags(); refreshGroupedCache() }
            .onChange(of: likedDocIds) { _, _ in refreshGroupedCache() }
            .onChange(of: blockedUserIds) { _, _ in refreshGroupedCache() }
            .onChange(of: filter) { _, _ in
                resetDiaryPaging()
                refreshGroupedCache()
            }
            .onChange(of: searchQuery) { _, newValue in
                searchDebounceTask?.cancel()
                searchDebounceTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    if !Task.isCancelled {
                        debouncedSearchQuery = newValue
                    }
                }
            }
            .onChange(of: debouncedSearchQuery) { _, _ in
                resetDiaryPaging()
                refreshGroupedCache()
            }
            .onChange(of: selectedDate) { _, _ in
                resetDiaryPaging()
                refreshGroupedCache()
            }
            .onChange(of: selectedTagFilters) { _, _ in
                resetDiaryPaging()
                refreshGroupedCache()
            }
            .onChange(of: tagStore.library) { _, _ in
                refreshDiaryTags()
                refreshGroupedCache()
            }
            .onChange(of: tagStore.deletedTags) { _, _ in
                refreshDiaryTags()
                refreshGroupedCache()
            }
            .onChange(of: tagStore.bubbleTagsByDocId) { _, _ in
                refreshDiaryTags()
                resetDiaryPaging()
                refreshGroupedCache()
            }
            .onChange(of: phase) { _, _ in
                randomizeEveningBeam()
                randomizeEveningDustSeeds()
                randomizeNightAuraJitter()
            }
    }

    // MARK: - 時間帯の世界観オーバーレイ（画面全体）
    @ViewBuilder
    private var diaryPhaseAtmosphere: some View {
        ZStack {
            switch phase {

            // ── 朝：自然な青み（低彩度） ──
            case .morning:
                LinearGradient(
                    colors: [
                        Color(red: 0.35, green: 0.46, blue: 0.66).opacity(0.11),
                        Color(red: 0.25, green: 0.34, blue: 0.54).opacity(0.07),
                        Color(red: 0.16, green: 0.22, blue: 0.36).opacity(0.09),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                RadialGradient(
                    colors: [
                        Color(red: 0.74, green: 0.82, blue: 0.92).opacity(0.16),
                        .clear
                    ],
                    center: .init(x: 0.55, y: 0.0),
                    startRadius: 10,
                    endRadius: 500
                )

            // ── 昼：暗い室内に光が差し込む ──
            case .daytime:
                Color.black.opacity(0.38)
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.30),
                        Color.black.opacity(0.18),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                Color.black.opacity(0.10)

            // ── 夕方：落ち着いた暖色 ──
            case .evening:
                LinearGradient(
                    colors: [
                        Color(red: 0.74, green: 0.42, blue: 0.25).opacity(0.13),
                        Color(red: 0.58, green: 0.30, blue: 0.20).opacity(0.09),
                        Color(red: 0.22, green: 0.11, blue: 0.12).opacity(0.12),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                RadialGradient(
                    colors: [
                        Color(red: 0.88, green: 0.58, blue: 0.35).opacity(0.16),
                        .clear
                    ],
                    center: .init(x: 0.5, y: 0.0),
                    startRadius: 10,
                    endRadius: 500
                )
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.10)],
                    startPoint: .center, endPoint: .bottom
                )

            // ── 夜：暗すぎない夜気 ──
            case .night:
                EmptyView()
            }
        }
    }

    // (昼専用ダストパーティクルは下方に定義)

    private struct DaytimeAmbientCue: View {
        var body: some View {
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height

                ZStack {
                    // 上部の明るい大気層（昼らしい白さ）
                    RadialGradient(
                        colors: [
                            Color.white.opacity(0.24),
                            Color(red: 0.90, green: 0.96, blue: 1.0).opacity(0.12),
                            .clear
                        ],
                        center: .init(x: 0.52, y: 0.02),
                        startRadius: 10,
                        endRadius: max(w, h) * 0.62
                    )
                    .blendMode(.screen)

                    // 画面全体の薄い昼ヘイズ
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.05),
                            Color(red: 0.88, green: 0.94, blue: 1.0).opacity(0.03),
                            .clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .blendMode(.screen)

                    // うっすら漂う微粒子
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
                        let t = timeline.date.timeIntervalSinceReferenceDate
                        Canvas { ctx, size in
                            let count = 14
                            for i in 0..<count {
                                let seed = Double(i) * 0.77
                                let px = (sin(t * 0.07 + seed * 1.3) * 0.42 + 0.5) * size.width
                                let py = (cos(t * 0.05 + seed * 1.9) * 0.30 + 0.45) * size.height
                                let r = CGFloat(1.0 + (sin(t * 0.22 + seed) + 1.0) * 0.9)
                                let alpha = 0.04 + (sin(t * 0.19 + seed * 2.1) + 1.0) * 0.03
                                let rect = CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2)
                                ctx.fill(Path(ellipseIn: rect), with: .color(Color.white.opacity(alpha)))
                            }
                        }
                    }
                    .blendMode(.screen)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    // 朝・昼・夕 専用: 記憶層のグラデーション（夜は別レイヤー）
    private var diaryPhaseDiveGradient: some View {
        Group {
            switch phase {
            case .morning:
                LinearGradient(
                    colors: [
                        Color(red: 0.80, green: 0.90, blue: 1.0).opacity(0.28),
                        Color(red: 0.56, green: 0.72, blue: 0.95).opacity(0.22),
                        Color(red: 0.26, green: 0.40, blue: 0.66).opacity(0.30),
                        Color(red: 0.10, green: 0.18, blue: 0.34).opacity(0.40),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

            case .daytime:
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.28),
                        Color.black.opacity(0.18),
                        Color.black.opacity(0.06)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

            case .evening:
                LinearGradient(
                    colors: [
                        Color(red: 1.0, green: 0.76, blue: 0.56).opacity(0.30),
                        Color(red: 0.86, green: 0.48, blue: 0.34).opacity(0.24),
                        Color(red: 0.46, green: 0.22, blue: 0.24).opacity(0.32),
                        Color(red: 0.14, green: 0.08, blue: 0.14).opacity(0.44),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

            case .night:
                Color.clear
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // 朝・昼・夕に共通: 上部の丸い呼吸グロー
    @ViewBuilder
    private var diaryTopBreathingGlow: some View {
        let boost = phaseTopGlowBreath
        switch phase {
        case .morning:
            RadialGradient(
                colors: [
                    Color(red: 0.88, green: 0.95, blue: 1.0).opacity(0.24 + (0.12 * boost)),
                    Color(red: 0.66, green: 0.82, blue: 1.0).opacity(0.14 + (0.08 * boost)),
                    .clear
                ],
                center: .init(x: 0.5, y: 0.03),
                startRadius: 8,
                endRadius: 330 + (34 * boost)
            )
            .blendMode(.screen)
            .ignoresSafeArea()
            .allowsHitTesting(false)

        case .daytime:
            RadialGradient(
                colors: [
                    Color(red: 1.0, green: 0.98, blue: 0.90).opacity(0.18 + (0.10 * boost)),
                    Color(red: 0.84, green: 0.91, blue: 1.0).opacity(0.10 + (0.07 * boost)),
                    .clear
                ],
                center: .init(x: 0.47, y: 0.03),
                startRadius: 8,
                endRadius: 240 + (18 * boost)
            )
            .blendMode(.screen)
            .ignoresSafeArea()
            .allowsHitTesting(false)

        case .evening:
            RadialGradient(
                colors: [
                    Color(red: 1.0, green: 0.86, blue: 0.70).opacity(0.28 + (0.12 * boost)),
                    Color(red: 1.0, green: 0.66, blue: 0.45).opacity(0.16 + (0.08 * boost)),
                    .clear
                ],
                center: .init(x: 0.5, y: 0.03),
                startRadius: 8,
                endRadius: 330 + (34 * boost)
            )
            .blendMode(.screen)
            .ignoresSafeArea()
            .allowsHitTesting(false)

        case .night:
            RadialGradient(
                colors: [
                    Color(red: 0.98, green: 0.99, blue: 1.0).opacity(0.62 + (0.22 * boost)),
                    Color(red: 0.78, green: 0.86, blue: 1.0).opacity(0.34 + (0.12 * boost)),
                    Color(red: 0.48, green: 0.62, blue: 0.92).opacity(0.14 + (0.07 * boost)),
                    .clear
                ],
                center: .init(x: 0.5, y: 0.01),
                startRadius: 6,
                endRadius: 420 + (74 * boost)
            )
            .blur(radius: 4.4)
            .blendMode(.screen)
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    // 朝専用: 地平線のごく薄い朝焼けバンド
    private var diaryMorningDawnBand: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let pulse = (sin(t * 0.22) + 1.0) / 2.0
            let a1 = 0.10 + pulse * 0.04
            let a2 = 0.06 + pulse * 0.03

            LinearGradient(
                colors: [
                    .clear,
                    Color(red: 1.0, green: 0.78, blue: 0.64).opacity(a1),
                    Color(red: 1.0, green: 0.64, blue: 0.56).opacity(a2),
                    .clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 170)
            .frame(maxHeight: .infinity, alignment: .bottom)
            .blur(radius: 8)
            .blendMode(.screen)
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    // 昼専用: 木漏れ日っぽい影（輪郭を保ちつつゆっくり動く）
    private var diaryDaytimeLeafShadow: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let baseA = 0.24 + 0.08 * ((sin(t * 0.24) + 1.0) / 2.0)
                let shadows: [(x: CGFloat, y: CGFloat, rx: CGFloat, ry: CGFloat, speed: Double, ph: Double)] = [
                    (0.08, 0.14, 0.20, 0.07, 0.12, 0.2),
                    (0.28, 0.16, 0.18, 0.06, 0.10, 1.3),
                    (0.46, 0.15, 0.22, 0.07, 0.11, 2.7),
                    (0.64, 0.18, 0.18, 0.06, 0.12, 4.0),
                    (0.84, 0.17, 0.20, 0.07, 0.10, 5.3),
                    (0.20, 0.30, 0.20, 0.07, 0.08, 3.4),
                    (0.42, 0.32, 0.22, 0.08, 0.09, 4.7),
                    (0.68, 0.30, 0.20, 0.07, 0.08, 6.0),
                ]
                for s in shadows {
                    let dx = CGFloat(sin(t * s.speed + s.ph)) * size.width * 0.022
                    let dy = CGFloat(cos(t * (s.speed * 0.9) + s.ph)) * size.height * 0.012
                    let cx = size.width * s.x + dx
                    let cy = size.height * s.y + dy
                    let rx = size.width * s.rx
                    let ry = size.height * s.ry
                    let rect = CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2)
                    ctx.fill(
                        Path(ellipseIn: rect),
                        with: .radialGradient(
                            Gradient(colors: [
                                Color.black.opacity(baseA),
                                Color.black.opacity(baseA * 0.84),
                                .clear
                            ]),
                            center: CGPoint(x: cx, y: cy),
                            startRadius: 0,
                            endRadius: max(rx, ry)
                        )
                    )
                }
            }
            .blur(radius: 2.4)
            .blendMode(.multiply)
            .opacity(0.86)
            .mask(
                LinearGradient(
                    colors: [
                        .black.opacity(1.0),
                        .black.opacity(0.96),
                        .black.opacity(0.62),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    // 朝専用: 薄い空気の流れ（霧の層がゆっくり漂う）
    private var diaryMorningAirFlow: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                // 横長の霧帯を重ねて、朝の「薄く伸びる」見え方を作る
                let cyBase = size.height * morningFogSeedY
                let bands: [(xSeed: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, speed: Double, ph: Double, a: Double)] = [
                    (morningFogSeedX1, cyBase - size.height * 0.03, size.width * 1.08, size.height * 0.12, 0.050, 0.2, 0.15),
                    (morningFogSeedX2, cyBase + size.height * 0.02, size.width * 1.14, size.height * 0.11, 0.045, 1.1, 0.13),
                    (morningFogSeedX3, cyBase + size.height * 0.06, size.width * 1.00, size.height * 0.10, 0.056, 2.0, 0.12),
                    ((morningFogSeedX1 + morningFogSeedX3) * 0.5, cyBase + size.height * 0.09, size.width * 1.20, size.height * 0.10, 0.040, 2.8, 0.10),
                ]
                for b in bands {
                    let cx = size.width * b.xSeed + CGFloat(sin(t * b.speed + b.ph)) * size.width * 0.06
                    let y = b.y + CGFloat(cos(t * (b.speed * 0.8) + b.ph)) * size.height * 0.012
                    let rect = CGRect(x: cx - b.w * 0.5, y: y - b.h * 0.5, width: b.w, height: b.h)
                    ctx.fill(
                        Path(ellipseIn: rect),
                        with: .radialGradient(
                            Gradient(colors: [
                                Color(red: 0.86, green: 0.94, blue: 1.0).opacity(b.a),
                                Color(red: 0.76, green: 0.88, blue: 0.98).opacity(b.a * 0.55),
                                .clear
                            ]),
                            center: CGPoint(x: cx, y: y),
                            startRadius: 0,
                            endRadius: b.w * 0.52
                        )
                    )
                }
            }
            .blur(radius: 20)
            .blendMode(.screen)
            .opacity(0.80)
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    // ── 昼専用: 広角の光の筋（ランダム入射角） ──
    @State private var daytimeBeamBreath: Double = 0
    // 起動時に決まるランダム入射角パラメータ（左右どちらからでも差し込む）
    // 傾きの方向と大きさ
    @State private var beamSeedTilt: CGFloat = {
        let magnitude = CGFloat.random(in: 0.08...0.22)
        return Bool.random() ? magnitude : -magnitude
    }()
    // 入射口の中心X（傾き方向を考慮して画面内に収まるよう調整）
    @State private var beamSeedX: CGFloat = CGFloat.random(in: 0.30...0.70)

    private var diaryDaytimeSunbeam: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Canvas { ctx, size in
                // 光の幅（画面幅の30%程度）
                let halfBeam: CGFloat = 0.15
                // 入射口（上端）をクランプ
                let topLeft  = max(0, w * (beamSeedX - halfBeam))
                let topRight = min(w, w * (beamSeedX + halfBeam))
                // 出口（下端）をクランプ
                let botCenter = beamSeedX - beamSeedTilt
                let botLeft  = max(0, w * (botCenter - halfBeam * 1.3))
                let botRight = min(w, w * (botCenter + halfBeam * 1.3))
                let opacity = 0.35 + 0.04 * daytimeBeamBreath

                var beam = Path()
                beam.move(to: CGPoint(x: topLeft, y: 0))
                beam.addLine(to: CGPoint(x: topRight, y: 0))
                beam.addLine(to: CGPoint(x: botRight, y: h))
                beam.addLine(to: CGPoint(x: botLeft, y: h))
                beam.closeSubpath()

                ctx.opacity = opacity
                ctx.fill(beam, with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 1.0, green: 0.97, blue: 0.88).opacity(0.92),
                        Color(red: 0.97, green: 0.94, blue: 0.85).opacity(0.55),
                        Color(red: 0.92, green: 0.90, blue: 0.82).opacity(0.18),
                    ]),
                    startPoint: CGPoint(x: w * beamSeedX, y: 0),
                    endPoint: CGPoint(x: w * botCenter, y: h)
                ))

                // 光の中心をさらに明るく
                let coreInset: CGFloat = w * 0.05
                var core = Path()
                core.move(to: CGPoint(x: topLeft + coreInset, y: 0))
                core.addLine(to: CGPoint(x: topRight - coreInset, y: 0))
                core.addLine(to: CGPoint(x: botRight - coreInset * 1.2, y: h))
                core.addLine(to: CGPoint(x: botLeft + coreInset * 1.2, y: h))
                core.closeSubpath()

                ctx.opacity = 0.22 + 0.03 * daytimeBeamBreath
                ctx.fill(core, with: .color(.white))
            }
            .frame(width: w, height: h)
            .blur(radius: 24)
            .blendMode(.screen)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeInOut(duration: 8.0).repeatForever(autoreverses: true)) {
                daytimeBeamBreath = 1.0
            }
        }
    }

    // ── 昼専用: ダストパーティクル（光の中を塵が漂う） ──
    private var diaryDaytimeDustParticles: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let w = size.width
                let h = size.height

                let count = 50
                for i in 0..<count {
                    let seed = Double(i) / Double(count)
                    let speed = 0.04 + seed.truncatingRemainder(dividingBy: 0.13)
                    let pSize: CGFloat = CGFloat(1.0 + sin(seed * 47) * 1.4 + 0.8)

                    // 上から下へゆっくり落下
                    let rawY = (seed + t * speed * 0.10).truncatingRemainder(dividingBy: 1.0)
                    let yPos = rawY * h * 1.2 - h * 0.1

                    // 画面全体に分布
                    let xRatio = (sin(seed * 73.0 + 0.5) * 0.5 + 0.5)
                    let sway = sin(t * speed * 1.8 + seed * 50) * w * 0.025
                    let xPos = xRatio * w + sway

                    // 明滅
                    let flicker = 0.5 + 0.5 * sin(t * 1.4 + seed * 30)
                    let brightness = (0.35 + sin(seed * 23) * 0.25) * flicker

                    guard brightness > 0.06 else { continue }

                    let rect = CGRect(
                        x: xPos - pSize * 0.5,
                        y: yPos - pSize * 0.5,
                        width: pSize,
                        height: pSize
                    )
                    let color = Color(
                        red: 1.0,
                        green: 0.95 + 0.05 * sin(seed * 11),
                        blue: 0.85 + 0.10 * sin(seed * 7)
                    ).opacity(brightness)

                    ctx.fill(Circle().path(in: rect), with: .color(color))
                }
            }
            .blendMode(.screen)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // 夕方専用: 固定の斜光（現実寄り）
    private var diaryEveningSunbeams: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let beams: [(x: CGFloat, w: CGFloat, a: Double, tilt: CGFloat, phase: Double)] = [
                    (
                        size.width * eveningBeamXRatio,
                        size.width * eveningBeamWidthRatio,
                        eveningBeamAlphaBase,
                        size.width * eveningBeamTiltRatio,
                        eveningBeamPhase
                    ),
                ]
                for b in beams {
                    // 位置は固定。空気の揺らぎとして光量のみゆっくり変化
                    let pulse = (sin(t * 0.24 + b.phase) + 1.0) / 2.0
                    let alpha = b.a * (0.62 + pulse * 0.86) // 明暗コントラスト強め
                    var path = Path()
                    let topY: CGFloat = -40
                    let bottomY: CGFloat = size.height + 40
                    let x = b.x
                    // 上側より下側を右へずらして「斜め入射」を作る
                    path.move(to: CGPoint(x: x - b.w * 0.5, y: topY))
                    path.addLine(to: CGPoint(x: x + b.w * 0.5, y: topY))
                    path.addLine(to: CGPoint(x: x + b.w * 0.65 + b.tilt, y: bottomY))
                    path.addLine(to: CGPoint(x: x - b.w * 1.15 + b.tilt, y: bottomY))
                    path.closeSubpath()
                    ctx.fill(
                        path,
                        with: .linearGradient(
                            Gradient(colors: [
                                Color(red: 1.0, green: 0.80, blue: 0.58).opacity(alpha),
                                Color(red: 1.0, green: 0.66, blue: 0.44).opacity(alpha * 0.72),
                                .clear
                            ]),
                            startPoint: CGPoint(x: x - b.w * 0.25, y: topY),
                            endPoint: CGPoint(x: x + b.tilt + b.w * 0.25, y: bottomY)
                        )
                    )
                }
            }
        }
        .blendMode(.screen)
        .blur(radius: 4.5)
        .opacity(0.94)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // 夕方専用: 空気中の微粒子（ダスト）
    private var diaryEveningDustParticles: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            eveningDustCanvas(t: t)
        }
        .blendMode(.plusLighter)
        .opacity(0.98)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func eveningDustCanvas(t: TimeInterval) -> some View {
        let c1 = Color(red: 1.0, green: 0.86, blue: 0.68)
        let c2 = Color(red: 0.98, green: 0.72, blue: 0.54)
        return Canvas { ctx, size in
            let seeds = eveningDustSeeds.isEmpty ? Self.makeEveningDustSeeds(count: 170) : eveningDustSeeds
            let beamBaseX = size.width * eveningBeamXRatio
            let beamTiltX = size.width * eveningBeamTiltRatio
            let beamHalfWidth = max(1, size.width * (eveningBeamWidthRatio * 0.95))

            for s in seeds {
                let xBase = size.width * s.xSeed
                let x = xBase + sin(CGFloat(t) * s.speedX + s.phaseX) * size.width * s.wobbleX
                let travel = t * Double(s.riseSpeed) + Double(s.ySeed) * Double(size.height + 120)
                let y = size.height - CGFloat(travel.truncatingRemainder(dividingBy: Double(size.height + 120)))
                    + cos(CGFloat(t) * s.speedY + s.phaseY) * size.height * s.wobbleY

                let beamX = beamBaseX + (y / max(1, size.height)) * beamTiltX
                let dist = abs(x - beamX)
                let beamBoost = max(0, 1 - dist / max(1, beamHalfWidth))

                let pulse = (sin(CGFloat(t) * s.twinkleSpeed + s.twinklePhase) + 1) * 0.5
                let r: CGFloat = s.radiusBase + pulse * 0.9 + beamBoost * (0.40 + s.beamAffinity * 0.45)
                let alpha: CGFloat = 0.014 + pulse * 0.045 + beamBoost * (0.10 + s.beamAffinity * 0.16)
                let color = s.warmTone ? c1 : c2

                ctx.opacity = Double(alpha)
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(color))
            }
        }
    }

    private func randomizeEveningBeam() {
        let leftToRight = Bool.random()
        eveningBeamXRatio = leftToRight
            ? CGFloat.random(in: 0.14...0.34)
            : CGFloat.random(in: 0.66...0.86)
        eveningBeamWidthRatio = CGFloat.random(in: 0.15...0.24)
        eveningBeamAlphaBase = Double.random(in: 0.16...0.26)
        let tilt = CGFloat.random(in: 0.24...0.44)
        eveningBeamTiltRatio = leftToRight ? tilt : -tilt
        eveningBeamPhase = Double.random(in: 0...(2 * .pi))
    }

    private func randomizeMorningFog() {
        morningFogSeedX1 = CGFloat.random(in: 0.16...0.34)
        morningFogSeedX2 = CGFloat.random(in: 0.42...0.62)
        morningFogSeedX3 = CGFloat.random(in: 0.66...0.86)
        morningFogSeedY = CGFloat.random(in: 0.62...0.76)
    }

    private struct EveningDustSeed {
        let xSeed: CGFloat
        let ySeed: CGFloat
        let speedX: CGFloat
        let speedY: CGFloat
        let riseSpeed: CGFloat
        let wobbleX: CGFloat
        let wobbleY: CGFloat
        let phaseX: CGFloat
        let phaseY: CGFloat
        let twinkleSpeed: CGFloat
        let twinklePhase: CGFloat
        let radiusBase: CGFloat
        let beamAffinity: CGFloat
        let warmTone: Bool
    }

    private static func makeEveningDustSeeds(count: Int) -> [EveningDustSeed] {
        (0..<count).map { _ in
            EveningDustSeed(
                xSeed: CGFloat.random(in: 0.03...0.97),
                ySeed: CGFloat.random(in: 0...1),
                speedX: CGFloat.random(in: 0.14...0.29),
                speedY: CGFloat.random(in: 0.10...0.24),
                riseSpeed: CGFloat.random(in: 3.9...7.1),
                wobbleX: CGFloat.random(in: 0.006...0.024),
                wobbleY: CGFloat.random(in: 0.002...0.012),
                phaseX: CGFloat.random(in: 0...(2 * .pi)),
                phaseY: CGFloat.random(in: 0...(2 * .pi)),
                twinkleSpeed: CGFloat.random(in: 0.65...1.45),
                twinklePhase: CGFloat.random(in: 0...(2 * .pi)),
                radiusBase: CGFloat.random(in: 0.30...1.18),
                beamAffinity: CGFloat.random(in: 0.2...1.0),
                warmTone: Bool.random()
            )
        }
    }

    private func randomizeEveningDustSeeds() {
        eveningDustSeeds = Self.makeEveningDustSeeds(count: 170)
    }

    private func randomizeNightAuraJitter(count: Int = 18) {
        nightAuraXJitter = (0..<count).map { _ in CGFloat.random(in: -0.08...0.08) }
        nightAuraYJitter = (0..<count).map { _ in CGFloat.random(in: -0.10...0.10) }
        nightAuraPhaseJitter = (0..<count).map { _ in Double.random(in: 0...(2 * .pi)) }
        nightAuraSpeedJitter = (0..<count).map { _ in Double.random(in: -0.22...0.22) }
    }

    // 時間帯で色が変わるゆらゆら光
    private var flowingLightColor: Color {
        switch phase {
        case .morning: return Color(red: 0.55, green: 0.72, blue: 1.0)
        case .daytime: return Color(red: 1.0, green: 0.96, blue: 0.82)
        case .evening: return Color(red: 1.0, green: 0.55, blue: 0.20)
        case .night:   return Color(red: 1.0, green: 0.82, blue: 0.45)
        }
    }

    private typealias DriftOrb = (cx: Double, cy: Double, r: Double, driftX: Double, driftY: Double, speed: Double, ph: Double, opMin: Double, opMax: Double)

    private func driftingPreset(for phase: BubbleSNSView.DayPhase) -> (intensity: Double, orbs: [DriftOrb]) {
        switch phase {
        case .morning:
            return (
                0.55,
                [
                    (0.24, 0.20, 180, 30, 24, 0.25, 0.2, 0.03, 0.16),
                    (0.70, 0.30, 170, 26, 22, 0.20, 1.7, 0.03, 0.14),
                    (0.42, 0.62, 150, 24, 20, 0.23, 3.1, 0.02, 0.12),
                ]
            )
        case .daytime:
            return (
                0.42,
                [
                    (0.34, 0.22, 160, 22, 18, 0.20, 0.3, 0.02, 0.10),
                    (0.66, 0.50, 150, 20, 16, 0.18, 2.0, 0.02, 0.09),
                ]
            )
        case .evening:
            return (
                0.72,
                [
                    (0.20, 0.16, 190, 40, 30, 0.30, 0.0, 0.04, 0.24),
                    (0.72, 0.24, 210, 36, 28, 0.26, 1.8, 0.04, 0.22),
                    (0.32, 0.55, 175, 42, 34, 0.28, 4.0, 0.03, 0.20),
                    (0.78, 0.67, 190, 32, 36, 0.24, 0.9, 0.03, 0.22),
                ]
            )
        case .night:
            return (
                0.34,
                [
                    (0.22, 0.20, 120, 14, 12, 0.20, 0.5, 0.015, 0.060),
                    (0.52, 0.28, 136, 16, 13, 0.18, 1.8, 0.014, 0.056),
                    (0.76, 0.18, 118, 15, 11, 0.22, 3.3, 0.015, 0.060),
                    (0.34, 0.54, 108, 12, 10, 0.16, 2.6, 0.012, 0.046),
                    (0.68, 0.62, 114, 13, 11, 0.17, 4.1, 0.012, 0.048),
                ]
            )
        }
    }

    private func driftingCanvas(
        t: TimeInterval,
        c: Color,
        globalBeat: Double,
        intensity: Double,
        orbs: [DriftOrb]
    ) -> some View {
        Canvas { ctx, size in
            let beatGain = (0.74 + globalBeat * 0.54) * intensity

            for orb in orbs {
                let dx = sin(t * orb.speed + orb.ph) * orb.driftX
                let dy = cos(t * orb.speed * 0.65 + orb.ph + 1.2) * orb.driftY
                let x  = size.width * orb.cx + dx
                let y  = size.height * orb.cy + dy

                let raw = sin(t * orb.speed * 0.8 + orb.ph * 1.5)
                let pulse01 = (raw + 1.0) / 2.0  // 0…1
                let alphaBase = orb.opMin + (orb.opMax - orb.opMin) * pulse01
                let alpha = min(0.42, alphaBase * beatGain)
                let radius = orb.r * (0.94 + pulse01 * 0.08 + globalBeat * 0.04)

                let rect = CGRect(
                    x: x - radius, y: y - radius,
                    width: radius * 2, height: radius * 2
                )
                ctx.fill(
                    Path(ellipseIn: rect),
                    with: .radialGradient(
                        Gradient(colors: [
                            c.opacity(alpha),
                            c.opacity(alpha * 0.45),
                            c.opacity(alpha * 0.08),
                            .clear
                        ]),
                        center: CGPoint(x: x, y: y),
                        startRadius: 0,
                        endRadius: radius
                    )
                )
            }

            let globalAlpha = (0.020 + globalBeat * 0.042) * intensity
            let globalR = max(size.width, size.height) * (0.70 + globalBeat * 0.04)
            let globalRect = CGRect(
                x: size.width * 0.52 - globalR,
                y: size.height * 0.38 - globalR,
                width: globalR * 2,
                height: globalR * 2
            )
            ctx.fill(
                Path(ellipseIn: globalRect),
                with: .radialGradient(
                    Gradient(colors: [
                        c.opacity(globalAlpha),
                        c.opacity(globalAlpha * 0.35),
                        .clear
                    ]),
                    center: CGPoint(x: size.width * 0.52, y: size.height * 0.38),
                    startRadius: 0,
                    endRadius: globalR
                )
            )
        }
    }

    // ゆらゆら浮遊する光（鼓動が見える強さ）
    private var diaryDriftingLights: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let c = flowingLightColor
            let globalBeat = (sin(t * 1.12) + 1.0) / 2.0
            let preset = driftingPreset(for: phase)
            driftingCanvas(t: t, c: c, globalBeat: globalBeat, intensity: preset.intensity, orbs: preset.orbs)
        }
        .blendMode(.screen)
        .opacity(0.90 + pulseBrightness * 0.10)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // 夜専用: ゆらぎのある「光のカーテン」
    private var diaryNightLightCurtain: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let c = flowingLightColor
            let beat = (sin(t * 0.78) + 1.0) / 2.0

            Canvas { ctx, size in
                // 上部の柔らかな発光源
                let topGlowAlpha = 0.05 + beat * 0.05
                let topGlowR = size.width * (0.62 + beat * 0.06)
                let topRect = CGRect(
                    x: size.width * 0.5 - topGlowR,
                    y: -size.height * 0.30,
                    width: topGlowR * 2,
                    height: topGlowR * 2
                )
                ctx.fill(
                    Path(ellipseIn: topRect),
                    with: .radialGradient(
                        Gradient(colors: [
                            c.opacity(topGlowAlpha),
                            c.opacity(topGlowAlpha * 0.35),
                            .clear
                        ]),
                        center: CGPoint(x: size.width * 0.5, y: -size.height * 0.02),
                        startRadius: 0,
                        endRadius: topGlowR
                    )
                )

                // カーテン本体（縦帯）
                let bandCount = 7
                for i in 0..<bandCount {
                    let p = Double(i) / Double(max(1, bandCount - 1)) // 0...1
                    let xBase = size.width * CGFloat(0.10 + 0.80 * p)
                    let sway = sin(t * (0.36 + p * 0.22) + p * 5.5) * size.width * 0.045
                    let width = size.width * CGFloat(0.20 - p * 0.02)
                    let localPulse = (sin(t * (0.95 + p * 0.28) + p * 7.0) + 1.0) / 2.0
                    let alpha = 0.022 + 0.075 * localPulse

                    let bandRect = CGRect(
                        x: xBase + sway - width * 0.5,
                        y: -size.height * 0.08,
                        width: width,
                        height: size.height * 1.16
                    )

                    ctx.fill(
                        Path(roundedRect: bandRect, cornerRadius: width * 0.5),
                        with: .linearGradient(
                            Gradient(colors: [
                                .clear,
                                c.opacity(alpha * 0.32),
                                c.opacity(alpha),
                                c.opacity(alpha * 0.58),
                                .clear
                            ]),
                            startPoint: CGPoint(x: bandRect.midX, y: bandRect.minY),
                            endPoint: CGPoint(x: bandRect.midX, y: bandRect.maxY)
                        )
                    )
                }
            }
        }
        .blur(radius: 8.0)
        .blendMode(.screen)
        .opacity(0.24 + pulseBrightness * 0.04)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // 夜専用: 電灯の灯り（上部の灯体 + 下方向の柔らかな光だまり）
    private var diaryNightLampLight: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let warm = Color(red: 1.0, green: 0.84, blue: 0.62)

            Canvas { ctx, size in
                let flicker = (sin(t * 1.7) + sin(t * 0.93 + 1.4)) * 0.5
                let flicker01 = max(0.0, min(1.0, 0.72 + flicker * 0.18))

                let lamps: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
                    (size.width * 0.22, size.height * 0.03, min(size.width, size.height) * 0.045),
                    (size.width * 0.78, size.height * 0.04, min(size.width, size.height) * 0.042),
                ]

                for lamp in lamps {
                    // 灯体そのもの
                    let bulbRect = CGRect(
                        x: lamp.x - lamp.r,
                        y: lamp.y - lamp.r,
                        width: lamp.r * 2,
                        height: lamp.r * 2
                    )
                    ctx.fill(
                        Path(ellipseIn: bulbRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                warm.opacity(0.72 * flicker01),
                                warm.opacity(0.32 * flicker01),
                                .clear
                            ]),
                            center: CGPoint(x: lamp.x, y: lamp.y),
                            startRadius: 0,
                            endRadius: lamp.r
                        )
                    )

                    // 下方向へ伸びる柔らかな光
                    let beamWidth = size.width * 0.28
                    let beamHeight = size.height * 0.55
                    let beamRect = CGRect(
                        x: lamp.x - beamWidth * 0.5,
                        y: lamp.y - beamHeight * 0.04,
                        width: beamWidth,
                        height: beamHeight
                    )
                    ctx.fill(
                        Path(roundedRect: beamRect, cornerRadius: beamWidth * 0.45),
                        with: .linearGradient(
                            Gradient(colors: [
                                warm.opacity(0.18 * flicker01),
                                warm.opacity(0.11 * flicker01),
                                warm.opacity(0.05 * flicker01),
                                .clear
                            ]),
                            startPoint: CGPoint(x: beamRect.midX, y: beamRect.minY),
                            endPoint: CGPoint(x: beamRect.midX, y: beamRect.maxY)
                        )
                    )

                    // 地面側の光だまり
                    let poolR = size.width * 0.25
                    let poolCenter = CGPoint(x: lamp.x, y: size.height * 0.72)
                    let poolRect = CGRect(
                        x: poolCenter.x - poolR,
                        y: poolCenter.y - poolR * 0.62,
                        width: poolR * 2,
                        height: poolR * 1.24
                    )
                    ctx.fill(
                        Path(ellipseIn: poolRect),
                        with: .radialGradient(
                            Gradient(colors: [
                                warm.opacity(0.10 * flicker01),
                                warm.opacity(0.05 * flicker01),
                                .clear
                            ]),
                            center: poolCenter,
                            startRadius: 0,
                            endRadius: poolR
                        )
                    )
                }
            }
        }
        .blur(radius: 5.5)
        .blendMode(.screen)
        .opacity(0.24)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // 夜専用: 旧グラデーションは使わず、黒の透過だけに寄せる
    private var diaryNightDiveGradient: some View {
        Color.black.opacity(0.16)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // 夜専用: 幻想的な微光（淡い月光ハロー + 漂う小粒子）
    private var diaryNightFantasyAura: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let moon = Color(red: 0.72, green: 0.82, blue: 1.0)
            let mint = Color(red: 0.58, green: 0.90, blue: 0.82)
            let beat = (sin(t * 0.62) + 1.0) / 2.0

            Canvas { ctx, size in
                let haloR = max(size.width, size.height) * (0.40 + beat * 0.05)
                let haloCenter = CGPoint(x: size.width * 0.22, y: size.height * 0.08)
                let haloRect = CGRect(x: haloCenter.x - haloR, y: haloCenter.y - haloR, width: haloR * 2, height: haloR * 2)
                ctx.fill(
                    Path(ellipseIn: haloRect),
                    with: .radialGradient(
                        Gradient(colors: [
                            moon.opacity(0.07 + beat * 0.03),
                            moon.opacity(0.03),
                            .clear
                        ]),
                        center: haloCenter,
                        startRadius: 0,
                        endRadius: haloR
                    )
                )

                let count = 18
                for i in 0..<count {
                    let p = Double(i) / Double(count)
                    let baseX = size.width * CGFloat(0.08 + 0.84 * p)
                    let waveX = sin(t * (0.21 + p * 0.14) + p * 10.0) * size.width * 0.022
                    let waveY = cos(t * (0.35 + p * 0.11) + p * 13.0) * size.height * 0.020
                    let yDrift = CGFloat((t * (8.0 + p * 3.0)).truncatingRemainder(dividingBy: size.height + 120.0)) - 60.0
                    let x = baseX + waveX
                    let y = size.height - yDrift + waveY

                    let pulse = (sin(t * (1.2 + p * 0.9) + p * 22.0) + 1.0) / 2.0
                    let r = CGFloat(1.2 + pulse * 2.8)
                    let alpha = 0.05 + pulse * 0.22
                    let c = (i % 3 == 0) ? mint : moon

                    let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                    ctx.fill(
                        Path(ellipseIn: rect),
                        with: .radialGradient(
                            Gradient(colors: [
                                c.opacity(alpha),
                                c.opacity(alpha * 0.32),
                                .clear
                            ]),
                            center: CGPoint(x: x, y: y),
                            startRadius: 0,
                            endRadius: r * 4.8
                        )
                    )
                }
            }
        }
        .blendMode(.screen)
        .opacity(0.24 + pulseBrightness * 0.03)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - Content

    @ViewBuilder
    private func content(isCompact: Bool, isSE3: Bool, maxHeight: CGFloat) -> some View {
        let filterColumnWidth: CGFloat = isCompact ? 120 : 140

        VStack(spacing: 0) {
            searchBar
            diaryTagFilterBar
            HStack(spacing: 0) {
                filterColumn(isCompact: isCompact)
                    .frame(width: filterColumnWidth)
                    .padding(.top, listTopInset)

                if filter == .status {
                    StatusDashboard(
                        bubbles: bubbles,
                        likedDocIds: likedDocIds
                    )
                    .frame(maxWidth: .infinity, maxHeight: maxHeight, alignment: .top)
                // } else if filter == .villager {
                //     // 村人タブ - 村人からの一言を表示
                //     ScrollView(showsIndicators: false) {
                //         villagerMessageSection
                //             .padding(.horizontal, 10)
                //             .padding(.top, listTopInset)
                //     }
                //     .frame(maxWidth: .infinity, maxHeight: maxHeight, alignment: .top)
                } else {
                    List {
                        ForEach(groupedCache) { g in
                            HStack(spacing: 8) {
                                Text(g.title)
                                    .font(.diaryBody(12))
                                    .rpgKerningTitle()
                                    .foregroundStyle(diaryInkFaint)
                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.top, 2)
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 2, trailing: 0))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)

                            ForEach(g.items, id: \.stableKey) { b in
                                let isMine = b.isMine
                                let isLiked = (b.docId.flatMap { likedDocIds.contains($0) } ?? false)
                                let rowPhase = BubbleSNSView.DayPhase.from(b.timestamp)

                                diaryRowView(b, isMine: isMine, isLiked: isLiked, rowPhase: rowPhase)
                                .padding(.horizontal, 10)
                                .animation(nil, value: filter)
                                .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                            }
                        }

                        if hasMoreDiaryRows || hasMoreRemoteRows {
                            Button {
                                if hasMoreDiaryRows {
                                    loadMoreDiaryRows()
                                } else if hasMoreRemoteRows {
                                    onLoadMoreRemote?()
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    if isLoadingRemoteRows {
                                        ProgressView()
                                            .tint(diaryInk.opacity(0.88))
                                        Text(L.loading)
                                            .font(.roundedUI(12))
                                            .foregroundStyle(diaryInk.opacity(0.9))
                                    } else {
                                        Text(L.loadMore)
                                            .font(.roundedUI(12))
                                            .foregroundStyle(diaryInk.opacity(0.9))
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                        }

                        Color.clear
                            .frame(height: 1)
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(Color.clear)
                    .id(filter)
                    .transaction { $0.animation = nil }
                    .frame(maxWidth: .infinity, maxHeight: maxHeight, alignment: .topLeading)
                }
            }
            .padding(.top, -diaryTagDividerOverlap)
            .overlay {
                GeometryReader { geo in
                    let dividerX = filterColumnWidth - (diaryTagDividerThickness / 2)
                    let lineY = diaryTagDividerThickness / 2
                    let lineBleed: CGFloat = 10

                    Path { path in
                        path.move(to: CGPoint(x: -lineBleed, y: lineY))
                        path.addLine(to: CGPoint(x: geo.size.width + lineBleed, y: lineY))

                        path.move(to: CGPoint(x: dividerX, y: lineY))
                        path.addLine(to: CGPoint(x: dividerX, y: geo.size.height + diaryTagDividerOverlap))
                    }
                    .stroke(diaryInk.opacity(0.84), lineWidth: diaryTagDividerThickness)
                }
            }
            .frame(maxHeight: maxHeight)
            .clipped()
            .simultaneousGesture(
                TapGesture().onEnded {
                    if isSearchFocused { dismissKeyboard() }
                }
            )
        }
    }

    private let diaryTagDividerOverlap: CGFloat = 4
    private let diaryTagDividerThickness: CGFloat = 1

    /// タグチップの推定幅（行分割用）
    private func estimateChipWidth(_ title: String) -> CGFloat {
        let isAscii = title.unicodeScalars.allSatisfy { $0.value < 128 }
        let charW: CGFloat = isAscii ? 7 : 11
        return CGFloat(title.count) * charW + 24 + 2 // padding + stroke
    }

    private func unifiedSelectionText(_ selected: Bool) -> Color {
        .white.opacity(selected ? 1.0 : 0.78)
    }

    private func unifiedSelectionFill(_ selected: Bool) -> Color {
        Color.white.opacity(selected ? 0.34 : 0.08)
    }

    private func unifiedSelectionStroke(_ selected: Bool) -> Color {
        Color.white.opacity(selected ? 0.88 : 0.14)
    }

    private func unifiedSelectionShadow(_ selected: Bool) -> Color {
        Color.white.opacity(selected ? 0.18 : 0.0)
    }

    private func diaryTagRows(
        tags: [String],
        availableWidth: CGFloat
    ) -> [[Int]] {
        let maxW = max(availableWidth - 20, 120)
        let spacing: CGFloat = 8
        let allLabel = L.allTags
        let titles: [String] = [allLabel] + tags

        var result: [[Int]] = [[]]
        var curW: CGFloat = 0
        for i in titles.indices {
            let w = estimateChipWidth(titles[i])
            if curW + w > maxW && !result[result.count - 1].isEmpty {
                result.append([])
                curW = 0
            }
            result[result.count - 1].append(i)
            curW += w + spacing
        }
        return result
    }

    private func diaryTagBarHeight(for availableWidth: CGFloat) -> CGFloat {
        let tags = cachedDiaryTags
        let rows = diaryTagRows(tags: tags, availableWidth: availableWidth)
        let normalRowCount = min(4, rows.count)
        let hasOverflowRow = rows.count > 4
        let visibleRowCount = normalRowCount + (hasOverflowRow ? 1 : 0)

        let chipH: CGFloat = 30
        let spacing: CGFloat = 8
        let labelH: CGFloat = 20
        let dividerH: CGFloat = diaryTagDividerThickness
        let topPad: CGFloat = 6
        let bottomPad: CGFloat = 2
        return topPad + labelH + spacing + CGFloat(visibleRowCount) * chipH + CGFloat(max(visibleRowCount - 1, 0)) * spacing + dividerH + bottomPad
    }

    private var diaryTagFilterBar: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 8

            let allLabel = L.allTags
            let tags = cachedDiaryTags

            let rows = diaryTagRows(
                tags: tags,
                availableWidth: geo.size.width
            )

            let normalRows = Array(rows.prefix(4))
            let overflowIndices = rows.dropFirst(4).flatMap { $0 }

            ZStack(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L.tagsLabel)
                        .font(.roundedUI(11))
                        .foregroundStyle(diaryInkSoft)
                        .padding(.leading, 10)

                    ForEach(normalRows.indices, id: \.self) { rowIdx in
                        HStack(spacing: spacing) {
                            ForEach(normalRows[rowIdx], id: \.self) { i in
                                diaryTagChipByIndex(i, tags: tags, allLabel: allLabel)
                            }
                        }
                        .padding(.horizontal, 10)
                    }

                    if !overflowIndices.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: spacing) {
                                ForEach(overflowIndices, id: \.self) { i in
                                    diaryTagChipByIndex(i, tags: tags, allLabel: allLabel)
                                }
                            }
                            .padding(.horizontal, 10)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 6)
                .padding(.bottom, 2)
            }
        }
        .frame(height: diaryTagBarHeight(for: min(680, UIScreen.main.bounds.width - 32)))
    }

    /// タグバーの推定高さ（GeometryReaderに必要）
    private var diaryTagBarEstimatedHeight: CGFloat {
        diaryTagBarHeight(for: min(680, UIScreen.main.bounds.width - 32))
    }

    /// インデックスからタグチップビューを返す
    @ViewBuilder
    private func diaryTagChipByIndex(_ i: Int, tags: [String], allLabel: String) -> some View {
        if i == 0 {
            diaryFilterChip(
                title: allLabel,
                selected: selectedTagFilters.isEmpty
            ) {
                selectedTagFilters.removeAll()
            }
        } else {
            let tag = tags[i - 1]
            let selected = selectedTagFilters.contains(tag)
            diaryFilterChip(title: tag, selected: selected, onDelete: {
                selectedTagFilters.remove(tag)
                tagStore.removeFromLibrary(tag)
            }) {
                if selected {
                    selectedTagFilters.remove(tag)
                } else {
                    selectedTagFilters.insert(tag)
                }
            }
        }
    }

    @ViewBuilder
    private func diaryFilterChip(title: String, selected: Bool, isPrivate: Bool = false, onDelete: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.roundedUI(11))
                .fontWeight(selected ? .bold : .regular)
                .foregroundStyle(selected ? Color.white : diaryInkSoft)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Capsule(style: .continuous)
                        .fill(selected ? unifiedSelectionFill(true) : Color.white.opacity(isPrivate ? 0.035 : 0.05))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(selected ? unifiedSelectionStroke(true) : diaryInk.opacity(isPrivate ? 0.10 : 0.12), lineWidth: selected ? 1.25 : 0.8)
                )
                .shadow(color: unifiedSelectionShadow(selected), radius: 10, y: 0)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Label(L.deleteTag, systemImage: "trash")
                }
            }
        }
    }

    // MARK: - Subviews

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(diaryInk.opacity(0.9))
            TextField("", text: $searchQuery)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .foregroundStyle(diaryInk)
                .focused($isSearchFocused)
            if !searchQuery.isEmpty {
                Button { searchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(diaryInk.opacity(0.9))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.white.opacity(0.12), lineWidth: 0.8)
                )
        )
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    // === 昨日のあなたに一言セクション ===
    // === 村人AIからの一言セクション === (一時コメントアウト)
    /*
    @ViewBuilder
    private var villagerMessageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            // ヘッダー
            HStack(spacing: 8) {
                Image(systemName: "theatermasks.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, .white.opacity(0.7)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                Text(L.villagerWords)
                    .font(.rpgTitle(12))
                    .rpgKerningTitle()
                    .foregroundStyle(.white)
            }

            // 村人のコメントカード
            VStack(alignment: .leading, spacing: 8) {
                if todayPosts.isEmpty {
                    // 今日の投稿がない場合
                    HStack(alignment: .top, spacing: 10) {
                        Text("💭")
                            .font(.system(size: 16))
                        Text(L.noPostToday)
                            .font(.roundedUI(13))
                            .foregroundStyle(.white.opacity(0.8))
                            .lineSpacing(4)
                    }
                } else {
                    // 今日の投稿がある場合 - 村人AIの感想
                    HStack(alignment: .top, spacing: 10) {
                        Text("💬")
                            .font(.system(size: 16))
                        Text(generateVillagerComment())
                            .font(.roundedUI(13))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineSpacing(4)
                    }
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.08),
                                Color.white.opacity(0.04)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.15), lineWidth: 1)
            )
        }
    }

    // 村人AIのコメント生成
    private func generateVillagerComment() -> String {
        let count = todayPosts.count
        let latestMessage = todayPosts.first?.message ?? ""

        // 投稿数に応じたコメント
        let countComments: [String]
        if count == 1 {
            countComments = [
                "今日最初のつぶやきだね。",
                "ふむふむ、今日も始まったね。",
                "おや、今日の一言目かい。"
            ]
        } else if count <= 3 {
            countComments = [
                "今日は\(count)回つぶやいてるね。",
                "\(count)つ目のつぶやきか。",
                "ぼちぼち泡が増えてきたね。"
            ]
        } else {
            countComments = [
                "今日はよくつぶやいてるね！\(count)回も！",
                "たくさん泡を流してるね〜。",
                "賑やかな一日だね！"
            ]
        }

        // メッセージの内容に応じた反応
        let contentReactions: [String]
        if latestMessage.contains("疲") || latestMessage.contains("眠") || latestMessage.contains("だるい") {
            contentReactions = [
                "無理しないでね。",
                "ゆっくり休むのも大事だよ。",
                "お疲れさま。"
            ]
        } else if latestMessage.contains("嬉") || latestMessage.contains("楽") || latestMessage.contains("！") {
            contentReactions = [
                "いい感じだね！",
                "その調子！",
                "なんだか楽しそう。"
            ]
        } else if latestMessage.contains("?") || latestMessage.contains("？") {
            contentReactions = [
                "答えは泡の中にあるかもね。",
                "考え事かい？",
                "ゆっくり考えてみるといいよ。"
            ]
        } else {
            contentReactions = [
                "ふむふむ、なるほどね。",
                "いい泡だね。",
                "気持ちが伝わってくるよ。",
                "そういう日もあるよね。"
            ]
        }

        // ランダムに組み合わせ（日付をシードにして同じ日は同じコメント）
        let daySeed = Calendar.current.component(.day, from: Date()) + Calendar.current.component(.hour, from: Date())
        let countComment = countComments[daySeed % countComments.count]
        let reaction = contentReactions[(daySeed + count) % contentReactions.count]

        return "\(countComment)\(reaction)"
    }
    */

    private func formatTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: L.dateLocaleId)
        formatter.dateFormat = L.timeFormat
        return formatter.string(from: date)
    }

    private func refreshDiaryTags() {
        cachedDiaryTags = computedDiaryTags
    }

    private var computedDiaryTags: [String] {
        // 表示順は「ライブラリへ追加した順」で固定。投稿削除等で順序が変動しないよう、
        // 使用頻度ソートをやめて安定化させる。
        let hiddenIds = HiddenPostsManager.getHiddenIds()
        let tombstoned = tagStore.deletedTags
        let visible = bubbles
            .filter { bubble in
                bubble.isMine
            }
            .filter { bubble in
                guard let docId = bubble.docId else { return true }
                return !hiddenIds.contains(docId)
            }

        // 表示候補に「実際に投稿に付いているタグ」を集める。
        // 削除済み (トゥームストーン) のタグは絶対に表示しない（同期失敗や他端末起因の取りこぼし防御）
        var inUse: Set<String> = []
        for bubble in visible {
            var tags = bubble.tags
            if let docId = bubble.docId {
                tags.append(contentsOf: tagStore.tags(for: docId))
            }
            tags.removeAll { tombstoned.contains($0) }
            inUse.formUnion(tags)
        }
        // ライブラリの追加順を尊重しつつ、実際に使われているタグだけ返す
        return tagStore.library.filter { inUse.contains($0) }
    }

    // 軌跡タブは一時的に非表示（コードは残す）
    private let filterOrder: [DiaryFilter] = [.all, .mine, .liked, .morning, .daytime, .evening, .night] // .villager は一時コメントアウト

    private var filterFontSize: CGFloat {
        let width = UIScreen.main.bounds.width
        return width <= 375 ? 10 : 12
    }

    @ViewBuilder
    private func filterColumn(isCompact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(filterOrder, id: \.self) { f in
                Button {
                    SFXManager.shared.playMenuClick2()
                    filter = f
                    UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                } label: {
                    HStack(spacing: 8) {
                        if filter == f {
                            CursorIndicator()
                                .frame(width: 16, height: 16, alignment: .leading)
                        }

                        Image(systemName: f.icon)
                            .imageScale(.medium)
                            .foregroundStyle(filter == f ? diaryInk : diaryInkSoft)
                            .frame(width: 18, alignment: .center)

                        Text(f.displayName)
                            .font(.roundedUI(filterFontSize))
                            .foregroundStyle(filter == f ? diaryInk : diaryInkSoft)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 10)
                }
                .buttonStyle(.plain)
            }

            if let d = selectedDate {
                GlowDivider().padding(.top, 4)
                HStack(spacing: 6) {
                    Image(systemName: "calendar")
                        .imageScale(.small)
                        .foregroundStyle(diaryInk.opacity(0.9))
                    Text(Self.mediumDateFormatter.string(from: d))
                        .font(.roundedUI(11))
                        .monospacedDigit()
                        .foregroundStyle(diaryInk.opacity(0.9))
                    Spacer()
                    Button {
                        withAnimation { selectedDate = nil }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .imageScale(.small)
                            .foregroundStyle(diaryInk.opacity(0.9))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func sectionsView(for groups: [GroupedDay]) -> some View {
        ForEach(groups) { g in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(g.title)
                        .font(.diaryBody(12))
                        .rpgKerningTitle()
                        .foregroundStyle(diaryInkFaint)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)

                ForEach(g.items, id: \.stableKey) { b in
                    let isMine  = b.isMine
                    let isLiked = (b.docId.flatMap { likedDocIds.contains($0) } ?? false)
                    let rowPhase = BubbleSNSView.DayPhase.from(b.timestamp)

                    diaryRowView(b, isMine: isMine, isLiked: isLiked, rowPhase: rowPhase)
                    .padding(.horizontal, 10)
                    .animation(nil, value: filter)
                }
            }
            .padding(.bottom, 10)
        }
    }

    // MARK: - Helpers

    private func dismissKeyboard() {
        isSearchFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
    }

    private func dismissKeyboardThenCloseOverlay() {
        guard showDiaryOverlay else { return }
        SFXManager.shared.playMenuClose()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) {
            showDiaryOverlay = false
        }
        DispatchQueue.main.async {
            dismissKeyboard()
        }
    }

    
}// MARK: - 補助

private struct GroupedDay: Identifiable {
    let date: Date
    let title: String
    var items: [Bubble]
    var id: Date { date }
}

private extension View {
    @ViewBuilder
    func applyIfAvailableiOS17<T: View>(_ transform: (Self) -> T) -> some View {
        if #available(iOS 17.0, *) { transform(self) } else { self }
    }
}

// Detents を iOS バージョン別に付与
private struct DetentsModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content
                .presentationDetents([.medium, .height(420), .large])
                .presentationBackground(.ultraThinMaterial)
        } else {
            content
                .presentationDetents([.medium, .large])
        }
    }
}
// MARK: - CalendarPopup（中央ポップアップのミニウィンドウ）
// MARK: - CalendarPopup（中央ポップアップのミニウィンドウ）
private struct CalendarPopup: View {
    @Binding var tempDate: Date
    var onClear: () -> Void
    var onApply: () -> Void
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            
            // カレンダー（グラフィカル）— 伸縮しない固定表示
            ZStack {                       // 固定サイズの“器”
                Color.clear.frame(height: 320)

                DatePicker("", selection: $tempDate, displayedComponents: [.date])
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .tint(.blue)
                    .frame(height: 320)              // ★ 高さ固定
                    .frame(width: 320)
                    .clipped()                       // はみ出し防止
            }
            // ★ 選択でレイアウトが揺れないようにアニメ無効化
            .transaction { $0.animation = nil }       // iOS 16+
            .animation(nil, value: tempDate)

            // フッタ：左下 解除 / 右下 検索
            HStack {
                Button(action: onClear) {
                    HStack(spacing: 6) {
                        Image(systemName: "xmark.circle")
                        Text(L.remove)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 14)
                    .background(Color.gray.opacity(0.15), in: Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                Button(action: onApply) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                        Text(L.search).fontWeight(.semibold)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 18)
                    .background(Color.blue, in: Capsule())
                    .foregroundColor(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: 360)              // 横幅コンパクト
        .frame(minHeight: 280)             // 縦も小さめに
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white)         // 背景を真っ白に
        )
        .shadow(radius: 18)
        .padding(20)
    }
}
// MARK: - 安定カレンダー（縮み防止）

struct StableCalendar: View {
    @Binding var date: Date

    var body: some View {
        DatePicker(
            "日付を選択",
            selection: $date,
            displayedComponents: [.date]
        )
        .datePickerStyle(.graphical)
        .labelsHidden()
        .tint(.blue)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
    }
}

// MARK: - 行表示（フル実装）

// MARK: - 行表示（フル実装）

private struct DiaryListRow: View {
    let bubble: Bubble
    let isLiked: Bool
    let selected: Bool
    let onTap: () -> Void
    var phase: BubbleSNSView.DayPhase = .from()

    // 自分の投稿向け
    var onEdit: ((Bubble) -> Void)? = nil
    var onDelete: (() -> Void)? = nil
    var onTogglePrivate: ((Bubble) -> Void)? = nil
    // 他人投稿の「お気に入り解除」用（isLiked のとき有効）
    var onUnlike: (() -> Void)? = nil
    // 他人投稿の「通報」用
    var onReport: ((Bubble) -> Void)? = nil
    // 他人投稿の「ブロック」用
    var onBlock: ((Bubble) -> Void)? = nil
    @State private var expanded: Bool = false

    private var phaseIcon: String {
        switch phase {
        case .morning: return "sunrise.fill"
        case .daytime: return "sun.max.fill"
        case .evening: return "sunset.fill"
        case .night:   return "moon.stars.fill"
        }
    }

    private var phaseAccentColor: Color {
        switch phase {
        case .morning: return Color(red: 0.70, green: 0.82, blue: 1.0)
        case .daytime: return Color(red: 0.93, green: 0.95, blue: 1.0)
        case .evening: return Color(red: 1.0, green: 0.78, blue: 0.58)
        case .night:   return Color(red: 0.68, green: 0.76, blue: 1.0)
        }
    }

    private var rowTextColor: Color {
        .white
    }

    private var mineLabelColor: Color {
        Color.white.opacity(0.85)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {

                    // 本文（タップで展開/折りたたみ）
                    ZStack(alignment: .bottomTrailing) {
                        Text(bubble.message)
                            .font(.diaryBody(12))          // 丸ゴで柔らかく
                            .diaryKerningBody()
                            .foregroundStyle(rowTextColor)
                            .lineLimit(expanded ? nil : 3)
                            .truncationMode(.tail)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity) // iOS17+
                            .highPriorityGesture(
                                TapGesture().onEnded {
                                    withAnimation(.snappy(duration: 0.22, extraBounce: 0)) {
                                        expanded.toggle()
                                    }
                                }
                            )
                            .padding(.trailing, 8)
                    }

                    // タグ表示（自分のバブルのみ）
                    if bubble.isMine && !bubble.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(bubble.tags, id: \.self) { tag in
                                    Text(tag)
                                        .font(.roundedUI(9))
                                        .foregroundStyle(.white.opacity(0.86))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(Color.white.opacity(0.08))
                                        )
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                                        )
                                }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Image(systemName: phaseIcon)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(phaseAccentColor)
                            .frame(width: 16, height: 16)
                            .background(phaseAccentColor.opacity(0.16), in: Circle())

                        Text(formattedDate2(from: bubble.timestamp))
                            .font(.roundedUI(9))
                            .monospacedDigit()
                            .foregroundStyle(phaseAccentColor.opacity(0.92))

                        if isLiked {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Color.yellow.opacity(0.95))
                        }

                        if bubble.isMine {
                            HStack(spacing: 4) {
                                Image(systemName: "person.fill")
                                    .font(.system(size: 8.5, weight: .regular))
                                Text(L.me)
                                    .lineLimit(1)
                            }
                            .font(.roundedUI(9))
                            .foregroundStyle(mineLabelColor)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)
                        }

                        if bubble.isPrivate {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.60))
                        }

                        Spacer(minLength: 0)

                        // 右端の「…」メニュー
                        Menu {
                            if bubble.isMine {
                                if let onEdit {
                                    Button(L.edit, systemImage: "pencil") { onEdit(bubble) }
                                }
                                if let onTogglePrivate {
                                    Button {
                                        onTogglePrivate(bubble)
                                    } label: {
                                        Label(
                                            bubble.isPrivate
                                                ? L.makePublic
                                                : L.makePrivate,
                                            systemImage: bubble.isPrivate ? "lock.open" : "lock.fill"
                                        )
                                    }
                                }
                                if let onDelete {
                                    Button(role: .destructive) {
                                        onDelete()
                                    } label: {
                                        Label(L.delete, systemImage: "trash")
                                    }
                                }
                            } else {
                                if isLiked, let onUnlike {
                                    Button(role: .destructive) {
                                        onUnlike()
                                    } label: {
                                        Label(L.unlike, systemImage: "star.slash")
                                    }
                                }
                                // 通報ボタン
                                if let onReport {
                                    Button {
                                        onReport(bubble)
                                    } label: {
                                        Label(L.report, systemImage: "exclamationmark.triangle")
                                    }
                                }
                                // ブロックボタン
                                if let onBlock {
                                    Button(role: .destructive) {
                                        onBlock(bubble)
                                    } label: {
                                        Label(L.blockUser, systemImage: "hand.raised")
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .imageScale(.medium)
                                .foregroundColor(rowTextColor)
                                .padding(6)
                        }
                        .menuIndicator(.hidden)
                        .buttonStyle(.plain)
                    }
            }
            .padding(.vertical, 8)
        }
        .padding(10)
        .liquidGlassRow(phaseStyle: BubbleSNSView.DiaryPhaseStyle.from(phase))
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .animation(.snappy(duration: 0.22, extraBounce: 0), value: expanded)

        // ⛔️ contextMenu は使わない
    }
}


// ★ 今日の日付ヘッダー横の小さい浮遊泡
private struct TodayBubbles: View {
    private let phases: [Double] = [0.0, 1.6, 3.1]
    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { i in
                    let y = CGFloat(sin(t * 2.0 + phases[i])) * 2.4
                    let x = CGFloat(cos(t * 1.2 + phases[i])) * 1.2
                    Circle()
                        .fill(.white.opacity(0.45))
                        .frame(width: i == 1 ? 5 : 3.5, height: i == 1 ? 5 : 3.5)
                        .offset(x: x, y: y)
                }
            }
        }
    }
}

func formatYear(from date: Date) -> String {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy"
    return formatter.string(from: date)
}

// MARK: - メニュー（RPG窓＆透過背景版 / 朝・昼・夕・夜プレビュー対応）
import SwiftUI
import UIKit

struct CustomMenuView: View {
    private enum ExpandedSection: Hashable {
        case shapes
        case colors
        case backgrounds
    }

    @Binding var showMenu: Bool
    @Binding var shapeType: ShapeType
    @Binding var backgroundType: BackgroundType
    @Binding var selectedBubbleColors: Set<BubbleColor>
    @Binding var isRandomShape: Bool
    @Binding var isRandomBackground: Bool
    @ObservedObject var rewardedAdManager: RewardedAdManager

    @Namespace private var animation
    @AppStorage(DefaultsKey.themeAccent) private var themeAccentRaw: String = ThemeAccent.black.rawValue
    @State private var showTheme = false
    @State private var expandedSection: ExpandedSection? = nil
    @State private var showSubscribeAlert = false
    @EnvironmentObject var premiumStatus: PremiumStatus
    @State private var showPaywall = false
    var body: some View {
        let isPremium = premiumStatus.isPremium
        ZStack {
            // 背景：透過率を上げて後ろのメイン画面が透けて見える
            SharedOverlayBackdrop {
                EmptyView()
            }
                .onTapGesture { close() }

            GeometryReader { geo in
                let panelWidth  = min(680, geo.size.width - 32)
                let panelHeight = geo.size.height   // ← DiaryOverlayView と同じ

                VStack(spacing: 14) {
                    RPGWindow(
                        title: L.designTitle,
                        contentScrimOpacity: 0.0,
                        trailing: { CloseButton(action: close) },
                        content: {
                            ScrollView(showsIndicators: false) {
                                VStack(spacing: 12) {
                                    // ===== 形 =====
                                    CollapsibleSection(icon: "seal",
                                                       title: L.bubbleShape,
                                                       isExpanded: sectionBinding(.shapes)) {
                                        LazyVGrid(
                                            columns: Array(repeating: .init(.flexible(), spacing: 15), count: 4),
                                            spacing: 15
                                        ) {
                                            ForEach(ShapeType.allCases.filter { $0 != .heart }) { shape in
                                                ShapeSelectionButton(
                                                    shape: shape,
                                                    isSelected: !isRandomShape && shapeType == shape,
                                                    namespace: animation
                                                ) {
                                                    clickSpring {
                                                        isRandomShape = false
                                                        shapeType = shape
                                                    }
                                                }
                                            }

                                            VStack(spacing: 6) {
                                                SelectableTile(isSelected: isRandomShape, action: {
                                                    clickSpring {
                                                        isRandomShape = true
                                                        let random = ShapeType.allCases.filter { $0 != .heart }.randomElement() ?? .glossyBubble
                                                        shapeType = random
                                                    }
                                                }) {
                                                    ZStack {
                                                        RoundedRectangle(cornerRadius: TILE_CORNER)
                                                            .stroke(Color.white.opacity(0.08), lineWidth: 1)
                                                        Image(systemName: "dice.fill")
                                                            .font(.system(size: 20))
                                                            .foregroundColor(isRandomShape ? .white : .white.opacity(0.7))
                                                            .padding(6)
                                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                                                    }
                                                }
                                                Text(L.random)
                                                    .font(AppFont.body)
                                                    .foregroundColor(.white.opacity(0.9))
                                                    .lineLimit(1)
                                                    .minimumScaleFactor(0.8)
                                            }
                                        }
                                        .id("shape-grid-\(expandedSection == .backgrounds)-\(expandedSection == .shapes)")
                                        .padding(.top, 6)

                                        HStack {
                                            Text(L.randomDailyHint)
                                                .font(AppFont.body)
                                                .foregroundStyle(.white.opacity(0.68))
                                            Spacer()
                                        }
                                        .padding(.top, 10)
                                    }


                                    // ===== 色 =====
                                    CollapsibleSection(icon: "paintbrush.fill",
                                                       title: L.bubbleColor,
                                                       isExpanded: sectionBinding(.colors)) {
                                        // ★ 複数選択ヒントテキスト
                                        Text(L.randomMixHint)
                                            .font(AppFont.body)
                                            .foregroundColor(.white.opacity(0.75))
                                            .padding(.top, 2)
                                        LazyVGrid(
                                            columns: Array(repeating: .init(.flexible(), spacing: 15), count: 4),
                                            spacing: 15
                                        ) {
                                            ForEach(BubbleColor.allCases) { color in
                                                ColorSelectionButton(
                                                    bubbleColor: color,
                                                    isSelected: selectedBubbleColors.contains(color),
                                                    namespace: animation
                                                ) {
                                                    clickSpring {
                                                        if selectedBubbleColors.contains(color) {
                                                            // 最後の1色は外せない
                                                            if selectedBubbleColors.count > 1 {
                                                                selectedBubbleColors.remove(color)
                                                            }
                                                        } else {
                                                            selectedBubbleColors.insert(color)
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                        .padding(.top, 6)
                                    }


                                    // ===== 背景 =====
                                    
                                    CollapsibleSection(icon: "photo.on.rectangle",
                                                       title: L.backgroundDesign,
                                                       isExpanded: sectionBinding(.backgrounds)) {
                                        // 背景一覧
                                        LazyVGrid(
                                            columns: Array(repeating: .init(.flexible(), spacing: 15), count: 4),
                                            spacing: 15
                                        ) {
                                            ForEach(BackgroundType.allCases) { bg in
                                                let locked = bg.isPremiumOnly && !isPremium

                                                BackgroundSelectionButton(
                                                    background: bg,
                                                    isSelected: !isRandomBackground && backgroundType == bg,
                                                    isLocked: locked,
                                                    namespace: animation
                                                ) {
                                                    if locked {
                                                        showSubscribeAlert = true
                                                    } else {
                                                        // 既に選択中の背景なら再実行しない（広告が誤発火するのを防ぐ）
                                                        if !isRandomBackground && backgroundType == bg { return }

                                                        let ud = UserDefaults.standard
                                                        let nextCount = ud.integer(forKey: DefaultsKey.backgroundChangeCount) + 1
                                                        // 3 回ごとにリワード広告（初回は 3 回目の切替）
                                                        let shouldShowAd = !isPremium && nextCount % 3 == 0

                                                        let applyChange = {
                                                            isRandomBackground = false
                                                            clickSpring { backgroundType = bg }
                                                            AnalyticsService.backgroundChanged(to: bg.rawValue, source: "manual")
                                                            ud.set(nextCount, forKey: DefaultsKey.backgroundChangeCount)
                                                        }

                                                        if shouldShowAd {
                                                            rewardedAdManager.showAd { earned in
                                                                if earned { applyChange() }
                                                                // 未完走はカウンタ据え置き。次タップでまた広告が出る。
                                                            }
                                                        } else {
                                                            applyChange()
                                                        }
                                                    }
                                                }
                                            }

                                            // ランダムボタン（プレミアム限定）
                                            VStack(spacing: 6) {
                                                SelectableTile(isSelected: isRandomBackground, action: {
                                                    if !isPremium {
                                                        showSubscribeAlert = true
                                                    } else {
                                                        clickSpring {
                                                            isRandomBackground = true
                                                            let random = BackgroundType.allCases.randomElement() ?? .lighthouse
                                                            backgroundType = random
                                                            AnalyticsService.backgroundChanged(to: random.rawValue, source: "random_button")
                                                        }
                                                    }
                                                }) {
                                                    Image(systemName: isPremium ? "dice.fill" : "lock.fill")
                                                        .font(.system(size: 18))
                                                        .foregroundColor(isPremium ? (isRandomBackground ? .white : .white.opacity(0.7)) : .white.opacity(0.4))
                                                }
                                                Text(L.random)
                                                    .font(AppFont.body)
                                                    .foregroundColor(.white.opacity(0.9))
                                                    .lineLimit(1)
                                                    .minimumScaleFactor(0.8)
                                            }
                                        }
                                        .padding(.top, 6)

                                        HStack {
                                            Text(L.randomDailyHint)
                                                .font(AppFont.body)
                                                .foregroundStyle(.white.opacity(0.68))
                                            Spacer()
                                        }
                                        .padding(.top, 10)
                                        
                                        // ★プレビューラベル追加
                                        // ★プレビューラベル追加（左寄せ）
                                        HStack {
                                            Text(L.previewNote)
                                                .font(AppFont.body)
                                                .foregroundStyle(.white.opacity(0.68))
                                            Spacer()
                                        }
                                        .padding(.top, 12)

                                        // 選択した背景テーマの「朝・昼・夕・夜」4枚プレビュー
                                        FourPhasePreview(
                                            bg: backgroundType,
                                            imageProvider: { bg, phase in
                                                imageFor(bg: bg, phase: phase)
                                            }
                                        )
                                        .padding(.top, 4)
                                        .padding(.bottom, 20)
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: panelWidth)
                                .ifAvailableiOS17 { $0.contentMargins(.top, 4, for: .scrollContent) }
                            }
                            
                            .frame(maxHeight: panelHeight) // ← フルハイト
                        }
                    )
                    Spacer(minLength: 24) // ← 下余白も DiaryOverlayView と同じ
                }
                .padding(.horizontal, 12)
                .padding(.top, 70)
            }
        }
        .transition(.opacity)
        .alert(L.premiumFeature, isPresented: $showSubscribeAlert) {
            Button(L.close, role: .cancel) { }
            Button(L.subscribe) {
                showPaywall = true
            }

        } message: {
            Text(L.premiumBgNote)
        }
        
        .fullScreenCover(isPresented: $showPaywall) {
            PaywallViewWithTerms()
                .environmentObject(premiumStatus)
        }
        .onChange(of: showPaywall) { newValue in
            if newValue {
                AnalyticsService.paywallViewed(source: "main_banner")
            }
            if newValue == false {
                premiumStatus.refresh()
            }
        }
    }

    
    // MARK: - Helpers
    private func withSpring(_ body: @escaping () -> Void) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8), body)
    }

    // クリック音 + 軽ハプティクス + スプリングで包む共通ヘルパー
    private func clickSpring(_ body: @escaping () -> Void) {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        SFXManager.shared.playMenuClick2()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8), body)
    }

    private func close() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        SFXManager.shared.playMenuClose()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { showMenu = false }
    }

    private func sectionBinding(_ section: ExpandedSection) -> Binding<Bool> {
        Binding(
            get: { expandedSection == section },
            set: { isExpanded in
                expandedSection = isExpanded ? section : nil
            }
        )
    }

    // MARK: - 背景アセット名（ベース/フェーズ別）& 画像解決
    // ベース名（rawValue と同一）は直接 bg.rawValue を使用。
    private func phaseSuffix(_ p: BubbleSNSView.DayPhase) -> String {
        switch p {
        case .morning: return "morning"
        case .daytime: return "day"
        case .evening: return "evening"
        case .night:   return "night"
        }
    }

    private func phaseImageName(for bg: BackgroundType, phase: BubbleSNSView.DayPhase) -> String {
        "\(bg.rawValue)_\(phaseSuffix(phase))"
    }

    /// 指定の背景テーマ×時間帯の画像。無ければベースにフォールバック
    private func imageFor(bg: BackgroundType, phase: BubbleSNSView.DayPhase) -> Image {
        let name = phaseImageName(for: bg, phase: phase)
        if let ui = UIImage(named: name) {
            return Image(uiImage: ui)
        } else if let ui = UIImage(named: bg.rawValue) {
            return Image(uiImage: ui)
        } else {
            return Image(systemName: "photo")
        }
    }
}
extension BackgroundType {
    var isPremiumOnly: Bool {
        switch self {
        case .horizon, .lonePath, .cafe, .sunlitLeaves, .slope:
            return false
        default:
            return true
        }
    }
}

// MARK: - 4フェーズ横並びプレビュー（9:16・ラベルをボックス内に収める）
private struct FourPhasePreview: View {
    let bg: BackgroundType
    let imageProvider: (BackgroundType, BubbleSNSView.DayPhase) -> Image

    private let spacing: CGFloat = 10
    private let columns: CGFloat = 4
    private let aspect: CGFloat = 9.0 / 16.0 // 9:16 縦長

    var body: some View {
        GeometryReader { geo in
            let totalSpacing = spacing * (columns - 1)
            let tileWidth = (geo.size.width - totalSpacing) / columns // ← floorをやめる
            let tileHeight = tileWidth / aspect

            HStack(spacing: spacing) {
                phaseTile(.morning, label: L.phaseMorning, w: tileWidth, h: tileHeight)
                phaseTile(.daytime, label: L.phaseDay,     w: tileWidth, h: tileHeight)
                phaseTile(.evening, label: L.phaseEvening, w: tileWidth, h: tileHeight)
                phaseTile(.night,   label: L.phaseNight,   w: tileWidth, h: tileHeight)
            }
            .frame(maxWidth: .infinity, alignment: .center) // ★中央揃え
            .frame(height: tileHeight)
        }
        .frame(minHeight: 140)
    }

    private func phaseTile(
        _ phase: BubbleSNSView.DayPhase,
        label: String,
        w: CGFloat,
        h: CGFloat
    ) -> some View {
        let tileCorner: CGFloat = 6
        return ZStack(alignment: .bottom) {
            imageProvider(bg, phase)
                .resizable()
                .scaledToFill()
                .frame(width: w, height: h)
                .clipped()

            LinearGradient(
                colors: [Color.black.opacity(0.0), Color.black.opacity(0.55)],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: max(24, h * 0.22))
            .overlay(
                Text(label)
                    .font(.diaryBodyEmph(12))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 6),
                alignment: .bottomLeading
            )
        }
        .frame(width: w, height: h)
        .clipShape(RoundedRectangle(cornerRadius: tileCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: tileCorner, style: .continuous)
                .stroke(.white.opacity(0.25), lineWidth: 1)
        )
        .background(.white.opacity(0.05))
        .contentShape(RoundedRectangle(cornerRadius: tileCorner, style: .continuous))
    }
}

// MARK: - 汎用：閉じるボタン
private struct CloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L.accessClose)
    }
}

// MARK: - 汎用：折りたたみセクション（RPGパネル込み）
private struct CollapsibleSection<Content: View>: View {
    let icon: String
    let title: String
    @Binding var isExpanded: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 10) {
            SectionToggleButton(
                title: title,
                accentSystemImage: icon,
                isExpanded: $isExpanded
            )
            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    content
                }
                .transition(.opacity)
            }
        }
    }
}

// MARK: - 汎用：セクショントグルボタン（細い発光バー＋軽量フォント）
private struct SectionToggleButton: View {
    let title: String
    let accentSystemImage: String
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            if isExpanded == false {
                // 展開時のみ音
                SFXManager.shared.playMenuClick3()
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    isExpanded = true
                }
            } else {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { isExpanded = false }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: accentSystemImage)
                    .imageScale(.medium)
                    .foregroundStyle(.white.opacity(0.85))

                Text(title)
                    .font(AppFont.sectionTitle)
                    .foregroundStyle(.white)

                Spacer()

                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .designSectionHeaderSurface()
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}
// iOS17 の contentMargins を安全に使う小ヘルパー（既にあれば不要）
private extension View {
    @ViewBuilder
    func ifAvailableiOS17<Content: View>(_ transform: (Self) -> Content) -> some View {
        if #available(iOS 17.0, *) { transform(self) } else { self }
    }
}

private struct DesignSectionHeaderSurfaceModifier: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .clipShape(shape)
                .glassEffect(.clear, in: shape)
                .overlay(shape.stroke(.white.opacity(0.02), lineWidth: 0.8))
        } else {
            content
                .background(.white.opacity(0.02), in: shape)
                .overlay(shape.stroke(.white.opacity(0.04), lineWidth: 1))
        }
    }
}

private extension View {
    func designSectionHeaderSurface() -> some View {
        modifier(DesignSectionHeaderSurfaceModifier())
    }
}
// 共通：半透明カード（ガラス）コンテナ
private struct SectionCard<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .imageScale(.medium)
                    .foregroundStyle(.white.opacity(0.9))
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.white.opacity(0.12))
            )

            content()
                .padding(.bottom, 4)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(.ultraThinMaterial)
                .opacity(0.44)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(LinearGradient(colors: [
                    .white.opacity(0.35),
                    .white.opacity(0.12)
                ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.25), radius: 18, x: 0, y: 10)
        .padding(.horizontal, 18)
    }
}

// スライダーの下に数値ピルを出す小物
private struct ValuePill: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.black.opacity(0.8))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(.white)
            )
            .overlay(
                Capsule().stroke(.white.opacity(0.6), lineWidth: 0.5)
            )
    }
}

// セグメントにしっかりした台座＋枠線
private struct SolidSegmentBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(.white.opacity(0.28))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(.white.opacity(0.45), lineWidth: 1)
            )
    }
}

import SwiftUI
// 大項目ヘッダ（RPGウィンドウ内でセクションの山を作る）
private struct MajorSectionHeader: View {
    let title: String
    @AppStorage(DefaultsKey.themeAccent) private var themeAccentRaw: String = ThemeAccent.black.rawValue
    var body: some View {
        let accent = ThemeAccent(rawValue: themeAccentRaw)?.color ?? ThemeAccent.black.color
        HStack(spacing: 10) {
            Rectangle().fill(.white.opacity(0.25)).frame(width: 4, height: 22).cornerRadius(2)
            Text(title)
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(accent.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
        .padding(.top, 6)
        .padding(.bottom, 2)
        .padding(.horizontal, 2)
    }
}

private struct AppInfoRow: View {
    let systemImage: String
    let title: String
    let subtitle: String?
    var action: (() -> Void)? = nil

    var body: some View {
        Button(action: { action?() }) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .imageScale(.medium)
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.white)
                    if let s = subtitle, !s.isEmpty {
                        Text(s)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
                Spacer()
                if action != nil {
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.2), lineWidth: 1))
    }
}
import SwiftUI
import StoreKit
import AVFoundation
import UIKit

// MARK: - Design System

// スペーシングスケール
enum Spacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 16
    static let lg: CGFloat = 24
    static let xl: CGFloat = 32
    static let xxl: CGFloat = 48
}

// シャドウシステム
enum AppShadow {
    static let sm = (radius: CGFloat(4), y: CGFloat(2), opacity: 0.15)
    static let md = (radius: CGFloat(8), y: CGFloat(4), opacity: 0.2)
    static let lg = (radius: CGFloat(16), y: CGFloat(8), opacity: 0.25)
    static let glow = (radius: CGFloat(12), y: CGFloat(0), opacity: 0.4)
}

// アニメーションタイミング
enum Timing {
    static let quick: Double = 0.15
    static let normal: Double = 0.25
    static let slow: Double = 0.4
    static let springResponse: Double = 0.3
    static let springDamping: Double = 0.7
}

// カラーシステム（テキスト用）
extension Color {
    static let textPrimary = Color.white.opacity(0.95)
    static let textSecondary = Color.white.opacity(0.75)
    static let textTertiary = Color.white.opacity(0.55)
    static let textDisabled = Color.white.opacity(0.35)
}

// MARK: - Haptic Manager
enum HapticManager {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    static func heavy() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}


// MARK: - Loading & Empty States

// スケルトンバブル（ローディング用）
struct SkeletonBubble: View {
    @State private var shimmerOffset: CGFloat = -200
    let size: CGFloat

    init(size: CGFloat = 60) {
        self.size = size
    }

    var body: some View {
        Circle()
            .fill(Color.white.opacity(0.08))
            .frame(width: size, height: size)
            .overlay(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0),
                        Color.white.opacity(0.15),
                        Color.white.opacity(0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .offset(x: shimmerOffset)
                .mask(Circle())
            )
            .onAppear {
                withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                    shimmerOffset = 200
                }
            }
    }
}

// ローディングビュー
struct BubbleLoadingView: View {
    var body: some View {
        VStack(spacing: 24) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 16) {
                    ForEach(0..<4, id: \.self) { col in
                        SkeletonBubble(size: CGFloat.random(in: 50...70))
                            .opacity(Double.random(in: 0.5...1.0))
                    }
                }
            }
        }
        .padding(32)
    }
}

// 空状態表示
struct EmptyStateView: View {
    let title: String
    let subtitle: String
    let systemImage: String

    init(title: String? = nil,
         subtitle: String? = nil,
         systemImage: String = "bubble.left.and.bubble.right") {
        self.title = title ?? L.noPosts
        self.subtitle = subtitle ?? L.noPostsSubtitle
        self.systemImage = systemImage
    }

    var body: some View {
        VStack(spacing: 24) {
            // バブルアイコン
            ZStack {
                ForEach(0..<3, id: \.self) { i in
                    Circle()
                        .fill(Color.white.opacity(0.1 - Double(i) * 0.03))
                        .frame(width: 40 + CGFloat(i) * 20)
                        .offset(y: CGFloat(i) * -15)
                }

                Image(systemName: systemImage)
                    .font(.system(size: 32))
                    .foregroundColor(.white.opacity(0.5))
            }
            .padding(.bottom, 16)

            Text(title)
                .font(.custom("ShipporiMincho-Regular", size: 20))
                .foregroundColor(.white.opacity(0.95))

            Text(subtitle)
                .font(.custom("ZenMaruGothic-Regular", size: 14))
                .foregroundColor(.white.opacity(0.55))
                .multilineTextAlignment(.center)
        }
        .padding(32)
    }
}

// エラー状態表示
struct ErrorStateView: View {
    let message: String
    let retryAction: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 48))
                .foregroundColor(.white.opacity(0.4))

            Text(L.failedToLoad)
                .font(.custom("ShipporiMincho-Regular", size: 18))
                .foregroundColor(.white.opacity(0.95))

            Text(message)
                .font(.custom("ZenMaruGothic-Regular", size: 14))
                .foregroundColor(.white.opacity(0.55))
                .multilineTextAlignment(.center)

            Button {
                HapticManager.light()
                retryAction()
            } label: {
                Text(L.retry)
                    .font(.custom("ZenMaruGothic-Regular", size: 14))
                    .foregroundColor(.white.opacity(0.9))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.white.opacity(0.25), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(32)
    }
}

// MARK: - Transition Modifiers

struct SlideTransition: ViewModifier {
    let isPresented: Bool

    func body(content: Content) -> some View {
        content
            .offset(y: isPresented ? 0 : 50)
            .opacity(isPresented ? 1 : 0)
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: isPresented)
    }
}

struct PopTransition: ViewModifier {
    let isPresented: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(isPresented ? 1 : 0.8)
            .opacity(isPresented ? 1 : 0)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isPresented)
    }
}

extension View {
    func slideTransition(isPresented: Bool) -> some View {
        modifier(SlideTransition(isPresented: isPresented))
    }

    func popTransition(isPresented: Bool) -> some View {
        modifier(PopTransition(isPresented: isPresented))
    }
}

// MARK: - Typography
enum AppFont {
    /// 大見出し（必要なら MajorHeader 側で使用）
    static let majorHeader  = Font.custom("ZenMaruGothic-Medium", size: 11, relativeTo: .caption).weight(.semibold)
    /// セクション見出し（Accordion タイトル）
    static let sectionTitle = Font.custom("ZenMaruGothic-Medium", size: 13, relativeTo: .body)
    /// サブタイトル/説明文
    static let subtitle     = Font.diaryBody(10)
    /// ラベルや本文（小さめUI向け）
    static let body         = Font.diaryBody(12)
    /// 注意書き・補足
    static let note         = Font.diaryBody(10)
    static let cta       = Font.diaryBodyEmph(14) // 標準サイズの押しやすい太字
    static let ctaLarge  = Font.diaryBodyEmph(18) // 目立たせたい時
    static let ctaSoft   = Font.diaryBodyEmph(13) // 控えめに可愛く
}




// MARK: - 共通：折りたたみセクション（Accordion）
private struct ExpandableSection<Content: View>: View {
    let icon: String
    let title: String
    let subtitle: String?
    @Binding var isExpanded: Bool
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                if !isExpanded {
                    SFXManager.shared.playMenuClick3()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        isExpanded = true
                    }
                } else {
                    var t = Transaction()
                    t.disablesAnimations = true
                    withTransaction(t) { isExpanded = false }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: icon)
                        .imageScale(.medium)
                        .foregroundStyle(.white.opacity(0.85))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(AppFont.sectionTitle)
                            .foregroundStyle(.white)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(AppFont.subtitle)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.white.opacity(0.85))
                }
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .designSectionHeaderSurface()
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    content
                }
                .padding(12)
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
    }
}

import Foundation
import RevenueCat
import Combine

final class PremiumStatus: NSObject, ObservableObject, PurchasesDelegate {
    @Published var isPremium: Bool = false

    override init() {
        super.init()
        // 購入・復元・更新をリアルタイムで受け取る
        Purchases.shared.delegate = self
        refresh()
    }

    func refresh() {
        Purchases.shared.getCustomerInfo { [weak self] customerInfo, error in
            guard let self else { return }
            guard let info = customerInfo else {
                DispatchQueue.main.async { self.isPremium = false }
                return
            }
            let active = info.entitlements.all["premium"]?.isActive == true
            DispatchQueue.main.async { self.isPremium = active }
        }
    }

    // MARK: - PurchasesDelegate
    /// 購入・復元・サーバー側の更新など、顧客情報が変わるたびに呼ばれる
    func purchases(_ purchases: Purchases, receivedUpdated customerInfo: CustomerInfo) {
        let active = customerInfo.entitlements.all["premium"]?.isActive == true
        DispatchQueue.main.async { [weak self] in
            self?.isPremium = active
        }
    }
}


// MARK: - 本体：設定メニュー（Accordion 化）
struct SettingsMenuView: View {
    @Binding var showSettings: Bool
    @Binding var bgmVolume: Float
    @Binding var sfxVolume: Float
    @Binding var messageSpeed: MessageSpeed
    @Binding var messageTone: MessageTone
    @Binding var bubblePeekEnabled: Bool
    @AppStorage("maxBubbleCount") private var maxBubbleCount: Int = 7
    @AppStorage("profanityFilterEnabled") private var profanityFilterEnabled: Bool = false

    // 保存値 → 初期反映
    @State private var isBGMMuted: Bool = AudioPrefs.bgmMuted
    @State private var isSFXMuted: Bool = AudioPrefs.sfxMuted

    // AppLock
    @State private var showPasscodeSetup = false
    @ObservedObject private var appLock = AppLockManager.shared

    // リセット
    @State private var showDeleteAccountConfirm = false
    @State private var isDeletingAccount = false
    @State private var showDeleteAccountDone = false
    @State private var showDeleteAccountFailed = false

    // アカウント/引き継ぎ
    @StateObject private var authState = AuthState.shared
    @State private var showLinkResult = false
    @State private var linkMessage: String = ""
    let bubbles: [Bubble]
    let likedDocIds: Set<String>

    // 追加: カウント用
        private var myPostCount: Int { bubbles.filter { $0.isMine }.count }
        private var givenLikesCount: Int { likedDocIds.count }
    // 折りたたみ状態（必要に応じて既定展開に切替可）
    @State private var exSound = false
    @State private var exMessage = false
    @State private var exSecurity = false
    @State private var exDataManage = false
    @State private var exDataTransfer = false
    @State private var exAccount = false
    @State private var exAboutInfo = false
    @State private var exAboutLinks = false
    @State private var exProfanityFilter = false
    @State private var exAccountTransfer: Bool = false // 折りたたみ初期状態（trueで開いた状態）
    @State private var exDisplaySettings = false
    @State private var exLanguage = false
    @AppStorage(DefaultsKey.appLanguage) private var appLanguage: String = AppLanguage.defaultLanguage.rawValue
    // RevenueCat

        @State private var showPaywall = false
    // ↓ それぞれ別の状態にする
    @State private var showBubbleCountAlert = false
    @State private var showProfanityAlert = false
    @EnvironmentObject var premiumStatus: PremiumStatus

    private var languageBinding: Binding<AppLanguage> {
        Binding(
            get: {
                AppLanguage.fromStored(appLanguage) ?? AppLanguage.defaultLanguage
            },
            set: { newValue in
                appLanguage = newValue.rawValue
                UserDefaults.standard.set(true, forKey: DefaultsKey.appLanguageManuallySet)
            }
        )
    }

    var body: some View {
        ZStack {
            // 背景（タップで閉じる）
            RPGBackdrop()
                .ignoresSafeArea()
                .onTapGesture {
                    SFXManager.shared.playMenuClose()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showSettings = false
                    }
                }

            VStack(spacing: 14) {
                RPGWindow(
                    title: L.settingsTitle,
                    trailing: {
                        Button {
                            SFXManager.shared.playMenuClose()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                showSettings = false
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 18, weight: .regular))
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                    },
                    content: {
                        ScrollView {
                            // ===== プレミアム（ペイウォール）- 世界観に沿ったデザイン =====
                            PremiumBannerButton {
                                SFXManager.shared.playMenuClick()
                                showPaywall = true
                            }
                            
                            VStack(spacing: 16) {

                                // ===== アプリの機能 =====
                                MajorHeader(title: L.appFeatures)

                                // --- 言語 ---
                                ExpandableSection(
                                    icon: "globe",
                                    title: L.language,
                                    subtitle: L.languageSubtitle,
                                    isExpanded: $exLanguage
                                ) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        LazyVGrid(
                                            columns: [
                                                GridItem(.flexible(), spacing: 8),
                                                GridItem(.flexible(), spacing: 8)
                                            ],
                                            spacing: 8
                                        ) {
                                            ForEach(AppLanguage.allCases) { lang in
                                                Button {
                                                    languageBinding.wrappedValue = lang
                                                } label: {
                                                    HStack(spacing: 8) {
                                                        Text(lang.displayName)
                                                            .font(AppFont.body)
                                                            .lineLimit(1)
                                                            .minimumScaleFactor(0.75)
                                                        Spacer(minLength: 0)
                                                        if languageBinding.wrappedValue == lang {
                                                            Image(systemName: "checkmark")
                                                                .font(.system(size: 11, weight: .semibold))
                                                        }
                                                    }
                                                    .foregroundStyle(.white.opacity(0.92))
                                                    .padding(.horizontal, 10)
                                                    .padding(.vertical, 10)
                                                    .frame(maxWidth: .infinity, alignment: .leading)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                            .fill(languageBinding.wrappedValue == lang ? Color.white.opacity(0.16) : Color.white.opacity(0.08))
                                                    )
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                            .stroke(Color.white.opacity(languageBinding.wrappedValue == lang ? 0.28 : 0.12), lineWidth: 1)
                                                    )
                                                }
                                                .buttonStyle(.plain)
                                            }
                                        }

                                        Text(L.languageDescription)
                                            .font(AppFont.note)
                                            .foregroundStyle(.white.opacity(0.8))
                                    }
                                }

                                // --- サウンド（BGM/効果音） ---
                                ExpandableSection(
                                    icon: "speaker.wave.2",
                                    title: L.sound,
                                    subtitle: L.soundSubtitle,
                                    isExpanded: $exSound
                                ) {
                                    // BGM
                                    VolumeControl(
                                        title: L.bgmVolume,
                                        systemImage: "music.note",
                                        value: $bgmVolume,
                                        isMuted: $isBGMMuted,
                                        defaultsKey: DefaultsKey.bgmVolume
                                    ) { newVol in
                                        AudioPrefs.bgmVolume = newVol
                                        if !isBGMMuted { BGMManager.shared.volume = newVol }
                                    }
                                    .onChange(of: isBGMMuted) { muted in
                                        AudioPrefs.bgmMuted = muted
                                        BGMManager.shared.setMuted(muted)
                                    }
                                    .onChange(of: bgmVolume) { new in
                                        AudioPrefs.bgmVolume = new
                                        if !isBGMMuted { BGMManager.shared.volume = new }
                                    }

                                    // 効果音
                                    VolumeControl(
                                        title: L.sfxVolume,
                                        systemImage: "sparkles",
                                        value: $sfxVolume,
                                        isMuted: $isSFXMuted,
                                        defaultsKey: DefaultsKey.sfxVolume
                                    ) { newVol in
                                        AudioPrefs.sfxVolume = newVol
                                        if !isSFXMuted { SFXManager.shared.setVolume(newVol) }
                                    }
                                    .onChange(of: isSFXMuted) { muted in
                                        AudioPrefs.sfxMuted = muted
                                        SFXManager.shared.setMuted(muted)
                                    }
                                    .onChange(of: sfxVolume) { new in
                                        AudioPrefs.sfxVolume = new
                                        if !isSFXMuted { SFXManager.shared.setVolume(new) }
                                    }
                                }

                                // --- メッセージ（速度 / 音の高さ） ---
                                ExpandableSection(
                                    icon: "text.bubble",
                                    title: L.message,
                                    subtitle: L.messageSubtitle,
                                    isExpanded: $exMessage
                                ) {
                                    // 速度
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(L.messageSpeed)
                                            .font(AppFont.body).fontWeight(.semibold)
                                            .foregroundStyle(.white.opacity(0.9))
                                        Picker("", selection: $messageSpeed) {
                                            ForEach(MessageSpeed.allCases) { spd in
                                                Text(spd.label).tag(spd)
                                            }
                                        }
                                        .pickerStyle(.segmented)
                                        .controlSize(.small)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(SolidSegmentBackground().allowsHitTesting(false))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                        Text(L.messageSpeedInstantNote)
                                            .font(AppFont.note)
                                            .foregroundStyle(.white.opacity(0.8))
                                    }

                                    // 音の高さ
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(L.typeSoundPitch)
                                            .font(AppFont.body).fontWeight(.semibold)
                                            .foregroundStyle(.white.opacity(0.9))
                                        Picker("", selection: $messageTone) {
                                            ForEach(MessageTone.allCases) { t in
                                                Text(t.label).tag(t)
                                            }
                                        }
                                        .pickerStyle(.segmented)
                                        .controlSize(.small)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(SolidSegmentBackground().allowsHitTesting(false))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .onChange(of: messageTone) { new in
                                            UserDefaults.standard.set(new.rawValue, forKey: DefaultsKey.messageTone)
                                        }

                                        Text(L.typeSoundPitchNote)
                                            .font(AppFont.note)
                                            .foregroundStyle(.white.opacity(0.8))
                                    }
                                    
                                }
                                // --- 表示設定（バブル最大数） ---
                                // --- 表示設定（バブル最大数） ---
                                ExpandableSection(
                                    icon: "bubble.left.and.bubble.right",
                                    title: L.displaySettings,
                                    subtitle: L.displaySettingsSubtitle,
                                    isExpanded: $exDisplaySettings
                                ) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        HStack {
                                            Text(L.maxBubbleCount)
                                                .font(AppFont.body)
                                                .fontWeight(.semibold)
                                                .foregroundStyle(.white.opacity(0.9))

                                            Spacer()

                                            HStack(spacing: 12) {
                                                Button {
                                                    if maxBubbleCount > 0 {
                                                        if premiumStatus.isPremium {
                                                            maxBubbleCount -= 1
                                                        } else {
                                                            showBubbleCountAlert = true
                                                        }
                                                    }
                                                } label: {
                                                    Image(systemName: "minus.circle.fill")
                                                        .font(.title3)
                                                        .foregroundColor(.white)
                                                }

                                                Text("\(maxBubbleCount)")
                                                    .font(AppFont.note)
                                                    .foregroundColor(.white)
                                                    .frame(minWidth: 50)

                                                Button {
                                                    if maxBubbleCount < 10 {
                                                        if premiumStatus.isPremium {
                                                            maxBubbleCount += 1
                                                        } else {
                                                            showBubbleCountAlert = true
                                                        }
                                                    }
                                                } label: {
                                                    Image(systemName: "plus.circle.fill")
                                                        .font(.title3)
                                                        .foregroundColor(.white)
                                                }
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(.white.opacity(0.15))
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        }

                                        Text(L.maxBubbleCountFree)
                                            .font(AppFont.note)
                                            .foregroundStyle(.white.opacity(0.7))

                                        Toggle(isOn: $bubblePeekEnabled) {
                                            Label(L.bubblePeek, systemImage: "eye")
                                                .font(AppFont.body)
                                                .fontWeight(.semibold)
                                                .foregroundStyle(.white.opacity(0.9))
                                        }
                                        .tint(.white)
                                        .padding(.top, 4)

                                        Text(L.bubblePeekNote)
                                            .font(AppFont.note)
                                            .foregroundStyle(.white.opacity(0.8))
                                    }
                                }
                                .alert(L.premiumFeature, isPresented: $showBubbleCountAlert) {
                                    Button(L.close, role: .cancel) { }
                                    Button(L.subscribe) {
                                        showPaywall = true
                                    }
                                } message: {
                                    Text(L.maxBubbleCountPremium)
                                }
                                ExpandableSection(
                                    icon: "eye.trianglebadge.exclamationmark",
                                    title: L.filterSettingsTitle,
                                    subtitle: L.filterSettingsSubtitle,
                                    isExpanded: $exProfanityFilter
                                ) {
                                    let profanityBinding = Binding<Bool>(
                                        get: { profanityFilterEnabled },
                                        set: { newValue in
                                            if newValue {
                                                if premiumStatus.isPremium {
                                                    profanityFilterEnabled = true
                                                    SFXManager.shared.playMenuClick()
                                                } else {
                                                    SFXManager.shared.playMenuClick()
                                                    showProfanityAlert = true
                                                }
                                            } else {
                                                profanityFilterEnabled = false
                                                SFXManager.shared.playMenuClick()
                                            }
                                        }
                                    )

                                    Toggle(isOn: profanityBinding) {
                                        Label(L.profanityFilterEnable, systemImage: "eye.slash")
                                            .font(AppFont.body)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(.white.opacity(0.9))
                                    }
                                    .tint(.white)

                                    Text(L.profanityFilterNote)
                                        .font(AppFont.note)
                                        .foregroundStyle(.white.opacity(0.8))
                                        .padding(.top, 4)
                                }
                                .alert(L.premiumFeature, isPresented: $showProfanityAlert) {
                                    Button(L.close, role: .cancel) { }
                                    Button(L.subscribe) {
                                        showPaywall = true
                                    }
                                } message: {
                                    Text(L.profanityFilterPremium)
                                }
                                // ===== セキュリティ =====
                                MajorHeader(title: L.security)

                                ExpandableSection(
                                    icon: "lock",
                                    title: L.appLock,
                                    subtitle: L.appLockSubtitle,
                                    isExpanded: $exSecurity
                                ) {
                                    Toggle(isOn: Binding(
                                        get: { appLock.isLockEnabled },
                                        set: { newVal in
                                            if newVal {
                                                if appLock.hasPasscode() {
                                                    #if targetEnvironment(simulator)
                                                    showPasscodeSetup = true
                                                    #else
                                                    appLock.enableLock(true)
                                                    appLock.lockIfNeeded()
                                                    #endif
                                                } else {
                                                    showPasscodeSetup = true
                                                }
                                            } else {
                                                appLock.enableLock(false)
                                            }
                                        }
                                    )) {
                                        Label(L.enableAppLock, systemImage: "lock.fill")
                                            .font(AppFont.body)
                                            .foregroundStyle(.white)
                                    }
                                    .tint(.white)

                                    if appLock.isLockEnabled {
                                        Button {
                                            SFXManager.shared.playMenuClick()
                                            showPasscodeSetup = true
                                        } label: {
                                            HStack {
                                                Image(systemName: "key.fill")
                                                Text(L.changePassword)
                                            }
                                            .foregroundColor(.black)
                                            .padding(.vertical, 10)
                                            .padding(.horizontal, 20)
                                            .background(Color.white)
                                            .cornerRadius(12)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                // ===== データ =====
                                MajorHeader(title: L.data)

                                // データ管理（アカウントとデータを削除）
                                ExpandableSection(
                                    icon: "trash",
                                    title: L.dataManagement,
                                    subtitle: L.dataManagementSubtitle,
                                    isExpanded: $exDataManage
                                ) {
                                    HStack {
                                        Spacer()
                                        Button {
                                            SFXManager.shared.playMenuClick()
                                            showDeleteAccountConfirm = true
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: "trash")
                                                Text(L.deleteAccountButton)
                                            }
                                            .padding(.vertical, 10)
                                            .padding(.horizontal, 20)
                                            .background(Color.red.opacity(0.85))
                                            .foregroundColor(.white)
                                            .cornerRadius(12)
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(isDeletingAccount)
                                        Spacer()
                                    }
                                }

                                ExpandableSection(
                                    icon: "person.crop.circle.badge.checkmark",
                                    title: L.accountTransfer,
                                    subtitle: L.accountTransferSubtitle,
                                    isExpanded: $exAccountTransfer
                                ) {
                                    // 変更: カウントを渡す
                                                AccountAndTransferSectionView(
                                                    myPostCount: myPostCount,
                                                    givenLikesCount: givenLikesCount,
                                                    myBubbles: bubbles.filter { $0.isMine }
                                                )
                                                .modifier(RPGPanel(inset: false))
                                }

                                // ===== アプリについて =====
                                MajorHeader(title: L.aboutApp)

                                // アプリ情報
                                ExpandableSection(
                                    icon: "info.circle",
                                    title: L.appInfo,
                                    subtitle: Bundle.main.displayName,
                                    isExpanded: $exAboutInfo
                                ) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        LabeledRow(systemImage: "app",
                                                   title: L.appName,
                                                   value: Bundle.main.displayName)
                                        LabeledRow(systemImage: "number",
                                                   title: L.version,
                                                   value: Bundle.main.versionBuildText) // ← LabeledRow側で .monoDigits() 適用可
                                    }
                                }

                                // リンク・レビュー
                                ExpandableSection(
                                    icon: "link",
                                    title: L.supportLinks,
                                    subtitle: L.supportLinksSubtitle,
                                    isExpanded: $exAboutLinks
                                ) {
                                    VStack(spacing: 10) {
                                        HStack(spacing: 10) {
                                            CapsuleLinkButton(title: L.privacyPolicy, systemImage: "hand.raised") {
                                                openURL("https://appricot.jp/privacy-policy/")
                                            }
                                            CapsuleLinkButton(title: L.termsOfUse, systemImage: "doc.text") {
                                                openURL("https://appricot.jp/%e5%88%a9%e7%94%a8%e8%a6%8f%e7%b4%84/")
                                            }
                                        }
                                        HStack(spacing: 10) {
                                            CapsuleLinkButton(title: L.writeReview, systemImage: "star") {
                                                // TODO: 実際のApp IDに変更してください
                                                requestReviewOrOpenStore(appId: "0000000000")
                                            }
                                            CapsuleLinkButton(title: L.contactDeveloper, systemImage: "envelope") {
                                                openURL("mailto:contact@appricot.jp")
                                            }
                                        }
                                        // 不適切なコンテンツの報告（App Store審査要件）
                                        HStack(spacing: 10) {
                                            CapsuleLinkButton(title: L.reportInappropriate, systemImage: "exclamationmark.triangle") {
                                                openURL("mailto:contact@appricot.jp?subject=不適切なコンテンツの報告")
                                            }
                                        }

                                        // 開発者連絡先情報（App Store審査要件）
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(L.developerContact)
                                                .font(AppFont.body)                                                .fontWeight(.semibold)
                                                .foregroundStyle(.white.opacity(0.9))
                                            Text(L.emailContact)
                                                .font(AppFont.note)
                                                .foregroundStyle(.white.opacity(0.7))
                                            Text(L.inappropriateContentNote)
                                                .font(AppFont.note)
                                                .foregroundStyle(.white.opacity(0.7))
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.top, 8)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .center)
                                }
                            }
                            .fontDesign(.rounded) // 未指定テキストも丸ゴ風に
                            .padding(.bottom, 6)
                        }
                        .scrollIndicators(.hidden)
                        .padding(10)
                        .frame(maxWidth: 680)
                    }
                )
                Spacer(minLength: 12)
            }
            .padding(.horizontal, 12)
            .padding(.top, 70)
        }
        .fullScreenCover(isPresented: $showPaywall) {
            PaywallViewWithTerms()
                .environmentObject(premiumStatus)
        }
        .onChange(of: showPaywall) { newValue in
            if newValue {
                AnalyticsService.paywallViewed(source: "settings")
            }
            if newValue == false {
                premiumStatus.refresh()
            }
        }
        .onChange(of: authState.isAppleLinked) { _, v in print("isAppleLinked ->", v) }
        // 初期反映＆マネージャへ適用
        .onAppear {
            let my = bubbles.filter { $0.isMine }.count
            let liked = likedDocIds.count
            #if DEBUG
            print("🐛 [Settings] onAppear  uid=\(UserManager.shared.userId)  myPostCount=\(my)  givenLikesCount=\(liked)  total=\(bubbles.count)")
            #endif
        }
        
        .onAppear {
            if let normalized = AppLanguage.fromStored(appLanguage),
               appLanguage != normalized.rawValue {
                appLanguage = normalized.rawValue
            }
            bgmVolume  = AudioPrefs.bgmVolume
            sfxVolume  = AudioPrefs.sfxVolume
            isBGMMuted = AudioPrefs.bgmMuted
            isSFXMuted = AudioPrefs.sfxMuted

            let ud = UserDefaults.standard
            if let raw = ud.string(forKey: DefaultsKey.messageTone),
               let t = MessageTone(rawValue: raw) { messageTone = t }
            else { messageTone = .low }

            SFXManager.shared.prime()
            SFXManager.shared.setMuted(isSFXMuted)
            SFXManager.shared.setVolume(sfxVolume)

            BGMManager.shared.setMuted(isBGMMuted)
            BGMManager.shared.volume = bgmVolume

            AnalyticsService.screenView("settings")
        }

        // パスコード設定
        .sheet(isPresented: $showPasscodeSetup) { PasscodeSetupView() }
        // アカウント削除: 確認 → 実行 → 結果
        .alert(L.deleteAccountConfirmTitle, isPresented: $showDeleteAccountConfirm) {
            Button(L.cancel, role: .cancel) { }
            Button(L.delete, role: .destructive) { performAccountDeletion() }
        } message: {
            Text(L.deleteAccountConfirmMessage)
        }
        .alert(L.deleteAccountDone, isPresented: $showDeleteAccountDone) {
            Button(L.ok, role: .cancel) {
                // 完了後は設定シートを閉じてフレッシュな匿名ユーザー状態に
                showSettings = false
                // 少し遅延して新規匿名 sign-in を起動（UI 閉じてから）
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    ensureAnonymousSignIn()
                }
            }
        }
        .alert(L.deleteAccountFailed, isPresented: $showDeleteAccountFailed) {
            Button(L.ok, role: .cancel) { }
        }
        .overlay {
            if isDeletingAccount {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView().progressViewStyle(.circular).tint(.white)
                        Text(L.deleteAccountDeleting)
                            .font(AppFont.body)
                            .foregroundStyle(.white)
                    }
                    .padding(24)
                    .background(
                        RoundedRectangle(cornerRadius: 16)
                            .fill(.ultraThinMaterial)
                    )
                }
                .transition(.opacity)
            }
        }
        .compositingGroup()
        .transition(.opacity)
    }
    
    // MARK: - Actions
    private func performAccountDeletion() {
        isDeletingAccount = true
        AccountDeletionService.deleteAccount { result in
            DispatchQueue.main.async {
                isDeletingAccount = false
                switch result {
                case .success:
                    showDeleteAccountDone = true
                case .failure(let error):
                    // キャンセル (AppleReauth -999) は静かに戻す
                    let nsError = error as NSError
                    if nsError.domain == "AppleReauth" && nsError.code == -999 {
                        return
                    }
                    AnalyticsService.recordNonFatal(error, context: [
                        "where": "performAccountDeletion"
                    ])
                    showDeleteAccountFailed = true
                }
            }
        }
    }
}





// MARK: - アカウント・データ引き継ぎ（シンプル版）
private struct AccountAndTransferSectionView: View {
    @StateObject private var authState = AuthState.shared
    @State private var showResultAlert = false
    @State private var resultMessage = ""
    @State private var isProcessing = false

    /// ★ Apple連携前のIDを保存（ボタンが表示された時点のID）
    @State private var savedAnonymousUid: String = Auth.auth().currentUser?.uid ?? ""
    @State private var savedLocalId: String = UserManager.shared.legacyLocalId
    @State private var savedUserId: String = UserManager.shared.userId

    /// ★ Apple連携前のバブルを保存
    @State private var savedBubbles: [Bubble] = []

    /// Apple ID が既に別UIDに紐付いている場合のマージ確認ダイアログ用。
    @State private var showMergeConfirm = false
    @State private var pendingMergePreviousUID: String = ""
    @State private var pendingMergeCredential: AuthCredential? = nil
    /// handleAppleResult 側で先行取得した payload があれば保持しておき、
    /// ダイアログ続行時に再取得を省く。nil の場合は runMerge 内で再取得する。
    @State private var pendingMergePrefetched: AccountMergeService.PendingMergePayload? = nil

    let myPostCount: Int
    let givenLikesCount: Int
    let myBubbles: [Bubble]  // ★ 追加: 現在のバブル配列を受け取る

    var body: some View {
        VStack(spacing: 16) {
            // ── 現在のステータス ──
            statusCard

            // ── メインアクション ──
            if authState.isAppleLinked {
                linkedStateView
            } else {
                unlinkedStateView
            }
        }
        .alert(L.notice, isPresented: $showResultAlert) {
            Button(L.ok, role: .cancel) {}
        } message: { Text(resultMessage) }
        .alert(L.appleLinkMergeTitle, isPresented: $showMergeConfirm) {
            Button(L.continueAction) {
                if let cred = pendingMergeCredential {
                    runMerge(
                        previousUID: pendingMergePreviousUID,
                        updatedCredential: cred,
                        prefetchedPayload: pendingMergePrefetched
                    )
                }
            }
            Button(L.cancel, role: .cancel) {
                pendingMergeCredential = nil
                pendingMergePreviousUID = ""
                pendingMergePrefetched = nil
            }
        } message: {
            Text(L.appleLinkMergeMessage)
        }
    }

    // MARK: - ステータスカード
    private var statusCard: some View {
        HStack(spacing: 12) {
            // アイコン
            ZStack {
                Circle()
                    .fill(authState.isAppleLinked ? Color.green.opacity(0.2) : Color.orange.opacity(0.2))
                    .frame(width: 44, height: 44)
                Image(systemName: authState.isAppleLinked ? "checkmark.shield.fill" : "person.fill.questionmark")
                    .font(.system(size: 20))
                    .foregroundColor(authState.isAppleLinked ? .green : .orange)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text(authState.isAppleLinked ? L.appleLinked : L.notLinked)
                    .font(AppFont.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)

                if let mail = authState.appleEmail, authState.isAppleLinked {
                    Text(mail)
                        .font(AppFont.note)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }

            Spacer()

            // データ件数バッジ
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "bubble.left.fill")
                        .font(.system(size: 10))
                    Text("\(myPostCount)")
                        .font(AppFont.note)
                }
                HStack(spacing: 4) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10))
                    Text("\(givenLikesCount)")
                        .font(AppFont.note)
                }
            }
            .foregroundStyle(.white.opacity(0.6))
        }
        .padding(12)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 連携済みの場合
    private var linkedStateView: some View {
        VStack(spacing: 12) {
            // 説明
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
                Text(L.transferNote)
                    .font(AppFont.note)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))

            // サインアウトボタン
            Button {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                SFXManager.shared.playMenuClick()
                AuthState.shared.signOut()
                resultMessage = L.signedOut
                showResultAlert = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                    Text(L.signOut)
                }
                .font(AppFont.note)
                .foregroundColor(.white.opacity(0.7))
                .padding(.vertical, 8)
                .padding(.horizontal, 16)
                .background(Color.white.opacity(0.1), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 未連携の場合
    private var unlinkedStateView: some View {
        VStack(spacing: 12) {
            // 説明
            HStack(spacing: 8) {
                Image(systemName: "iphone.and.arrow.right.inward")
                    .foregroundColor(.blue)
                Text(L.appleSignInNote)
                    .font(AppFont.note)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))

            // Appleでサインインボタン
            if isProcessing {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .frame(height: 44)
            } else {
                SignInWithAppleButtonView(
                    mode: .signIn,
                    onTap: {
                        // ★ ボタンタップ時（認証ダイアログ表示直前）に現在のIDとバブルを保存
                        savedAnonymousUid = Auth.auth().currentUser?.uid ?? ""
                        savedLocalId = UserManager.shared.legacyLocalId
                        savedUserId = UserManager.shared.userId
                        savedBubbles = myBubbles  // ★ 追加: バブルも保存
                        print("🔑 [Apple連携] タップ時のID保存: uid=\(savedAnonymousUid.prefix(12)), bubbles=\(myBubbles.count)件")
                    },
                    onDone: { result in
                        handleAppleResult(result)
                    }
                )
                .frame(height: 44)
            }
        }
    }

    /// Apple連携の結果を処理する
    /// 匿名時のバブルを新UIDで再保存して引き継ぐ
    private func handleAppleResult(_ result: Result<AuthDataResult, Error>) {
        isProcessing = true

        // ★ タップ時に保存したバブルを使う
        let bubblesBeforeAuth = savedBubbles

        // ★ 移行完了まで authReady 通知を抑制（先に fetchMyBubbles が空で走るのを防ぐ）
        AuthState.shared.suppressAuthReady = true

        switch result {
        case .success(let authResult):
            let newUid = authResult.user.uid
            UserManager.shared.setAuthUID(newUid)

            print("🔄 [Apple連携] 新UID=\(newUid), 保存バブル=\(bubblesBeforeAuth.count)件")

            // 匿名ユーザーにApple資格情報をリンクできた場合は UID が変わらない。
            // このとき投稿はそのまま残るので再保存は不要。
            if !savedAnonymousUid.isEmpty, newUid == savedAnonymousUid {
                DispatchQueue.main.async {
                    self.isProcessing = false
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    SFXManager.shared.playMenuClick()
                    AuthState.shared.suppressAuthReady = false
                    AuthState.shared.refresh()
                    self.resultMessage = L.appleLinkComplete(count: bubblesBeforeAuth.count)
                    self.showResultAlert = true
                    NotificationCenter.default.post(name: .authReady, object: nil)
                }
                return
            }

            // ★ 新方式: 保存していたバブルを新UIDで再保存
            resaveBubblesWithNewUserId(bubbles: bubblesBeforeAuth, newUserId: newUid) { savedCount in
                DispatchQueue.main.async {
                    self.isProcessing = false
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    SFXManager.shared.playMenuClick()
                    // ★ 移行完了 → 抑制解除してから authReady を発行
                    AuthState.shared.suppressAuthReady = false
                    AuthState.shared.refresh()
                    self.resultMessage = L.appleLinkComplete(count: savedCount)
                    self.showResultAlert = true
                    NotificationCenter.default.post(name: .authReady, object: nil)
                }
            }

        case .failure(let err):
            let nsError = err as NSError

            // ユーザーキャンセル
            if nsError.domain == ASAuthorizationError.errorDomain &&
               nsError.code == ASAuthorizationError.canceled.rawValue {
                DispatchQueue.main.async {
                    AuthState.shared.suppressAuthReady = false
                    self.isProcessing = false
                }
                return
            }

            // Apple ID が別 UID(=A_anon)に紐付き済み → まず現在の anon 側に
            // 引き継ぐデータがあるか確認し、空ならダイアログ不要でサイレント再サインイン。
            // （同一端末でサインアウト → 再サインインしたケースを想定）
            if nsError.domain == "AppleAuthMergeRequired",
               let previousUID = nsError.userInfo["previousUID"] as? String,
               let updatedCredential = nsError.userInfo["updatedCredential"] as? AuthCredential {
                AccountMergeService.captureLocalData(previousUID: previousUID) { captureResult in
                    DispatchQueue.main.async {
                        switch captureResult {
                        case .success(let payload) where payload.isEmpty:
                            // データ無し → ダイアログ出さずサイレントで A_anon にサインイン
                            AuthState.shared.suppressAuthReady = true
                            self.runMerge(
                                previousUID: previousUID,
                                updatedCredential: updatedCredential,
                                prefetchedPayload: payload
                            )
                        case .success(let payload):
                            // データあり → 確認ダイアログ
                            self.isProcessing = false
                            AuthState.shared.suppressAuthReady = false
                            self.pendingMergePreviousUID = previousUID
                            self.pendingMergeCredential = updatedCredential
                            self.pendingMergePrefetched = payload
                            self.showMergeConfirm = true
                        case .failure:
                            // キャプチャ失敗 → 安全側でダイアログ
                            self.isProcessing = false
                            AuthState.shared.suppressAuthReady = false
                            self.pendingMergePreviousUID = previousUID
                            self.pendingMergeCredential = updatedCredential
                            self.pendingMergePrefetched = nil
                            self.showMergeConfirm = true
                        }
                    }
                }
                return
            }

            // その他のエラー
            DispatchQueue.main.async {
                AuthState.shared.suppressAuthReady = false
                self.isProcessing = false
                self.resultMessage = "\(L.appleSignInFailed)\n\n\(err.localizedDescription)"
                self.showResultAlert = true
            }
        }
    }

    /// マージ確認 or サイレント再サインインの共通フロー。
    /// prefetchedPayload が nil の場合は内部で captureLocalData を実行する。
    /// 1. payload 取得 / 受領
    /// 2. payload を UserDefaults に退避（checkpoint）
    /// 3. 旧 UID 配下の Firestore データを削除
    /// 4. A_anon にサインイン（updatedCredential 使用）
    /// 5. payload を A_anon として書き戻し
    /// 6. checkpoint クリア
    private func runMerge(
        previousUID: String,
        updatedCredential: AuthCredential,
        prefetchedPayload: AccountMergeService.PendingMergePayload?
    ) {
        isProcessing = true
        AuthState.shared.suppressAuthReady = true

        func continueWithPayload(_ payload: AccountMergeService.PendingMergePayload) {
            AccountMergeService.savePendingPayload(payload)

            AccountMergeService.deletePreviousData(previousUID: previousUID) { deleteResult in
                switch deleteResult {
                case .failure(let err):
                    finishMergeWithError(err, phase: "delete")
                case .success:
                    Auth.auth().signIn(with: updatedCredential) { authResult, signInErr in
                        if let signInErr = signInErr {
                            finishMergeWithError(signInErr, phase: "signIn")
                            return
                        }
                        guard let newUid = authResult?.user.uid else {
                            finishMergeWithError(
                                NSError(domain: "AccountMerge", code: -2,
                                        userInfo: [NSLocalizedDescriptionKey: "new uid missing"]),
                                phase: "signIn"
                            )
                            return
                        }
                        UserManager.shared.setAuthUID(newUid)

                        AccountMergeService.applyPayload(payload, newUID: newUid) { applyResult in
                            switch applyResult {
                            case .failure(let err):
                                finishMergeWithError(err, phase: "apply")
                            case .success(let bubbleCount):
                                AccountMergeService.clearPendingPayload()
                                finishMergeSuccess(bubbleCount: bubbleCount, silent: payload.isEmpty)
                            }
                        }
                    }
                }
            }
        }

        if let payload = prefetchedPayload {
            continueWithPayload(payload)
        } else {
            AccountMergeService.captureLocalData(previousUID: previousUID) { captureResult in
                switch captureResult {
                case .failure(let err):
                    finishMergeWithError(err, phase: "capture")
                case .success(let payload):
                    continueWithPayload(payload)
                }
            }
        }
    }

    private func finishMergeSuccess(bubbleCount: Int, silent: Bool = false) {
        DispatchQueue.main.async {
            self.isProcessing = false
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            SFXManager.shared.playMenuClick()
            AuthState.shared.suppressAuthReady = false
            AuthState.shared.refresh()
            // サイレント経路（= 旧 UID にデータが無かった）では通常の「連携完了」メッセージ、
            // マージ経路では件数付きメッセージ。
            if silent {
                self.resultMessage = L.appleLinkComplete(count: 0)
            } else {
                self.resultMessage = L.appleLinkMergeComplete(count: bubbleCount)
            }
            self.showResultAlert = true
            NotificationCenter.default.post(name: .authReady, object: nil)
        }
    }

    private func finishMergeWithError(_ error: Error, phase: String) {
        AnalyticsService.recordNonFatal(error, context: [
            "where": "accountMerge",
            "phase": phase
        ])
        DispatchQueue.main.async {
            self.isProcessing = false
            AuthState.shared.suppressAuthReady = false
            self.resultMessage = "\(L.appleLinkMergeFailed)\n\n\(error.localizedDescription)"
            self.showResultAlert = true
        }
    }

    /// バブルを新しいuserIdで再保存する（バッチ処理で効率的に）
    private func resaveBubblesWithNewUserId(bubbles: [Bubble], newUserId: String, completion: @escaping (Int) -> Void) {
        guard !bubbles.isEmpty else {
            completion(0)
            return
        }

        let db = Firestore.firestore()
        let totalCount = bubbles.count
        var savedCount = 0

        // Firestoreのバッチは最大500件まで → 500件ずつ分割
        let chunks = bubbles.chunked(into: 500)
        var remainingChunks = chunks

        func processNextChunk() {
            guard let chunk = remainingChunks.first else {
                // 全チャンク処理完了
                print("🔄 [Apple連携] 再保存完了: \(savedCount)/\(totalCount)件")
                completion(savedCount)
                return
            }
            remainingChunks.removeFirst()

            let batch = db.batch()
            for bubble in chunk {
                let ref = db.collection("bubbles").document()
                var data: [String: Any] = [
                    "message": bubble.message,
                    "x": bubble.position.x,
                    "y": bubble.position.y,
                    "size": bubble.size,
                    "timestamp": Timestamp(date: bubble.timestamp),
                    "userId": newUserId
                ]
                if !bubble.tags.isEmpty {
                    data["tags"] = bubble.tags
                }
                batch.setData(data, forDocument: ref)
            }

            batch.commit { err in
                if let err = err {
                    print("❌ [再保存] バッチ保存失敗: \(err.localizedDescription)")
                } else {
                    savedCount += chunk.count
                    print("✅ [再保存] バッチ保存成功: \(chunk.count)件")
                }
                // 次のチャンクを処理
                processNextChunk()
            }
        }

        processNextChunk()
    }

    /// 全ての旧IDからデータを新UIDに移行（重複・同一IDは自動スキップ）
    /// completion に移行した合計件数を返す
    private func migrateAllOldData(oldIds: [String], to newUid: String, completion: @escaping (_ totalMigrated: Int) -> Void) {
        // 新UIDと同じID、空文字を除外して重複排除
        let sources = Array(Set(oldIds.filter { !$0.isEmpty && $0 != newUid }))

        print("🔄 [データ移行] oldIds=\(oldIds), newUid=\(newUid), sources=\(sources)")

        guard !sources.isEmpty else {
            print("🔄 [データ移行] sources が空のため移行スキップ")
            completion(0)
            return
        }

        // 順番に移行（並列だとbatch競合の可能性があるため直列）
        var remaining = sources
        var totalMigrated = 0
        func next() {
            guard let source = remaining.first else {
                completion(totalMigrated)
                return
            }
            remaining.removeFirst()
            DataMigrationHelper.migrateData(from: source, to: newUid) { result in
                if case .success(let count) = result {
                    totalMigrated += count
                }
                next()
            }
        }
        next()
    }
}

// MARK: - データ移行ヘルパー
enum DataMigrationHelper {
    static func migrateData(from oldId: String, to newId: String, completion: @escaping (Result<Int, Error>) -> Void) {
        let db = Firestore.firestore()
        var totalMigrated = 0

        // 1. 投稿を移行
        migrateCollection(
            db: db,
            collection: "bubbles",
            field: "userId",
            from: oldId,
            to: newId
        ) { postResult in
            switch postResult {
            case .success(let count):
                totalMigrated += count
                // 2. お気に入りを移行
                migrateLikes(db: db, from: oldId, to: newId) { likeResult in
                    switch likeResult {
                    case .success(let likeCount):
                        totalMigrated += likeCount
                        completion(.success(totalMigrated))
                    case .failure(let err):
                        completion(.failure(err))
                    }
                }
            case .failure(let err):
                completion(.failure(err))
            }
        }
    }

    private static func migrateCollection(
        db: Firestore,
        collection: String,
        field: String,
        from oldId: String,
        to newId: String,
        completion: @escaping (Result<Int, Error>) -> Void
    ) {
        var totalCount = 0
        // ★ デバッグ: 移行クエリの内容を表示
        print("🔄 [移行クエリ] collection=\(collection), field=\(field), from=\(oldId), to=\(newId)")

        func batchMigrate() {
            db.collection(collection)
                .whereField(field, isEqualTo: oldId)
                .limit(to: 500)
                .getDocuments { snap, err in
                    if let err = err {
                        print("🔄 [移行エラー] \(err.localizedDescription)")
                        completion(.failure(err))
                        return
                    }
                    // ★ デバッグ: 見つかったドキュメント数
                    print("🔄 [移行結果] 見つかったドキュメント数: \(snap?.documents.count ?? 0)")
                    guard let docs = snap?.documents, !docs.isEmpty else {
                        completion(.success(totalCount))
                        return
                    }

                    let batch = db.batch()
                    for doc in docs {
                        batch.updateData([field: newId], forDocument: doc.reference)
                    }
                    totalCount += docs.count

                    batch.commit { err in
                        if let err = err {
                            completion(.failure(err))
                        } else {
                            // 再帰的に次のバッチを処理
                            batchMigrate()
                        }
                    }
                }
        }

        batchMigrate()
    }

    private static func migrateLikes(
        db: Firestore,
        from oldId: String,
        to newId: String,
        completion: @escaping (Result<Int, Error>) -> Void
    ) {
        let oldCol = db.collection("users").document(oldId).collection("liked_bubbles")
        let newCol = db.collection("users").document(newId).collection("liked_bubbles")
        var totalCount = 0

        func batchMigrate() {
            oldCol.limit(to: 500).getDocuments { snap, err in
                if let err = err {
                    completion(.failure(err))
                    return
                }
                guard let docs = snap?.documents, !docs.isEmpty else {
                    completion(.success(totalCount))
                    return
                }

                let batch = db.batch()
                for doc in docs {
                    // 新しい場所にコピー
                    batch.setData(doc.data(), forDocument: newCol.document(doc.documentID))
                    // 古い場所から削除
                    batch.deleteDocument(doc.reference)
                }
                totalCount += docs.count

                batch.commit { err in
                    if let err = err {
                        completion(.failure(err))
                    } else {
                        batchMigrate()
                    }
                }
            }
        }

        batchMigrate()
    }
}
/// アプリ全体の認証状態を監視・操作するシングルトン
final class AuthState: ObservableObject {
    static let shared = AuthState()

    // === UI が購読する状態 ===
    @Published private(set) var uid: String = ""
    @Published private(set) var isSignedIn: Bool = false
    @Published private(set) var isAppleLinked: Bool = false
    @Published private(set) var appleEmail: String? = nil
    @Published private(set) var isBusy: Bool = false
    @Published private(set) var lastErrorMessage: String? = nil

    /// データ移行中は authReady 通知を抑制するフラグ
    var suppressAuthReady: Bool = false

    private var handle: AuthStateDidChangeListenerHandle?

    private init() {
        // Firebase 認証状態の変化を監視
        listen()
        // 未ログインなら匿名で即利用可能に
        ensureAnonymousIfNeeded()
    }

    deinit {
        if let h = handle {
            Auth.auth().removeStateDidChangeListener(h)
        }
    }

    // MARK: - Public (画面から呼ぶ想定)

    /// 画面から明示的に状態再読込したい時に呼ぶ
    func refresh() {
        apply(Auth.auth().currentUser)
    }

    /// 既存ユーザーに外部ID（Apple等）を「リンク」する
    /// - Parameter credential: Apple などで作成した `AuthCredential`
    func link(with credential: AuthCredential, completion: ((Error?) -> Void)? = nil) {
        guard let current = Auth.auth().currentUser else {
            completion?(AuthError.noCurrentUser)
            return
        }
        runBusy {
            current.link(with: credential) { [weak self] _, error in
                if let error { self?.setError(error) }
                self?.apply(Auth.auth().currentUser)
                completion?(error)
            }
        }
    }

    /// 外部ID（Apple等）で「サインイン」する（引き継ぎ用：旧→新端末で同じアカウントに入る）
    /// - Parameter credential: Apple などで作成した `AuthCredential`
    func signIn(with credential: AuthCredential, completion: ((Error?) -> Void)? = nil) {
        runBusy {
            Auth.auth().signIn(with: credential) { [weak self] result, error in
                if let error {
                    self?.setError(error)
                    // 失敗したら匿名にフォールバックして操作継続できるように
                    self?.ensureAnonymousIfNeeded()
                    completion?(error)
                    return
                }
                // サインイン成功 → UID 反映
                if let uid = result?.user.uid {
                    UserManager.shared.setAuthUID(uid)
                }
                self?.apply(Auth.auth().currentUser)
                completion?(nil)
            }
        }
    }

    /// Firebase からのサインアウト → 匿名に戻す
    func signOut() {
        runBusy { [weak self] in
            guard let self = self else { return }
            do {
                try Auth.auth().signOut()
                // 認証UIDのクリア
                UserManager.shared.clearAuthUID()
            } catch {
                self.setError(error)
            }
            // ユーザー固有のローカルデータをクリア（設定系は残す）。
            // サインアウト後に A_anon のデータがローカルに残って見えるのを防ぐ。
            Self.clearUserDataOnSignOut()
            // ★ 匿名サインイン完了を待ってから apply を呼ぶ（非同期完了を待つ）
            Auth.auth().signInAnonymously { [weak self] result, error in
                if let error { self?.setError(error) }
                if let uid = result?.user.uid {
                    UserManager.shared.setAuthUID(uid)
                    print("🔑 [サインアウト] 新しい匿名UID設定: \(uid)")
                }
                self?.apply(Auth.auth().currentUser)
            }
        }
    }

    /// サインアウト時に消すべきユーザーデータ系キャッシュ。
    /// 設定（背景、バブル色、同意済みフラグ等）は保持する。
    private static func clearUserDataOnSignOut() {
        let defaults = UserDefaults.standard

        // myBubbles キャッシュは userId 毎キーなので prefix 一掃
        for key in defaults.dictionaryRepresentation().keys {
            if key.hasPrefix("cached_my_bubbles_v1_") {
                defaults.removeObject(forKey: key)
            }
        }

        // その他ユーザー固有状態
        let keysToRemove = [
            "user_seenBubbleIds",                        // 既読バブル
            "hidden_post_entries",                       // 24h 非表示投稿
            "user_locallyHiddenBubbleIds",               // 権限不足で削除不可のバブル
            "private_custom_tag_library_v1",             // タグライブラリ
            "private_custom_tag_mapping_v1",
            "private_custom_tag_timestamps_v1",
            "private_custom_tag_deleted_v1",
            "private_custom_tag_hidden_post_input_v1",
        ]
        for key in keysToRemove { defaults.removeObject(forKey: key) }

        // 未完了 merge checkpoint も念のためクリア
        AccountMergeService.clearPendingPayload()
    }

    /// Apple 連携を解除（unlink）
    func unlinkApple() {
        guard let current = Auth.auth().currentUser else { return }
        runBusy {
            current.unlink(fromProvider: "apple.com") { [weak self] _, error in
                if let error { self?.setError(error) }
                self?.apply(Auth.auth().currentUser)
            }
        }
    }

    // MARK: - Private

    private func listen() {
        handle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            self?.apply(user)
        }
        apply(Auth.auth().currentUser)
    }

    private func apply(_ user: User?) {
        let work = { [weak self] in
            guard let self else { return }
            self.uid = user?.uid ?? ""
            self.isSignedIn = (user != nil)
            self.isAppleLinked = user?.providerData.contains(where: { $0.providerID == "apple.com" }) ?? false
            self.appleEmail = user?.email

            if let u = user {
                UserManager.shared.setAuthUID(u.uid)
            }
            // データ移行中は通知を抑制（移行完了後に手動で発行する）
            if !self.suppressAuthReady {
                NotificationCenter.default.post(name: .authReady, object: nil)
            }

            // 起動 / 認証状態変化のたびに未完了 merge checkpoint があれば再開。
            // 前回の Apple Sign In 途中でアプリが終了したケースをリカバリする。
            if user != nil && !self.suppressAuthReady {
                AccountMergeService.resumeIfNeeded()
            }
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    /// 未ログインなら匿名サインインで即使えるようにする
    private func ensureAnonymousIfNeeded() {
        if Auth.auth().currentUser == nil {
            Auth.auth().signInAnonymously { [weak self] result, error in
                if let error { self?.setError(error) }
                if let uid = result?.user.uid {
                    UserManager.shared.setAuthUID(uid)
                }
                self?.apply(Auth.auth().currentUser)
            }
        }
    }

    /// ビジーフラグ付きで処理
    private func runBusy(_ work: @escaping () -> Void) {
        let start = { [weak self] in
            guard let self, !self.isBusy else { return }
            self.isBusy = true
            self.lastErrorMessage = nil
            work()
            self.isBusy = false
        }
        if Thread.isMainThread { start() } else { DispatchQueue.main.async(execute: start) }
    }

    private func setError(_ error: Error) {
        let msg = (error as NSError).localizedFailureReason
            ?? (error as NSError).localizedDescription
        if Thread.isMainThread {
            lastErrorMessage = msg
        } else {
            DispatchQueue.main.async { [weak self] in self?.lastErrorMessage = msg }
        }
    }
}

// MARK: - Errors
enum AuthError: LocalizedError {
    case noCurrentUser
    var errorDescription: String? {
        switch self {
        case .noCurrentUser: return L.noCurrentUserError
        }
    }
}
private struct AuthStatusBadge: View {
    let isAppleLinked: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isAppleLinked ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .imageScale(.small)
            Text(isAppleLinked ? L.appleLinked : L.notLinked)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .foregroundStyle(isAppleLinked ? .black : .white)
        .background(Capsule().fill(isAppleLinked ? Color.white : Color.orange.opacity(0.7)))
    }
}

private struct AppleButtonWrapper: View {
    let mode: AppleAuthMode
    var disabled: Bool = false
    var onDone: ((Result<AuthDataResult, Error>) -> Void)?

    var body: some View {
        ZStack {
            SignInWithAppleButtonView(mode: mode, onDone: onDone)
                .frame(height: 44)
                .opacity(disabled ? 0.4 : 1)
                .allowsHitTesting(!disabled)
        }
    }
}
// MARK: - Helpers
private func openURL(_ urlString: String) {
    // まずそのまま試し、ダメならパーセントエンコードして再試行
    if let url = URL(string: urlString) {
        UIApplication.shared.open(url)
    } else if let encoded = urlString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: encoded) {
        UIApplication.shared.open(url)
    }
}

/// App内レビューを試み、失敗時はレビュー画面をブラウザで開く
private func requestReviewOrOpenStore(appId: String) {
    if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
        SKStoreReviewController.requestReview(in: scene)
    } else if let url = URL(string: "https://apps.apple.com/app/id\(appId)?action=write-review") {
        UIApplication.shared.open(url)
    }
}

/// アプリについて前の特別なDivider
private struct MajorDivider: View {
    var body: some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.9), Color.blue.opacity(0.7), Color.white.opacity(0.9)],
                    startPoint: .leading, endPoint: .trailing
                )
            )
            .frame(height: 4) // ← 太めに
            .shadow(color: .blue.opacity(0.6), radius: 6, x: 0, y: 0)
            .padding(.horizontal, 8)
    }
}
// MARK: - プレミアムバナーボタン
private struct PremiumBannerButton: View {
    let action: () -> Void
    private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    @State private var shimmerAngle: Double = 0
    @State private var glowPulse: Bool = false

    // 枠線シマー（光が周回）
    private var shimmerOverlay: some View {
        shape.stroke(
            AngularGradient(
                gradient: Gradient(stops: [
                    .init(color: .clear,               location: 0.00),
                    .init(color: .clear,               location: 0.30),
                    .init(color: .white.opacity(0.50), location: 0.42),
                    .init(color: Color(red: 0.75, green: 0.85, blue: 1.0).opacity(0.90), location: 0.50),
                    .init(color: .white.opacity(0.50), location: 0.58),
                    .init(color: .clear,               location: 0.70),
                    .init(color: .clear,               location: 1.00),
                ]),
                center: .center,
                angle: .degrees(shimmerAngle)
            ),
            lineWidth: 1.4
        )
        .blur(radius: 1.2)
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 14) {
                // アイコン — ガラス風の円
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.white.opacity(0.12),
                                    Color.white.opacity(0.03)
                                ],
                                center: .topLeading,
                                startRadius: 0,
                                endRadius: 28
                            )
                        )
                        .frame(width: 44, height: 44)
                    Circle()
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
                        .frame(width: 44, height: 44)
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: Color(red: 0.7, green: 0.8, blue: 1.0).opacity(glowPulse ? 0.6 : 0.2), radius: glowPulse ? 8 : 4)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(L.premiumPlan)
                        .font(.custom(L.prefersLatinTypography ? "AvenirNext-DemiBold" : "ZenKurenaido-Regular", size: L.prefersLatinTypography ? 15 : 16))
                        .foregroundStyle(.white.opacity(0.95))

                    Text(L.premiumDescription)
                        .font(.custom(L.prefersLatinTypography ? "AvenirNext-Regular" : "ZenKurenaido-Regular", size: L.prefersLatinTypography ? 11 : 12))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .padding(.vertical, 18)
            .padding(.horizontal, 18)
            .background {
                ZStack {
                    PremiumPaywallBackdrop()

                    // 上部にほんのりハイライト
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.06),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .center
                    )
                }
                .clipShape(shape)
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.22),
                            Color.white.opacity(0.08)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
            }
            .overlay { shimmerOverlay }
            .clipShape(shape)
        }
        .buttonStyle(.plain)
        .onAppear {
            withAnimation(.linear(duration: 4.0).repeatForever(autoreverses: false)) {
                shimmerAngle = 360
            }
            withAnimation(.easeInOut(duration: 2.5).repeatForever(autoreverses: true)) {
                glowPulse = true
            }
        }
    }
}

private struct PremiumPaywallBackdrop: View {
    private var resolvedImage: UIImage? {
        return UIImage(named: "balcony_night") ?? UIImage(named: "balcony")
    }

    private var overlayColors: [Color] {
        return [
            Color.black.opacity(0.55),
            Color(red: 0.03, green: 0.05, blue: 0.15).opacity(0.45),
            Color.black.opacity(0.65)
        ]
    }

    var body: some View {
        ZStack {
            if let ui = resolvedImage {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 1)
                    .overlay(
                        LinearGradient(
                            colors: overlayColors,
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            } else {
                Color.black
            }
        }
    }
}

// MARK: - 大項目ヘッダ
private struct MajorHeader: View {
    let title: String
    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(AppFont.majorHeader)
                .kerning(1.4)
                .foregroundStyle(.white.opacity(0.45))
            Spacer()
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 4)
        .padding(.top, 8)
    }
}

// MARK: - 行コンポーネント（左アイコン＋タイトル＋値）
private struct LabeledRow: View {
    let systemImage: String
    let title: String
    let value: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 18)
            Text(title)
                .foregroundStyle(.white)
            Spacer()
            Text(value)
                .foregroundStyle(.white.opacity(0.9))
        }
        .font(AppFont.body)
        .padding(.horizontal, 6)
        .padding(.vertical, 6)
        .background(.white.opacity(0.06), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.15), lineWidth: 1))
    }
}

struct CapsuleLinkButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .imageScale(.medium)

                Text(title)
                    .font(AppFont.body)
                    .fontWeight(.semibold)
                    .lineLimit(2)                  // ← 最大2行まで表示
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .frame(minHeight: 60)                    // ← 2行分の高さを確保（調整可）
        .frame(maxWidth: .infinity)              // 横幅いっぱい
        .background(Color.white, in: Capsule())  // カプセル背景
        .foregroundStyle(.black)
        .contentShape(Capsule())
    }
}

// MARK: - Bundle ユーティリティ
private extension Bundle {
    var displayName: String {
        infoDictionary?["CFBundleDisplayName"] as? String
        ?? infoDictionary?["CFBundleName"] as? String
        ?? "App"
    }
    var shortVersion: String {
        infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
    }
    var buildNumber: String {
        infoDictionary?["CFBundleVersion"] as? String ?? "-"
    }
    var versionBuildText: String { "v\(shortVersion) (build \(buildNumber))" }
}





/*
 依存するプロジェクト内の型（既存想定）:
 - struct RPGWindow<Content: View>
 - struct RPGSectionHeader: View
 - struct GlowDivider: View
 - struct RPGPanel: ViewModifier
 - struct VolumeControl: View
 - struct SolidSegmentBackground: View
 - enum MessageSpeed: CaseIterable, Identifiable { var label: String; var perCharDelay: UInt64; case instant, ... }
 - enum DefaultsKey { static let bgmVolume = "..."; static let sfxVolume = "..." }
 - final class BGMManager { static let shared; var volume: Float }
 - final class SFXManager { static let shared; func playMenuClose(); func playMenuClick() }
 - final class AppLockManager: ObservableObject { static let shared; var isLockEnabled: Bool; func hasPasscode()->Bool; func enableLock(_ b: Bool); func lockIfNeeded() }
 - struct PasscodeSetupView: View
 - enum DataPurgeService { static func purgeAll(for uid: String, completion: @escaping (Result<Void, Error>) -> Void) }
 - final class UserManager { static let shared; var userId: String }
*/

// MARK: - 共通: 音量コントロール
private struct VolumeControl: View {
    let title: String
    let systemImage: String
    @Binding var value: Float
    @Binding var isMuted: Bool
    let defaultsKey: String
    var applySystemVolume: ((Float) -> Void)? = nil   // BGM用：実ボリューム反映

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: systemImage)
                    .foregroundStyle(.white)

                Spacer()

                // トグルは「有効/無効」= ミュート反転 を表現
                Toggle("", isOn: Binding(
                    get: { !isMuted },
                    set: { on in
                        isMuted = !on
                        // ミュート切替時：BGM だけ即時反映（元挙動準拠）
                        if let apply = applySystemVolume {
                            apply(on ? value : 0)
                        }
                    }
                ))
                .labelsHidden()
                .tint(.white.opacity(0.9))
            }

            LabeledSlider(
                value: Binding(
                    get: { Double(value) },
                    set: { v in
                        value = Float(v)
                        UserDefaults.standard.set(value, forKey: defaultsKey)
                        // スライダー変更時：BGMのみ即反映（ミュート中は0のまま）
                        if let apply = applySystemVolume, !isMuted {
                            apply(value)
                        }
                    }
                ),
                range: 0...1,
                step: 0.01
            )

            HStack {
                ValuePill(text: "\(Int((isMuted ? 0 : value) * 100))%")
                Spacer()
            }
        }
        .modifier(RPGPanel())
    }
}
// 小さな見出し（左にアイコン、右に細い発光線）
private struct RPGSectionHeader: View {
    let icon: String
    let title: String
    @AppStorage(DefaultsKey.themeAccent) private var themeAccentRaw: String = ThemeAccent.black.rawValue
    var body: some View {
        let accent = ThemeAccent(rawValue: themeAccentRaw)?.color ?? ThemeAccent.black.color
        HStack(spacing: 8) {
            Image(systemName: icon)
                .imageScale(.medium)
                .foregroundStyle(.white.opacity(0.9))
            Text(title)
                .font(.system(size: 14, weight: .regular, design: .rounded)) // ←太字→通常
                .foregroundStyle(.white.opacity(0.95))
            Spacer()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(accent.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
        .padding(.top, 6)
    }
}
// ========== RPG Chrome (枠・内側の陰影・角飾り・光スイープ) ==========
private struct RPGChrome: ViewModifier {
    var corner: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .background(
                // パネル地のグラデ（わずかに青味）
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(.sRGB, red: 0.09, green: 0.11, blue: 0.18, opacity: 0.96),
                                Color(.sRGB, red: 0.05, green: 0.07, blue: 0.12, opacity: 0.98)
                            ],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        )
                    )
            )
            // 外枠の細い光
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [.white.opacity(0.35), .white.opacity(0.1)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )
                    .blendMode(.screen)
            )
            // 内側の“彫り”っぽい陰影
            .overlay(
                RoundedRectangle(cornerRadius: corner - 2, style: .continuous)
                    .stroke(.black.opacity(0.45), lineWidth: 2.0)
                    .blur(radius: 2)
                    .offset(y: 1.2)
                    .mask(
                        RoundedRectangle(cornerRadius: corner - 2, style: .continuous)
                            .fill(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                    )
            )
            // 角の金具っぽい飾り
            .overlay(CornerOrnaments(corner: corner).stroke(.white.opacity(0.28), lineWidth: 1.0))
            // 光のスイープ
            .overlay(LightSweep().clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous)))
            // ほんのり落ち影
            .shadow(color: .black.opacity(0.55), radius: 18, x: 0, y: 8)
    }
}
private extension View { func rpgChrome(corner: CGFloat = 16) -> some View { modifier(RPGChrome(corner: corner)) } }
// ========== カードスキン ==========
private struct RPGCard: ViewModifier {
    let selected: Bool
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [
                        .white.opacity(selected ? 0.16 : 0.10),
                        .white.opacity(selected ? 0.10 : 0.06),
                    ], startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(LinearGradient(colors: [
                        .white.opacity(selected ? 0.55 : 0.28),
                        .white.opacity(selected ? 0.25 : 0.18),
                    ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: selected ? 1.2 : 1)
            )
    }
}
private extension View { func rpgCard(selected: Bool) -> some View { modifier(RPGCard(selected: selected)) } }
private struct CornerOrnaments: Shape {
    let corner: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let s: CGFloat = 10
        // 左上
        p.move(to: CGPoint(x: 8, y: 8)); p.addLine(to: CGPoint(x: 8 + s, y: 8))
        p.move(to: CGPoint(x: 8, y: 8)); p.addLine(to: CGPoint(x: 8, y: 8 + s))
        // 右上
        p.move(to: CGPoint(x: rect.maxX - 8, y: 8)); p.addLine(to: CGPoint(x: rect.maxX - 8 - s, y: 8))
        p.move(to: CGPoint(x: rect.maxX - 8, y: 8)); p.addLine(to: CGPoint(x: rect.maxX - 8, y: 8 + s))
        // 左下
        p.move(to: CGPoint(x: 8, y: rect.maxY - 8)); p.addLine(to: CGPoint(x: 8 + s, y: rect.maxY - 8))
        p.move(to: CGPoint(x: 8, y: rect.maxY - 8)); p.addLine(to: CGPoint(x: 8, y: rect.maxY - 8 - s))
        // 右下
        p.move(to: CGPoint(x: rect.maxX - 8, y: rect.maxY - 8)); p.addLine(to: CGPoint(x: rect.maxX - 8 - s, y: rect.maxY - 8))
        p.move(to: CGPoint(x: rect.maxX - 8, y: rect.maxY - 8)); p.addLine(to: CGPoint(x: rect.maxX - 8, y: rect.maxY - 8 - s))
        return p
    }
}

private struct LightSweep: View {
    @State private var x: CGFloat = -1.2
    var body: some View {
        GeometryReader { geo in
            LinearGradient(
                gradient: Gradient(stops: [
                    .init(color: .white.opacity(0.0), location: 0.0),
                    .init(color: .white.opacity(0.18), location: 0.45),
                    .init(color: .white.opacity(0.0), location: 1.0),
                ]),
                startPoint: .top,
                endPoint: .bottom
            )
            .rotationEffect(.degrees(24))
            .blendMode(.screen)
            .offset(x: x * geo.size.width)
            .onAppear {
                withAnimation(.linear(duration: 3.6).repeatForever(autoreverses: false)) {
                    x = 1.8
                }
            }
        }
        .allowsHitTesting(false)
        .opacity(0.6)
    }
}

// ========== 背景エフェクト（軽量Canvas）==========
private struct RPGBackdrop: View {
    @State private var t: CGFloat = 0
    var body: some View {
        ZStack {
            // 深い紺グラデ
            LinearGradient(colors: [
                Color(.sRGB, red: 0.04, green: 0.05, blue: 0.10, opacity: 1),
                Color(.sRGB, red: 0.02, green: 0.03, blue: 0.06, opacity: 1),
            ], startPoint: .top, endPoint: .bottom)

            // CRT風の水平ライン
            Scanlines().blendMode(.overlay).opacity(0.18)

            // 周辺減光
            Vignette().allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }
}

// ドット風グリッド（RPG風演出）
private struct DotGrid: View {
    var body: some View {
        Canvas { ctx, size in
            let gridSize: CGFloat = 20
            // 縦線
            for x in stride(from: CGFloat(0), to: size.width, by: gridSize) {
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                ctx.stroke(line, with: .color(.white.opacity(0.03)), lineWidth: 0.5)
            }
            // 横線
            for y in stride(from: CGFloat(0), to: size.height, by: gridSize) {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(line, with: .color(.white.opacity(0.03)), lineWidth: 0.5)
            }
        }
    }
}

private struct RuneParticles: View {
    let count = 38
    var body: some View {
        TimelineView(.animation) { _ in
            Canvas { ctx, size in
                for i in 0..<count {
                    let seed = CGFloat(i) * 97.13
                    let x = (sin(seed + Date().timeIntervalSinceReferenceDate / 6 + seed) * 0.45 + 0.5) * size.width
                    let y = (cos(seed / 2 + Date().timeIntervalSinceReferenceDate / 7) * 0.45 + 0.5) * size.height
                    let r: CGFloat = 1.2 + (sin(seed)*0.5 + 0.5) * 2.2
                    var p = Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r))
                    ctx.fill(p, with: .color(Color.white.opacity(0.55)))
                    // 十字のきらめき
                    let l: CGFloat = r * 2.2
                    var cross = Path()
                    cross.move(to: CGPoint(x: x - l, y: y + r/2))
                    cross.addLine(to: CGPoint(x: x + l, y: y + r/2))
                    cross.move(to: CGPoint(x: x, y: y - l + r/2))
                    cross.addLine(to: CGPoint(x: x, y: y + l + r/2))
                    ctx.stroke(cross, with: .color(.white.opacity(0.08)), lineWidth: 0.6)
                }
            }
        }
    }
}

private struct Scanlines: View {
    var body: some View {
        Canvas { ctx, size in
            let gap: CGFloat = 3
            var y: CGFloat = 0
            while y < size.height {
                let rect = CGRect(x: 0, y: y, width: size.width, height: 1)
                ctx.fill(Path(rect), with: .color(Color.white.opacity(0.11)))
                y += gap
            }
        }
    }
}

private struct Vignette: View {
    var body: some View {
        RadialGradient(
            colors: [.clear, .black.opacity(0.65)],
            center: .center, startRadius: 0, endRadius: 800
        )
        .blendMode(.multiply)
    }
}
// パネル枠（RPGのウィンドウ内に置くカード的な薄い台座）
// MARK: - Liquid Glass カード（iOS 26+ / フォールバック付き）
private struct LiquidGlassCardModifier: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.clear, in: shape)
                .overlay(shape.fill(.black.opacity(0.01)).allowsHitTesting(false))
                .overlay(shape.stroke(.white.opacity(0.08), lineWidth: 0.6).allowsHitTesting(false))
        } else {
            content
                .foregroundStyle(.white)
                .background(.ultraThinMaterial.opacity(0.18), in: shape)
                .overlay(shape.stroke(.white.opacity(0.2), lineWidth: 0.7).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
        }
    }
}

// MARK: - Liquid Glass 行（DiaryListRow用、角丸小さめ）
private struct LiquidGlassRowModifier: ViewModifier {
    var phaseStyle: BubbleSNSView.DiaryPhaseStyle?
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .glassEffect(.clear, in: shape)
                .overlay(shape.stroke(.white.opacity(0.14), lineWidth: 0.55).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 6)
                .shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 2)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.16), lineWidth: 0.55).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.35), radius: 12, x: 0, y: 6)
                .shadow(color: .black.opacity(0.12), radius: 3, x: 0, y: 2)
        }
    }
}

private extension View {
    func liquidGlassRow(phaseStyle: BubbleSNSView.DiaryPhaseStyle? = nil) -> some View {
        modifier(LiquidGlassRowModifier(phaseStyle: phaseStyle))
    }
}

private extension View {
    func liquidGlassCard() -> some View {
        modifier(LiquidGlassCardModifier())
    }
}

private struct PostInputAreaSurfaceModifier: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .clipShape(shape)
                .glassEffect(.clear, in: shape)
                .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 0.6))
                .opacity(1.0)
        } else {
            content
                .background(.ultraThinMaterial.opacity(0.16), in: shape)
                .clipShape(shape)
                .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 0.6))
        }
    }
}

private struct OverlayPanelSurfaceModifier: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

    func body(content: Content) -> some View {
        content
            .clipShape(shape)
    }
}

private extension View {
    func postInputAreaSurface() -> some View {
        modifier(PostInputAreaSurfaceModifier())
    }
}

private struct WhisperSendButtonGlassModifier: ViewModifier {
    var isActive: Bool
    private let shape = Capsule(style: .continuous)
    @State private var shimmerAngle: Double = 0

    private var shimmerOverlay: some View {
        shape.stroke(
            AngularGradient(
                gradient: Gradient(stops: [
                    .init(color: .clear,               location: 0.00),
                    .init(color: .clear,               location: 0.35),
                    .init(color: .white.opacity(0.92), location: 0.50),
                    .init(color: .clear,               location: 0.65),
                    .init(color: .clear,               location: 1.00),
                ]),
                center: .center,
                angle: .degrees(shimmerAngle)
            ),
            lineWidth: 1.4
        )
        .blur(radius: 0.9)
    }

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 26.0, *) {
                content
                    .glassEffect(.clear, in: shape)
                    .overlay(shape.stroke(.white.opacity(0.16), lineWidth: 0.8))
                    .overlay(shimmerOverlay)
            } else {
                content
                    .background(Color.clear, in: shape)
                    .overlay(shape.stroke(.white.opacity(0.16), lineWidth: 0.8))
                    .overlay(shimmerOverlay)
            }
        }
        .onAppear {
            if isActive {
                withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) {
                    shimmerAngle = 360
                }
            }
        }
        .onChange(of: isActive) { _, active in
            if active {
                shimmerAngle = 0
                withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) {
                    shimmerAngle = 360
                }
            } else {
                withAnimation(.linear(duration: 0.2)) {
                    shimmerAngle = 0
                }
            }
        }
    }
}

private extension View {
    func whisperSendButtonGlass(isActive: Bool = false) -> some View {
        modifier(WhisperSendButtonGlassModifier(isActive: isActive))
    }
}

private struct RPGPanel: ViewModifier {
    var inset: Bool = false
    func body(content: Content) -> some View {
        content
            .padding(inset ? 6 : 10)
            .background(.white.opacity(0.06), in: .rect(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(.white.opacity(0.04), lineWidth: 1)
            )
    }
}

// ラベル付きスライダー（共通化）
private struct LabeledSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    init(value: Binding<Double>, range: ClosedRange<Double>, step: Double) {
        self._value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        Slider(value: $value, in: range, step: step)
            .tint(.white)
            .padding(.horizontal, 2)
    }
}
// ===== 共通タイルスタイル =====
private let TILE_SIZE: CGFloat = 60    // 背景デザインに合わせる
private let TILE_CORNER: CGFloat = 12

private struct SelectableTile<Content: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder var content: Content

    @State private var breathe = false
    @State private var shimmerAngle: Double = 0

    private let tileShape = RoundedRectangle(cornerRadius: TILE_CORNER, style: .continuous)

    private var shimmerOverlay: some View {
        tileShape.stroke(
            AngularGradient(
                gradient: Gradient(stops: [
                    .init(color: .clear,               location: 0.00),
                    .init(color: .clear,               location: 0.35),
                    .init(color: .white.opacity(0.95), location: 0.50),
                    .init(color: .clear,               location: 0.65),
                    .init(color: .clear,               location: 1.00),
                ]),
                center: .center,
                angle: .degrees(shimmerAngle)
            ),
            lineWidth: 1.6
        )
        .blur(radius: 1.2)
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                // コンテンツ
                content

                // 選択時の白オーバーレイ
                if isSelected {
                    tileShape
                        .fill(Color.white.opacity(0.32))
                        .blendMode(.plusLighter)
                        .opacity(breathe ? 0.85 : 0.65)
                        .animation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true), value: breathe)
                }
            }
            .frame(width: TILE_SIZE, height: TILE_SIZE)
            .modifier(ChoiceTileGlassModifier(isSelected: isSelected, breathe: breathe))
            .overlay(isSelected ? shimmerOverlay : nil)
            .contentShape(tileShape)
        }
        .buttonStyle(.plain)
        .scaleEffect(isSelected ? 1.05 : 1.0)
        .animation(.snappy(duration: 0.12, extraBounce: 0), value: isSelected)
        .onChange(of: isSelected) { _, new in
            if new {
                breathe = true
                shimmerAngle = 0
                withAnimation(.linear(duration: 2.0).repeatForever(autoreverses: false)) {
                    shimmerAngle = 360
                }
            } else {
                breathe = false
                withAnimation(.linear(duration: 0.15)) { shimmerAngle = 0 }
            }
        }
        .onAppear {
            if isSelected {
                breathe = true
                withAnimation(.linear(duration: 2.0).repeatForever(autoreverses: false)) {
                    shimmerAngle = 360
                }
            }
        }
    }
}

private struct ChoiceTileGlassModifier: ViewModifier {
    let isSelected: Bool
    let breathe: Bool
    private let shape = RoundedRectangle(cornerRadius: TILE_CORNER, style: .continuous)

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if isSelected {
                content
                    .clipShape(shape)
                    .glassEffect(.clear, in: shape)
                    .overlay(
                        shape.fill(.white.opacity(breathe ? 0.12 : 0.08))
                            .blur(radius: 10)
                            .clipShape(shape)
                    )
                    .overlay(
                        shape.stroke(.white.opacity(breathe ? 0.30 : 0.20), lineWidth: 1.0)
                    )
                    .shadow(color: .white.opacity(breathe ? 0.28 : 0.18), radius: 6, y: 0)
            } else {
                content
                    .clipShape(shape)
                    .glassEffect(.clear, in: shape)
                    .overlay(shape.stroke(.white.opacity(0.07), lineWidth: 0.8))
            }
        } else {
            content
                .background(
                    shape.fill(isSelected ? .white.opacity(0.09) : .white.opacity(0.05))
                )
                .overlay(
                    shape.stroke(
                        isSelected ? .white.opacity(breathe ? 0.40 : 0.24) : .white.opacity(0.10),
                        lineWidth: 1.1
                    )
                )
                .background(shape.fill(isSelected ? .white.opacity(breathe ? 0.07 : 0.05) : .clear))
                .shadow(color: isSelected ? .white.opacity(breathe ? 0.30 : 0.18) : .clear, radius: 6)
        }
    }
}
// ===== 形：ボタン（統一タイル版） =====
struct ShapeSelectionButton: View {
    let shape: ShapeType
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            SelectableTile(isSelected: isSelected, action: action) {
                ZStack {
                    // アクセント枠（ごく薄く）
                    RoundedRectangle(cornerRadius: TILE_CORNER)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)

                    Image(systemName: shape.icon)
                        .font(.system(size: 20))
                        .foregroundColor(isSelected ? .white : .white.opacity(0.7))
                        .padding(6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                }
            }

            Text(shape.displayName)
                .font(AppFont.body)
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

struct ThemeAccentSelectionButton: View {
    let accent: ThemeAccent
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            SelectableTile(isSelected: isSelected, action: action) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.color.opacity(0.95))
                        .frame(width: 34, height: 22)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(accent == .black ? .white : .black.opacity(0.75))
                    }
                }
            }

            Text(accent.displayName)
                .font(.diaryBody(11))
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

// ===== 色：ボタン（統一タイル版） =====
struct ColorSelectionButton: View {
    let bubbleColor: BubbleColor
    let isSelected: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            SelectableTile(isSelected: isSelected, action: action) {
                ZStack {
                    Circle()
                        .fill(bubbleColor.color)
                        .frame(width: 32, height: 32)
                    // ★ 複数選択時チェックマーク表示
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(bubbleColor == .black ? .white : .black)
                            .shadow(color: .white.opacity(bubbleColor == .black ? 0.08 : 0.0), radius: 1, x: 0, y: 1)
                    }
                }
            }

            Text(bubbleColor.displayName)
                .font(AppFont.body)
                .foregroundColor(.white.opacity(isSelected ? 1.0 : 0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

// ===== 背景：ボタン（統一タイル版） =====
struct BackgroundSelectionButton: View {
    let background: BackgroundType
    let isSelected: Bool
    let isLocked: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            SelectableTile(isSelected: isSelected, action: {
                
                    action()
                
            }) {
                Image(systemName: isLocked ? "lock.fill" : background.icon)
                    .font(.system(size: 18))
                    .foregroundColor(iconColor)
            }

            Text(background.displayName)
                .font(AppFont.body)
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private var iconColor: Color {
        if isLocked {
            return .white.opacity(0.4)
        } else {
            return isSelected ? .white : .white.opacity(0.7)
        }
    }
}
func glossyBubble(color: Color, size: CGFloat) -> some View {
    ZStack {
        // すりガラス風ベース
        Circle()
            .fill(
                RadialGradient(
                    gradient: Gradient(colors: [
                        Color.white.opacity(0.30),
                        color.opacity(0.30),
                        color.opacity(0.18),
                        color.opacity(0.10)
                    ]),
                    center: .init(x: 0.35, y: 0.35),
                    startRadius: 0,
                    endRadius: size * 0.52
                )
            )

        // ガラスの奥行き感（内側の影）
        Circle()
            .fill(
                RadialGradient(
                    gradient: Gradient(colors: [
                        .clear,
                        .clear,
                        color.opacity(0.24),
                        color.opacity(0.38)
                    ]),
                    center: .init(x: 0.6, y: 0.6),
                    startRadius: size * 0.1,
                    endRadius: size * 0.5
                )
            )

        // 縁のグロー（柔らかい白い枠）
        Circle()
            .stroke(
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color.white.opacity(0.5),
                        Color.white.opacity(0.15),
                        Color.white.opacity(0.05),
                        Color.white.opacity(0.3)
                    ]),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.2
            )

        // メインハイライト（上部に大きく）
        Ellipse()
            .fill(
                LinearGradient(
                    gradient: Gradient(colors: [
                        Color.white.opacity(0.9),
                        Color.white.opacity(0.0)
                    ]),
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .frame(width: size * 0.45, height: size * 0.22)
            .offset(x: -size * 0.08, y: -size * 0.22)

        // セカンドハイライト（シャープな点）
        Circle()
            .fill(Color.white.opacity(0.95))
            .frame(width: size * 0.06)
            .offset(x: size * 0.15, y: -size * 0.18)

        // 底部の柔らかい反射
        Ellipse()
            .fill(Color.white.opacity(0.12))
            .frame(width: size * 0.3, height: size * 0.1)
            .offset(x: size * 0.05, y: size * 0.3)
    }
    .background(Color.clear)
}




import SwiftUI
import UIKit

import Combine
import UIKit




import SwiftUI
import SwiftUI
import SwiftUI
import Combine
import UIKit

// --- 即時反映版 KeyboardObserver（アニメなし） ---
final class KeyboardObserver: ObservableObject {
    @Published var height: CGFloat = 0
    private var subs = Set<AnyCancellable>()

    init() {
        let nc = NotificationCenter.default

        nc.publisher(for: UIResponder.keyboardWillChangeFrameNotification)
            .merge(with: nc.publisher(for: UIResponder.keyboardWillShowNotification))
            .compactMap { note -> CGRect? in
                note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            }
            .receive(on: RunLoop.main)
            .sink { [weak self] end in
                guard let self else { return }
                let screenH = UIScreen.main.bounds.height
                self.height = max(0, screenH - end.minY) // ← 即時代入
            }
            .store(in: &subs)

        nc.publisher(for: UIResponder.keyboardWillHideNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.height = 0 // ← 即時代入
            }
            .store(in: &subs)
    }
}

// ===== プレウォーマー（再利用用） =====
struct TextEditorPrewarmer: View {
    @State private var done = false
    var body: some View {
        Group {
            if !done {
                TextEditor(text: .constant("A"))
                    .frame(width: 1, height: 1)     // 極小
                    .opacity(0.01)                  // ほぼ不可視
                    .allowsHitTesting(false)        // タップ無効
                    .accessibilityHidden(true)      // アクセシビリティ非表示
                    .onAppear { done = true }       // 初回だけロードして自壊
            }
        }
    }
}

import SwiftUI

// ===== 修正版 PostInputSheet（TextEditorタップでキーボードを降ろさない） =====
struct PostInputSheet: View {
    @Binding var show: Bool
    @Binding var text: String
    @Binding var selectedTags: Set<String>
    @Binding var isPrivatePost: Bool
    var recentTagOrder: [String]
    var onSubmit: (String, [String], Bool) -> Void

    @FocusState private var isFocused: Bool
    @StateObject private var keyboard = KeyboardObserver()
    @StateObject private var tagStore = TagStore.shared
    @EnvironmentObject private var premiumStatus: PremiumStatus
    @State private var customTagDraft = ""
    @State private var isAddingTag = false
    @State private var showTagLimitAlert = false
    @State private var draggedTag: String?
    @ObservedObject private var rewardedAdManager = RewardedAdManager.shared
    @State private var editorWidth: CGFloat = 0
    @State private var committedEditorText: String = ""
    @FocusState private var isCustomTagFocused: Bool
    private let maxChars = 280
    private let maxTagChars = 20
    private var isSE3: Bool { UIScreen.main.nativeBounds.height <= 1334 }

    /// 新規作成タグを「先頭ブースト」する時間窓（10 分）。この時間内に作った
    /// タグは使用頻度 0 でも先頭近くに置き、作ったばかりのタグを見つけやすくする。
    private static let recentlyCreatedBoostWindow: TimeInterval = 10 * 60

    /// 直近の使用頻度順にソートしたタグ一覧。
    /// 並び順: 直近作成（10 分以内・新しい順）→ 使用頻度順 → ライブラリ残り
    private var sortedTagsForInput: [String] {
        let librarySet = Set(tagStore.library)
        let hidden = tagStore.hiddenInPostInput
        let now = Date()

        // 1) 直近 10 分以内に作成（または再追加）されたタグ。新しい順。
        let recentlyCreated: [String] = tagStore.library
            .filter { tag in
                guard let ts = tagStore.tagTimestamps[tag] else { return false }
                return now.timeIntervalSince(ts) < Self.recentlyCreatedBoostWindow
            }
            .sorted { a, b in
                let ta = tagStore.tagTimestamps[a] ?? .distantPast
                let tb = tagStore.tagTimestamps[b] ?? .distantPast
                return ta > tb
            }

        var result = recentlyCreated
        var used = Set(recentlyCreated)

        // 2) 頻度順リストのうちまだ入っていないもの
        for tag in recentTagOrder where librarySet.contains(tag) && !used.contains(tag) {
            result.append(tag)
            used.insert(tag)
        }

        // 3) 頻度順リストに無いライブラリタグ（使用実績なしの古いタグ）
        for tag in tagStore.library where !used.contains(tag) {
            result.append(tag)
            used.insert(tag)
        }

        // 投稿画面でだけ非表示にしたタグは除外（記憶画面のライブラリには残ったまま）
        return result.filter { !hidden.contains($0) }
    }
    private var safeAreaTop: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.windows.first?.safeAreaInsets.top ?? 0
    }
    private var safeAreaBottom: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.windows.first?.safeAreaInsets.bottom ?? 0
    }
    var body: some View {
        ZStack {
            // 背景：タップ/下スワイプでキーボード閉じる or シート閉じる
            ModalScrimLayer()
                .contentShape(Rectangle())
                .onTapGesture {
                    if keyboard.height > 0 { dismissKeyboard() } else { closeSheet() }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 16)
                        .onEnded { v in if v.translation.height > 40 { dismissKeyboard() } }
                )

            VStack(spacing: 0) {
                    RPGWindow(
                        title: L.postWindowTitle,
                        contentScrimOpacity: 0.0,
                        trailing: {
                            CloseButton(action: requestCloseSheet)
                        },
                        content: {
                                VStack(alignment: .leading, spacing: 10) {
                                        ZStack(alignment: .topLeading) {
                                            TextEditor(text: $text)
                                                .font(.custom("ZenMaruGothic-Regular", size: 16))
                                                .focused($isFocused)
                                                .tint(.white)
                                                .frame(maxHeight: .infinity)
                                                .padding(isSE3 ? 10 : 12)
                                                .foregroundColor(.white)
                                                .scrollContentBackground(.hidden)
                                                .onChange(of: text) { _, new in
                                                    if new.count > maxChars { text = String(new.prefix(maxChars)) }
                                                }

                                            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                                Text(L.postPlaceholder)
                                                    .font(.custom("ZenMaruGothic-Regular", size: 16))
                                                    .foregroundStyle(.white.opacity(0.45))
                                                    .padding(.top, isSE3 ? 16 : 20)
                                                    .padding(.leading, isSE3 ? 14 : 18)
                                                    .allowsHitTesting(false)
                                            }
                                        }
                                        .background(
                                            GeometryReader { proxy in
                                                Color.clear
                                                    .onAppear { editorWidth = proxy.size.width }
                                                    .onChange(of: proxy.size.width) { _, newWidth in
                                                        editorWidth = newWidth
                                                    }
                                            }
                                        )
                                        .postInputAreaSurface()

                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(L.tagsLabel)
                                                .font(.custom("ZenMaruGothic-Regular", size: 11))
                                                .foregroundStyle(.white.opacity(0.56))

                                            ScrollView(.vertical, showsIndicators: false) {
                                            FlowLayout(spacing: 6) {
                                                Button {
                                                    // 上限は「投稿画面に表示されているタグ数」で判定。
                                                    // 投稿画面で非表示にしたタグは枠を消費しない。
                                                    if !premiumStatus.isPremium && sortedTagsForInput.count >= 3 {
                                                        showTagLimitAlert = true
                                                        return
                                                    }
                                                    isAddingTag = true
                                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                                        isCustomTagFocused = true
                                                    }
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        Image(systemName: "plus")
                                                            .font(.system(size: 10, weight: .semibold))
                                                        Text(L.add)
                                                            .font(.custom("ZenMaruGothic-Regular", size: 12))
                                                            .fontWeight(.medium)
                                                            .lineLimit(1)
                                                            .fixedSize(horizontal: true, vertical: false)
                                                    }
                                                    .foregroundStyle(.white.opacity(0.88))
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 6)
                                                    .background(
                                                        Capsule(style: .continuous)
                                                            .fill(Color.white.opacity(0.08))
                                                    )
                                                    .overlay(
                                                        Capsule(style: .continuous)
                                                            .stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                                                    )
                                                }
                                                .buttonStyle(.plain)
                                                .contentShape(Rectangle())

                                                if isAddingTag {
                                                    HStack(spacing: 6) {
                                                        TextField(L.yourTag, text: $customTagDraft)
                                                            .font(.custom("ZenMaruGothic-Regular", size: 12))
                                                            .foregroundStyle(.white.opacity(0.92))
                                                            .textInputAutocapitalization(.never)
                                                            .autocorrectionDisabled(true)
                                                            .submitLabel(.done)
                                                            .focused($isCustomTagFocused)
                                                            .frame(minWidth: 64)
                                                            .onChange(of: customTagDraft) { _, newValue in
                                                                if newValue.count > maxTagChars {
                                                                    customTagDraft = String(newValue.prefix(maxTagChars))
                                                                }
                                                            }
                                                            .onSubmit { addTag() }

                                                    }
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 6)
                                                    .background(
                                                        Capsule(style: .continuous)
                                                            .fill(Color.white.opacity(0.06))
                                                    )
                                                    .overlay(
                                                        Capsule(style: .continuous)
                                                            .stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                                                    )
                                                }

                                                ForEach(sortedTagsForInput, id: \.self) { tag in
                                                    let selected = selectedTags.contains(tag)
                                                    Button {
                                                        if selected {
                                                            selectedTags.remove(tag)
                                                        } else {
                                                            selectedTags.insert(tag)
                                                        }
                                                    } label: {
                                                        Text(tag)
                                                            .font(.custom("ZenMaruGothic-Regular", size: 12))
                                                            .fontWeight(selected ? .bold : .regular)
                                                            .foregroundStyle(unifiedSelectionText(selected))
                                                            .padding(.horizontal, 12)
                                                            .padding(.vertical, 6)
                                                            .background(
                                                                Capsule(style: .continuous)
                                                                    .fill(unifiedSelectionFill(selected))
                                                            )
                                                            .overlay(
                                                                Capsule(style: .continuous)
                                                                    .stroke(unifiedSelectionStroke(selected), lineWidth: selected ? 1.25 : 0.8)
                                                            )
                                                            .shadow(color: unifiedSelectionShadow(selected), radius: 10, y: 0)
                                                    }
                                                    .buttonStyle(.plain)
                                                    .contextMenu {
                                                        Button(role: .destructive) {
                                                            selectedTags.remove(tag)
                                                            tagStore.hideFromPostInput(tag)
                                                        } label: {
                                                            Label(L.deleteTag, systemImage: "trash")
                                                        }
                                                    }
                                                    .onDrag {
                                                        draggedTag = tag
                                                        return NSItemProvider(object: NSString(string: tag))
                                                    }
                                                    .onDrop(
                                                        of: ["public.text"],
                                                        delegate: TagDropDelegate(
                                                            target: tag,
                                                            draggedTag: $draggedTag,
                                                            store: tagStore
                                                        )
                                                    )
                                                }
                                            }
                                            // ScrollView の中身に高さ制約をかける。
                                            // キーボード表示中はテキスト編集を優先して 80pt に絞り、
                                            // 非表示時は 150pt までタグ選択エリアを拡張する。
                                            .frame(
                                                maxWidth: .infinity,
                                                alignment: .leading
                                            )
                                            }
                                            .frame(maxHeight: keyboard.height > 0 ? 80 : 150)
                                            .padding(.horizontal, 2)
                                        }

                                        VStack(spacing: isSE3 ? 4 : 5) {
                                            GeometryReader { g in
                                                let p = min(Double(text.count) / Double(maxChars), 1.0)
                                                ZStack(alignment: .leading) {
                                                    RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.15))
                                                    RoundedRectangle(cornerRadius: 4)
                                                        .fill(Color.white.opacity(0.95))
                                                        .frame(width: g.size.width * p)
                                                }
                                            }
                                            .frame(height: isSE3 ? 4 : 5)

                                            HStack(spacing: isSE3 ? 8 : 10) {
                                                Text("\(text.count)/\(maxChars)")
                                                    .font(.footnote)
                                                    .monospacedDigit()
                                                    .foregroundStyle(text.count >= maxChars ? .red : .white.opacity(0.8))
                                                    .frame(width: 58, alignment: .trailing)

                                                Button {
                                                    withAnimation(.easeInOut(duration: 0.2)) {
                                                        isPrivatePost.toggle()
                                                    }
                                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                } label: {
                                                    HStack(spacing: 4) {
                                                        Image(systemName: isPrivatePost ? "lock.fill" : "lock.open")
                                                            .font(.system(size: 12, weight: .medium))
                                                        Text(isPrivatePost ? L.private : L.public)
                                                            .font(.custom("ZenMaruGothic-Regular", size: 10))
                                                    }
                                                    .foregroundStyle(unifiedSelectionText(!isPrivatePost))
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 4)
                                                    .background(
                                                        Capsule(style: .continuous)
                                                            .fill(unifiedSelectionFill(!isPrivatePost))
                                                    )
                                                    .overlay(
                                                        Capsule(style: .continuous)
                                                            .stroke(unifiedSelectionStroke(!isPrivatePost), lineWidth: !isPrivatePost ? 1.25 : 0.8)
                                                    )
                                                    .shadow(color: unifiedSelectionShadow(!isPrivatePost), radius: 10, y: 0)
                                                }
                                                .buttonStyle(.plain)

                                                Spacer()

                                                Button { dismissKeyboard() } label: {
                                                    Label(L.hideKeyboard, systemImage: "keyboard.chevron.compact.down")
                                                        .labelStyle(.iconOnly)
                                                        .imageScale(.medium)
                                                        .foregroundStyle(.white.opacity(0.9))
                                                        .padding(isSE3 ? 4 : 6)
                                                }
                                                .buttonStyle(.plain)

                                                Button {
                                                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                                                    guard !trimmed.isEmpty else { return }
                                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                    onSubmit(trimmed, Array(selectedTags), isPrivatePost)
                                                    text = ""
                                                    selectedTags.removeAll()
                                                    customTagDraft = ""
                                                    isPrivatePost = false
                                                    SFXManager.shared.sendMessage()
                                                    dismissKeyboard()
                                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.9)) { show = false }
                                                } label: {
                                                    HStack(spacing: isSE3 ? 6 : 8) {
                                                        Image(systemName: "bubble.middle.bottom.fill")
                                                        Text(L.postButton)
                                                            .font(AppFont.body)
                                                            .fontWeight(.semibold)
                                                    }
                                                    .padding(.horizontal, isSE3 ? 14 : 16)
                                                    .padding(.vertical, isSE3 ? 7 : 9)
                                                    .whisperSendButtonGlass(isActive: !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                                    .foregroundStyle(.white)
                                                }
                                                .buttonStyle(.plain)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 6)
                                                .contentShape(Rectangle())
                                                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                                .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
                                            }
                                        }
                                    }
                                .padding(10)
                        }
                    )
                    .padding(.horizontal, 16)
            }
            .padding(.top, safeAreaTop)
            .padding(.bottom, max(safeAreaBottom, keyboard.height))

            // プレウォーマー（初回フレームで消える）
            TextEditorPrewarmer()
        }
        .transition(.opacity)
        .compositingGroup()
        .onAppear {
            guard show else { return }
            committedEditorText = text
            isFocused = true
        }
        .alert(
            L.tagLimitReached,
            isPresented: $showTagLimitAlert
        ) {
            Button(L.watchAdToUnlock) {
                rewardedAdManager.showAd { didEarnReward in
                    if didEarnReward {
                        isAddingTag = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            isCustomTagFocused = true
                        }
                    }
                }
            }
            Button(L.cancel, role: .cancel) { }
        } message: {
            Text(L.freeTagLimitMessage)
        }
    }

    private func dismissKeyboard() {
        committedEditorText = text
        isFocused = false
        forceEndEditing()
    }

    private func editorHeight(text: String, width: CGFloat, isSE3: Bool, minHeight: CGFloat, maxHeight: CGFloat) -> CGFloat {
        guard width > 0 else { return minHeight }
        let horizontalPadding: CGFloat = isSE3 ? 20 : 24
        let textViewportWidth = max(width - horizontalPadding, 0)
        let verticalPadding: CGFloat = isSE3 ? 22 : 28
        let desiredHeight = measuredTextHeight(
            for: text.isEmpty ? " " : text,
            width: textViewportWidth,
            font: editorUIFont
        ) + verticalPadding
        return min(max(desiredHeight, minHeight), maxHeight)
    }

    private func measuredTextHeight(for text: String, width: CGFloat, font: UIFont) -> CGFloat {
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        )
        return ceil(bounds.height)
    }

    private var editorUIFont: UIFont {
        UIFont(name: "ZenMaruGothic-Regular", size: 16) ?? .systemFont(ofSize: 16)
    }

    private func closeSheet() {
        guard show else { return }
        SFXManager.shared.playMenuClose()
        show = false
        forceEndEditing()
    }

    private func addTag() {
        guard let created = tagStore.addToLibrary(customTagDraft) else { return }
        selectedTags.insert(created)
        customTagDraft = ""
        isAddingTag = false
        isCustomTagFocused = false
    }

    private func removeTag(_ tag: String) {
        selectedTags.remove(tag)
        tagStore.removeFromLibrary(tag)
        if customTagDraft == tag {
            customTagDraft = ""
        }
        if tagStore.library.isEmpty {
            isAddingTag = false
            isCustomTagFocused = false
        }
    }

    private func requestCloseSheet() {
        guard show else { return }
        SFXManager.shared.playMenuClose()
        show = false
        forceEndEditing()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            forceEndEditing()
        }
    }

    private func forceEndEditing() {
        isFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .forEach { $0.endEditing(true) }
    }
}

private struct TagDropDelegate: DropDelegate {
    let target: String
    @Binding var draggedTag: String?
    let store: TagStore

    func dropEntered(info: DropInfo) {
        guard let draggedTag, draggedTag != target else { return }
        store.moveTag(draggedTag, before: target)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedTag = nil
        return true
    }
}
/*
依存ビュー・モディファイア（既存プロジェクトのものを使用）:
- struct RPGWindow<Content: View>: View { init(title: String, trailing: @escaping () -> some View, content: @escaping () -> Content) }
- struct RPGPanel: ViewModifier { init(inset: Bool = false) }
- enum SFXManager { static var shared: Self { get } ; func playMenuClose() }
*/
// MARK: - AdMob Banner View

struct AdBannerView: UIViewRepresentable {
    /// 画面幅に合わせた adaptive banner を表示。未指定時は UIScreen から取得。
    let width: CGFloat

    init(width: CGFloat = UIScreen.main.bounds.width) {
        self.width = width
    }

    func makeUIView(context: Context) -> BannerView {
        let adSize = currentOrientationAnchoredAdaptiveBanner(width: width)
        let banner = BannerView(adSize: adSize)
        banner.adUnitID = "ca-app-pub-3940256099942544/2934735716"
        banner.backgroundColor = .clear
        banner.isOpaque = false

        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let rootViewController = windowScene.windows.first?.rootViewController {
            banner.rootViewController = rootViewController
        }

        banner.load(Request())
        return banner
    }

    func updateUIView(_ uiView: BannerView, context: Context) {}
}

// MARK: - Interstitial Ad Manager

final class InterstitialAdManager: NSObject, ObservableObject, FullScreenContentDelegate {
    static let shared = InterstitialAdManager()
    @Published var interstitialAd: InterstitialAd?
    @Published private(set) var isPresenting: Bool = false
    @Published private(set) var isTransitioning: Bool = false

    // テスト用広告ユニットID
    private let adUnitID = "ca-app-pub-3940256099942544/4411468910"

    private override init() {
        super.init()
        loadAd()
    }

    func loadAd() {
        Task { [weak self] in
            guard let self else { return }
            do {
                let ad = try await InterstitialAd.load(with: adUnitID, request: Request())
                DispatchQueue.main.async {
                    self.interstitialAd = ad
                    self.interstitialAd?.fullScreenContentDelegate = self
                    print("✅ インタースティシャル広告のロードに成功")
                }
            } catch {
                print("❌ インタースティシャル広告のロードに失敗: \(error.localizedDescription)")
            }
        }
    }

    @MainActor
    func showAd() {
        guard !isPresenting, !isTransitioning else { return }
        guard UIApplication.shared.applicationState == .active else {
            print("⚠️ アプリ非アクティブ中のため広告表示をスキップ")
            return
        }
        guard let interstitialAd = interstitialAd else {
            print("⚠️ インタースティシャル広告がまだロードされていません")
            loadAd()
            return
        }

        guard let rootViewController = topMostViewController() else {
            print("❌ rootViewControllerが見つかりません")
            return
        }

        guard rootViewController.presentedViewController == nil else {
            print("⚠️ 既に別の画面が表示中のため広告表示をスキップ")
            return
        }

        do {
            try interstitialAd.canPresent(from: rootViewController)
        } catch {
            print("❌ インタースティシャル広告の事前チェック失敗: \(error.localizedDescription)")
            loadAd()
            return
        }

        isTransitioning = true
        interstitialAd.present(from: rootViewController)
    }

    @MainActor
    private func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        let root = scenes
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
        guard var top = root else { return nil }
        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }

    // MARK: - FullScreenContentDelegate
    func adWillPresentFullScreenContent(_ ad: any FullScreenPresentingAd) {
        isPresenting = true
        isTransitioning = false
    }

    func adDidDismissFullScreenContent(_ ad: any FullScreenPresentingAd) {
        print("📱 インタースティシャル広告が閉じられました")
        isPresenting = false
        isTransitioning = false
        interstitialAd = nil
        // 広告が閉じられたら次の広告をロード
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.loadAd() }
    }

    func ad(_ ad: any FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        print("❌ インタースティシャル広告の表示に失敗: \(error.localizedDescription)")
        isPresenting = false
        isTransitioning = false
        interstitialAd = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.loadAd() }
    }
}

// MARK: - Rewarded Ad Manager

final class RewardedAdManager: NSObject, ObservableObject, FullScreenContentDelegate {
    static let shared = RewardedAdManager()
    @Published var rewardedAd: RewardedAd?
    @Published var userDidEarnReward = false
    @Published private(set) var isPresenting: Bool = false
    @Published private(set) var isTransitioning: Bool = false
    var isAdReady: Bool { rewardedAd != nil }
    private var pendingCompletion: ((Bool) -> Void)? = nil

    // テスト用広告ユニットID
    private let adUnitID = "ca-app-pub-3940256099942544/1712485313"

    private override init() {
        super.init()
        loadAd()
    }

    func loadAd() {
        Task { [weak self] in
            guard let self else { return }
            do {
                let ad = try await RewardedAd.load(with: adUnitID, request: Request())
                DispatchQueue.main.async {
                    self.rewardedAd = ad
                    self.rewardedAd?.fullScreenContentDelegate = self
                    print("✅ リワード広告のロードに成功")
                }
            } catch {
                print("❌ リワード広告のロードに失敗: \(error.localizedDescription)")
            }
        }
    }

    @MainActor
    func showAd(completion: @escaping (Bool) -> Void) {
        guard !isPresenting, !isTransitioning else {
            completion(false)
            return
        }
        guard UIApplication.shared.applicationState == .active else {
            completion(false)
            return
        }
        guard let rewardedAd = rewardedAd else {
            print("⚠️ リワード広告がまだロードされていません")
            loadAd()
            completion(false)
            return
        }

        guard let rootViewController = topMostViewController() else {
            print("❌ rootViewControllerが見つかりません")
            completion(false)
            return
        }

        guard rootViewController.presentedViewController == nil else {
            completion(false)
            return
        }

        do {
            try rewardedAd.canPresent(from: rootViewController)
        } catch {
            print("❌ リワード広告の事前チェック失敗: \(error.localizedDescription)")
            loadAd()
            completion(false)
            return
        }

        isTransitioning = true
        pendingCompletion = completion
        rewardedAd.present(from: rootViewController) { [weak self] in
            let reward = rewardedAd.adReward
            print("🎁 リワード獲得: \(reward.amount) \(reward.type)")
            DispatchQueue.main.async {
                self?.userDidEarnReward = true
                self?.pendingCompletion?(true)
                self?.pendingCompletion = nil
            }
        }
    }

    @MainActor
    private func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        let root = scenes
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController
        guard var top = root else { return nil }
        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }

    // MARK: - FullScreenContentDelegate
    func adWillPresentFullScreenContent(_ ad: any FullScreenPresentingAd) {
        isPresenting = true
        isTransitioning = false
    }

    func adDidDismissFullScreenContent(_ ad: any FullScreenPresentingAd) {
        print("📱 リワード広告が閉じられました")
        isPresenting = false
        isTransitioning = false
        rewardedAd = nil
        if pendingCompletion != nil {
            pendingCompletion?(false)
            pendingCompletion = nil
        }
        // 広告が閉じられたら次の広告をロード
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.loadAd() }
    }

    func ad(_ ad: any FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: Error) {
        print("❌ リワード広告の表示に失敗: \(error.localizedDescription)")
        isPresenting = false
        isTransitioning = false
        rewardedAd = nil
        pendingCompletion?(false)
        pendingCompletion = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.loadAd() }
    }
}

// MARK: - BubbleSNSView (機能はそのまま / 実装を簡素化)

struct BubbleSNSView: View {
    // ==== State ====
    @State private var bubbles: [Bubble] = []          // タイムライン（自分+他人すべて）
    @State private var initialBubblesLoaded = false    // 初回ロード完了フラグ
    @State private var showPostFailureAlert = false     // 投稿失敗時のエラーアラート

    // 他人バブルのリアルタイム取り込み用
    @State private var otherBubblesListener: ListenerRegistration? = nil
    @State private var otherBubblesPool: [QueryDocumentSnapshot] = []
    @State private var hasReceivedInitialOthersSnapshot = false
    @State private var bubblesReady = false             // 全バブル配置完了まで非表示
    @State private var appOpacity: Double = 0           // 起動時はバブルをフェードイン表示
    @AppStorage(DefaultsKey.maxBubbleCount) private var maxBubbleCount: Int = 7
    @AppStorage(DefaultsKey.appLanguage) private var appLanguage: String = AppLanguage.defaultLanguage.rawValue
    @State private var miniBubbles: [MiniBubble] = []
    @State private var selectedBubble: Bubble? = nil
    // ★ myTimelineBubble 廃止 — 自分のバブルも bubbles 配列で管理
    // 自分のバブルは bubbles 内で isMine == true のもの（便利 computed property）
    private var myTimelineBubble: Bubble? { bubbles.first(where: \.isMine) }

    /// ★ 表示用: 自分バブルを必ず含め、残りを他人バブルで maxBubbleCount に収める
    private var visibleBubbles: [Bubble] {
        let mine = bubbles.filter(\.isMine)
        let others = bubbles.filter { !$0.isMine }
        let othersSlot = max(maxBubbleCount - mine.count, 0)
        return mine + Array(others.prefix(othersSlot))
    }

    // 高密度時はサイズ/間隔を自動で詰めて、設定個数を満たしやすくする
    private var effectiveBubbleSizeRange: ClosedRange<CGFloat> {
        let base: ClosedRange<CGFloat>
        switch maxBubbleCount {
        case 10...: base = 40...64
        case 9:     base = 44...70
        case 8:     base = 48...78
        default:    base = 52...86
        }
        // 小画面（iPhone SE 系など Height ≤ 700pt）では可動域が縮むため、
        // バブル径を約 20% 縮めて placeWithoutOverlap の失敗率を下げる
        let shrinkFactor: CGFloat = viewSize.height <= 700 ? 0.80 : 1.0
        return (base.lowerBound * shrinkFactor)...(base.upperBound * shrinkFactor)
    }

    private var effectiveOverlapGap: CGFloat {
        let base: CGFloat
        switch maxBubbleCount {
        case 10...: base = 26
        case 9:     base = 30
        case 8:     base = 36
        default:    base = UIConst.overlapGap + 8  // 42
        }
        // 小画面ではバブル径を 20% 縮めているため、ギャップも同比率で縮めないと
        // 相対的に広すぎて placeWithoutOverlap が失敗し、表示個数が減る
        let shrinkFactor: CGFloat = viewSize.height <= 700 ? 0.70 : 1.0
        return base * shrinkFactor
    }

    @State private var myRecentMessages: [(message: String, timestamp: Date)] = []
    @State private var myMessageRotationIndex: Int = 0
    @AppStorage("profanityFilterEnabled") private var profanityFilterEnabled: Bool = false
    @AppStorage(DefaultsKey.bubblePeekEnabled) private var bubblePeekEnabled: Bool = false
    @State private var peekingBubbleIDs: Set<UUID> = []
    @State private var peekOpacities: [UUID: Double] = [:]
    @State private var peekTimerA: Timer? = nil
    @State private var peekTimerB: Timer? = nil
    @State private var peekQueueA: [UUID] = []
    @State private var peekQueueB: [UUID] = []
    private let bannedWords: Set<String> = [
        // --- 基本的な暴言・罵倒 ---
        "死ね", "しね", "シネ", "氏ね", "タヒね", "ﾀﾋね", "4ね", "〇ね", "死.ね", "死_ね", "死・ね", "死ねよ", "死ねばいい", "死ねカス",
        "殺す", "ころす", "コロス", "ぶっ殺す", "ぶち殺す", "刺す", "ぶん殴る", "蹴る", "暴力", "殺害", "呪う",
        "バカ", "ばか", "馬鹿", "アホ", "あほ", "カス", "ごみ", "ゴミ", "ゴミクズ", "クズ", "ゴミ人間", "ドブ", "雑魚", "ざこ",
        "うざい", "ウザい", "うぜえ", "キモい", "きもい", "キモ", "キモすぎ", "気持ち悪い", "キモ男", "キモ女", "だまれ", "黙れ", "消えろ", "消えて", "どっか行け",
        "くそ", "クソ", "くそったれ", "クソ野郎", "糞", "糞野郎", "糞人間", "クソガキ", "ボケ", "アホンダラ", "ドアホ", "ドバカ", "ポンコツ", "無能",
        "頭悪い", "低能", "低脳", "知恵遅れ", "精神異常", "精神病", "障害", "障害者", "ガイジ", "池沼", "知障", "老害", "基地外", "キチガイ",
        
        // --- 差別・侮辱・外見系 ---
        "ブス", "デブ", "チビ", "ハゲ", "ブサイク", "キモ顔", "グロ", "グロい", "整形", "醜い", "不細工", "奇形", "ドブス", "顔面崩壊",
        "女のくせに", "男のくせに", "まんさん", "ちんさん", "腐女子", "ホモ", "オカマ", "ゲイ", "レズ", "メンヘラ", "ヤリマン", "ビッチ", "尻軽",
        "童貞", "処女厨", "非モテ", "陰キャ", "陽キャ", "発達障害", "発達", "精神病", "うつ", "統失", "糖質", "人格障害",

        // --- 性的・下品 ---
        "エロ", "変態", "セックス", "セクロス", "性行為", "レイプ", "強姦", "性犯罪", "性処理", "援交", "売春", "風俗", "ヤリ捨て", "ビデオ", "AV",
        "ちんこ", "チンコ", "ち◯こ", "ち○こ", "まんこ", "マンコ", "ま◯こ", "ま○こ", "チンポ", "ペニス", "ザーメン", "射精", "勃起", "スケベ", "えっち",
        "おっぱい", "乳首", "ちくび", "乳", "パイパン", "陰部", "下半身", "裸", "ヌード", "エロ画像", "AV女優",

        // --- ネットスラング・煽り ---
        "オワコン", "カス", "雑魚", "論破", "ガキ", "アホガキ", "マジで終わってる", "センスない", "頭おかしい", "きっしょ", "ドン引き", "しょぼい", "にわか", "バーカ", "ダサい",
        "ゴミゲー", "クソゲー", "クソアプリ", "詐欺アプリ", "バグだらけ", "誰得", "オタク死ね", "信者", "アンチ", "害悪", "民度低い",

        // --- 英語・外来語・伏せ字表現 ---
        "fuck", "f*ck", "f**k", "shit", "suck", "asshole", "idiot", "loser", "moron", "bitch", "jerk",
        "baka", "kuso", "die", "go die", "kill yourself", "kys", "retard",

        // --- その他強め ---
        "いらない子", "消えてくれ", "生きる価値ない", "価値ない", "ゴミみたい", "人間の屑", "存在するな", "地獄行け", "終わってる", "どうしようもない", "哀れ"
    ]
    
    func containsBannedWord(in message: String) -> Bool {
        let normalized = message.lowercased()
        return bannedWords.contains { word in
            normalized.localizedStandardContains(word)
        }
    }

    private func bubblePreviewText(_ message: String, limit: Int = 10) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let head = String(trimmed.prefix(limit))
        return trimmed.count > limit ? "\(head)..." : head
    }

    @ViewBuilder
    private func bubblePeekOverlay(for bubble: Bubble) -> some View {
        if bubblePeekEnabled && peekingBubbleIDs.contains(bubble.id) {
            let preview = bubblePreviewText(bubble.message)
            if !preview.isEmpty {
                Text(preview)
                    .font(.custom("ZenMaruGothic-Regular", size: max(9, bubble.size * 0.14)))
                    .foregroundStyle(bubble.bubbleColorType == .black ? Color.white : Color.black.opacity(0.82))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .frame(width: bubble.size * 0.78)
                    .opacity(peekOpacities[bubble.id] ?? 0)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func myBubbleSweepRing(for bubble: Bubble, time: TimeInterval) -> some View {
        let sweepAngle = Angle.degrees((time * 150).truncatingRemainder(dividingBy: 360))
        let sweepStroke = AngularGradient(
            gradient: Gradient(stops: [
                .init(color: .clear,                location: 0.00),
                .init(color: .clear,                location: 0.35),
                .init(color: .white.opacity(0.95),  location: 0.50),
                .init(color: .clear,                location: 0.65),
                .init(color: .clear,                location: 1.00)
            ]),
            center: .center,
            angle: sweepAngle
        )
        let style = StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
        switch shapeType {
        case .star:
            StarShape()
                .stroke(sweepStroke, style: style)
                .rotationEffect(bubble.rotation)
                .blur(radius: 0.9)
        case .snowflake:
            SnowflakeShape()
                .stroke(sweepStroke, style: style)
                .rotationEffect(bubble.rotation)
                .blur(radius: 0.9)
        case .speechBubble:
            SpeechBubbleShape(tailLeft: bubble.tailLeft)
                .stroke(sweepStroke, style: style)
                .blur(radius: 0.9)
        case .heart:
            HeartShape()
                .stroke(sweepStroke, style: style)
                .blur(radius: 0.9)
        default:
            Circle()
                .stroke(sweepStroke, style: style)
                .blur(radius: 0.9)
        }
    }
    
    /// キューが空なら全バブルをシャッフルして補充（もう片方のスロット表示中のものを後回しにする）
    private func refillPeekQueue(isSlotA: Bool) {
        let allIDs = visibleBubbles.map(\.id).shuffled()
        if isSlotA { peekQueueA = allIDs } else { peekQueueB = allIDs }
    }

    /// キューから次の1個を取り出す（現在表示中のものはスキップ）
    private func nextFromQueue(isSlotA: Bool) -> UUID? {
        while true {
            if isSlotA {
                if peekQueueA.isEmpty { refillPeekQueue(isSlotA: true) }
                guard !peekQueueA.isEmpty else { return nil }
                let id = peekQueueA.removeFirst()
                // もう片方のスロットが今表示中なら飛ばす
                if peekingBubbleIDs.contains(id) && peekQueueA.isEmpty == false { continue }
                // まだ画面上に存在するか確認
                if visibleBubbles.contains(where: { $0.id == id }) { return id }
            } else {
                if peekQueueB.isEmpty { refillPeekQueue(isSlotA: false) }
                guard !peekQueueB.isEmpty else { return nil }
                let id = peekQueueB.removeFirst()
                if peekingBubbleIDs.contains(id) && peekQueueB.isEmpty == false { continue }
                if visibleBubbles.contains(where: { $0.id == id }) { return id }
            }
        }
    }

    /// チラ見えスロット1個分を独立ローテーション（キュー方式で1周保証）
    private func rotatePeekSlot(isSlotA: Bool) {
        guard bubblePeekEnabled, bubblesReady else { return }

        // バブルが3個未満なら少し待ってリトライ
        guard visibleBubbles.count >= 3 else {
            let retry = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { _ in
                DispatchQueue.main.async { rotatePeekSlot(isSlotA: isSlotA) }
            }
            if isSlotA { peekTimerA = retry } else { peekTimerB = retry }
            return
        }

        guard let newID = nextFromQueue(isSlotA: isSlotA) else { return }

        // フェードイン
        peekingBubbleIDs.insert(newID)
        peekOpacities[newID] = 0
        DispatchQueue.main.async {
            withAnimation(.easeIn(duration: 0.6)) {
                peekOpacities[newID] = 1.0
            }
        }

        // 表示時間（3〜5秒）後にフェードアウト→次へ
        let displayDuration = Double.random(in: 3...5)
        let timer = Timer.scheduledTimer(withTimeInterval: displayDuration, repeats: false) { _ in
            DispatchQueue.main.async {
                withAnimation(.easeOut(duration: 0.6)) {
                    peekOpacities[newID] = 0
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    peekingBubbleIDs.remove(newID)
                    peekOpacities.removeValue(forKey: newID)
                    let gap = Double.random(in: 0.3...1.2)
                    let next = Timer.scheduledTimer(withTimeInterval: gap, repeats: false) { _ in
                        DispatchQueue.main.async { rotatePeekSlot(isSlotA: isSlotA) }
                    }
                    if isSlotA { peekTimerA = next } else { peekTimerB = next }
                }
            }
        }
        if isSlotA { peekTimerA = timer } else { peekTimerB = timer }
    }

    /// チラ見えローテーション開始：2スロットを独立タイミングで回す
    private func startPeekRotation() {
        stopPeekRotation()
        guard bubblePeekEnabled else { return }
        guard !showMenu, !showSettings, !showInput, !showOverlay, !showDiaryOverlay else { return }
        // キューをリセット
        peekQueueA = visibleBubbles.map(\.id).shuffled()
        peekQueueB = visibleBubbles.map(\.id).shuffled()
        // スロットAは1.5秒後、スロットBは3〜4秒後にずらして開始
        let offsetA = 1.5
        let offsetB = Double.random(in: 3.0...4.0)
        peekTimerA = Timer.scheduledTimer(withTimeInterval: offsetA, repeats: false) { _ in
            DispatchQueue.main.async { rotatePeekSlot(isSlotA: true) }
        }
        peekTimerB = Timer.scheduledTimer(withTimeInterval: offsetB, repeats: false) { _ in
            DispatchQueue.main.async { rotatePeekSlot(isSlotA: false) }
        }
    }

    /// チラ見えローテーション停止
    private func stopPeekRotation() {
        peekTimerA?.invalidate()
        peekTimerB?.invalidate()
        peekTimerA = nil
        peekTimerB = nil
        peekQueueA.removeAll()
        peekQueueB.removeAll()
        peekingBubbleIDs.removeAll()
        peekOpacities.removeAll()
    }

    private func refreshPeekRotationIfNeeded() {
        if bubblePeekEnabled && bubblesReady && !showMenu && !showSettings && !showInput && !showOverlay && !showDiaryOverlay {
            startPeekRotation()
        } else {
            stopPeekRotation()
        }
    }

    /// ★ 前回の自分カード（コンパイラ負荷軽減のため抽出）
    @ViewBuilder
    private var lastPostCardOverlay: some View {
        if showLastPostCard && !isChromeHidden {
            lastPostCardContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, viewSize.height * 0.12)
                .transition(.opacity)
                .allowsHitTesting(false)
                .zIndex(5)
        }
    }

    /// カード本体（glassEffect はここに直接適用）
    @ViewBuilder
    private var lastPostCardContent: some View {
        let cardTextColor: Color = .white
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        if #available(iOS 26.0, *) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11))
                    Text(lastPostCardTime)
                        .font(.roundedUI(11))
                    Spacer()
                }
                .foregroundStyle(cardTextColor.opacity(0.92))
                HStack(spacing: 0) {
                    Text(L.previousPost)
                        .font(.custom("ZenMaruGothic-Regular", size: 12))
                        .foregroundStyle(cardTextColor.opacity(0.92))
                    Text(lastPostCardMessage)
                        .font(.custom("ZenMaruGothic-Regular", size: 14))
                        .foregroundStyle(cardTextColor)
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .frame(maxWidth: 300)
            .background(shape.fill(.black.opacity(0.45)))
            .glassEffect(.clear, in: shape)
            .overlay(shape.stroke(.white.opacity(0.18), lineWidth: 0.8).allowsHitTesting(false))
        } else {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11))
                    Text(lastPostCardTime)
                        .font(.roundedUI(11))
                    Spacer()
                }
                .foregroundStyle(cardTextColor.opacity(0.92))
                HStack(spacing: 0) {
                    Text(L.previousPost)
                        .font(.custom("ZenMaruGothic-Regular", size: 12))
                        .foregroundStyle(cardTextColor.opacity(0.92))
                    Text(lastPostCardMessage)
                        .font(.custom("ZenMaruGothic-Regular", size: 14))
                        .foregroundStyle(cardTextColor)
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .frame(maxWidth: 300)
            .background(shape.fill(.black.opacity(0.55)))
            .overlay(shape.stroke(.white.opacity(0.18), lineWidth: 0.8).allowsHitTesting(false))
        }
    }

    private enum LastPostCardTrigger {
        case launch
    }

    /// ★ 前回の自分カード表示
    private func showLastPostCardIfNeeded(trigger: LastPostCardTrigger) {
        // メニュー等が開いていたら表示しない
        guard !isChromeHidden else { return }
        // 既に表示中なら何もしない
        guard !showLastPostCard else { return }
        // 自分の最新投稿を取得
        guard let latest = myBubbles.first else { return }
        // カード内容をセット
        let msg = latest.message.trimmingCharacters(in: .whitespacesAndNewlines)
        lastPostCardMessage = String(msg.prefix(20)) + (msg.count > 20 ? "…" : "")
        lastPostCardTime = relativeTime(from: latest.timestamp)
        UserDefaults.standard.set(Date(), forKey: DefaultsKey.lastPostCardShownAt)
        // ゆっくりフェードイン
        withAnimation(.easeIn(duration: 1.2)) {
            showLastPostCard = true
        }
        // 5秒表示後にゆっくりフェードアウト
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
            withAnimation(.easeOut(duration: 1.2)) {
                showLastPostCard = false
            }
        }
    }

    @State private var showInput = false
    @State private var newMessage = ""
    @State private var newMessageTags: Set<String> = []
    @State private var newMessageIsPrivate = false
    @State private var showOverlay = false
    @State private var viewSize: CGSize = .zero
    @State private var explodingBubbleIDs: Set<UUID> = []
    @State private var fadingInBubbleIDs: Set<UUID> = []
    @State private var fadingOutBubbleIDs: Set<UUID> = []
    @State private var tappedBubbleScale: CGFloat = 1.0
    @State private var pressingBubbleID: UUID? = nil
    @State private var shapeType: ShapeType = .glossyBubble
    @State private var backgroundType: BackgroundType = .horizon
    @State private var isRandomShape: Bool = false
    @State private var isRandomBackground: Bool = false
    @State private var selectedBubbleColors: Set<BubbleColor> = [.pastelBlue]
    @State private var showMenu = false
    @State private var showSettings = false
    @State private var lightOpacities: [Double] = Array(repeating: 0.4, count: 8)
    @State private var lightPositions: [CGPoint] = []
    @State private var cloudOffsets: [CGFloat] = Array(repeating: 0, count: 3)

    // インタースティシャル広告
    @StateObject private var interstitialAdManager = InterstitialAdManager.shared
    @AppStorage("postCount") private var postCount: Int = 0

    // レビュー促進
    @AppStorage(DefaultsKey.reviewForegroundCount) private var reviewForegroundCount: Int = 0
    @AppStorage(DefaultsKey.reviewLastForegroundDate) private var reviewLastForegroundDate: Double = 0
    @AppStorage(DefaultsKey.reviewCompleted) private var reviewCompleted: Bool = false
    @State private var showReviewPrompt = false

    // リワード広告
    @StateObject private var rewardedAdManager = RewardedAdManager.shared
    @State private var overlayOpacity: Double = 0.0
    @State private var popScale: CGFloat = 0.6
    // 新:
    @State private var likedDocIds: Set<String> = []
    @State private var blockedUserIds: Set<String> = []
    // 通報・ブロック（バブルoverlay用）
    @State private var overlayReportTarget: Bubble? = nil
    @State private var overlayShowReportSheet = false
    @State private var overlayShowReportSuccess = false
    @State private var overlayBlockTarget: Bubble? = nil
    @State private var overlayShowBlockConfirm = false
    @State private var showDiaryOverlay = false
    @State private var showTermsAgreement = !TermsAgreementManager.hasAgreed
    @State private var onboardingExitBlackOpacity: Double = 0
    @State private var launchSplashActive = false
    @State private var launchSplashHasPlayed = false
    @State private var launchSplashStartedAt: Date? = nil
    @State private var launchSplashContentOpacity: Double = 1
    @State private var launchSplashContentBlur: CGFloat = 0
    @State private var launchSplashAmbientPlayer: AVAudioPlayer?
    @State private var waveOffset: CGFloat = 0
    @State private var gradientRotation: Double = 0
    @State private var fireWorkPhase: Double = 0
    @State private var abstractPhase: Double = 0
    @State private var sunsetGlowScale: CGFloat = 1.0
    @State private var sunsetGlowOpacity: Double = 0.6
    @State private var currentPhrase: String? = nil
    @State private var phase: DayPhase = .from()
    private var currentPhrases: [String] { phrasesByPhase[phase] ?? [] }
    @State private var overlayPanelOpacity: Double = 0
    @State private var overlayPanelScale: CGFloat = 0.95
    @State private var overlayBottomLineScale: CGFloat = 0
    @State private var overlayLabelSize: CGSize = .zero
    @State private var overlayIsInteractive = false
    @State private var overlayTranslatedText: String? = nil
    @State private var overlayTranslationSourceText: String = ""
    @State private var overlayTranslationSourceLanguageCode: String? = nil
    @State private var overlayTranslationBubbleKey: String? = nil
    @State private var overlayTranslationConfiguration: TranslationSession.Configuration? = nil
    @State private var overlayIsTranslating = false
    @State private var overlayShowOriginalText = false
    @State private var bubbleTranslationCache: [String: CachedBubbleTranslation] = [:]
    @State private var bubbleTapLock = false
    @State private var myBubbles: [Bubble] = []        // ★自分の日記
    @State private var bgmVolume: Float = 0.8
    @State private var sfxVolume: Float = 0.8
    @State private var messageSpeed: MessageSpeed = .normal
    private var isChromeHidden: Bool { showMenu || showSettings || showDiaryOverlay || showInput || showOverlay }
    @State private var likedListener: ListenerRegistration? = nil
    @State private var blockedListener: ListenerRegistration? = nil
    // ・・・既存の @State 群の続きに追加
    @State private var typewriterText: String = ""
    @State private var typewriterTask: Task<Void, Never>? = nil
    @State private var phraseTypewriterText: String = ""
    @State private var phraseFullText: String = ""
    @State private var phraseTypewriterTask: Task<Void, Never>? = nil
    @State private var likeAnimating: Bool = false // いいねスケールアニメ用
    @State private var likedPosts: [Bubble] = []
    @StateObject private var tagStore = TagStore.shared

    /// 使用回数順タグ（投稿画面用）— tagStore の全マッピングから集計
    private var recentFrequencyTagOrder: [String] {
        // ライブラリ追加順を返す（削除等で順序が揺れないよう安定化）。
        // 以前は使用頻度順だったが、同カウントのタイブレーカーが辞書順依存で
        // 並びがバラついていた。ユーザー視点で予測しやすい「自分が追加した順」に統一。
        return tagStore.library
    }

    @State private var myDiaryCursor: QueryDocumentSnapshot? = nil
    @State private var hasMoreMyDiary: Bool = true
    @State private var isLoadingMyDiaryPage: Bool = false
    @State private var likedSortedDocIds: [String] = []
    @State private var likedLoadedCount: Int = 0
    @State private var hasMoreLikedDiary: Bool = true
    @State private var isLoadingLikedDiaryPage: Bool = false
    @State private var isLoadingDiaryRemotePage: Bool = false
    @State private var prewarmSettings = false
    @State private var authReadyObserver: NSObjectProtocol? = nil
    @State private var timeZoneObserver: NSObjectProtocol? = nil
    @State private var retroBreathAmount: Double = 0
    @State private var retroBreathStarted = false
    @State private var retroOccasionalBlurBoost: CGFloat = 0
    @State private var retroOccasionalBlurTask: Task<Void, Never>? = nil
    
    // ★ 低/高トーン
    @State private var messageTone: MessageTone = .low

    @State private var lastPoppedDocId: String? = nil
    @State private var persistentMyBubble: Bubble? = nil
    // ★ 前回の自分カード
    @State private var showLastPostCard = false
    @State private var lastPostCardMessage: String = ""
    @State private var lastPostCardTime: String = ""
    @State private var didEnterBackground = false
    /// バックグラウンドに入った時刻。フォアグラウンド復帰時の再 bootstrap 判定に使う。
    @State private var backgroundedAt: Date? = nil
    /// フォアグラウンド復帰時に「この時間を超えた他人バブル」は強制入れ替え対象とする。
    /// 鮮度重視のため 6 時間で古い扱い（prioritizedDocs の freshUnseenHours と揃える）。
    private let foregroundStaleBubbleAge: TimeInterval = 6 * 60 * 60
    /// 短時間のバックグラウンド遷移（通知センター開閉・アプリ切替）で画面が
    /// 頻繁に入れ替わらないよう、10 分以上の離席に限って復帰時の差し替えを行う。
    private let foregroundRebuildMinimumBackgroundDuration: TimeInterval = 10 * 60
    @State private var suppressBackgroundPhaseAnimation = false
    private let diaryRemotePageSize = 300
    private let overlayInteractiveDelay: Double = 0.50
    private let bubbleTapUnlockDelay: Double = 0.16
    // ==== State ====
    @State private var lastLayoutByDocId: [String: (pos: CGPoint, size: CGFloat)] = [:]
    private var canAnimateRealtime: Bool {
        scenePhase == .active
        && !appLock.isLocked
        && !showTermsAgreement
        && !showMenu
        && !showSettings
        && !showDiaryOverlay
        && !showInput
    }
    var cloudShape: some Shape {
        Path { path in
            path.addEllipse(in: CGRect(x: 0, y: 10, width: 60, height: 40))
            path.addEllipse(in: CGRect(x: 40, y: 0, width: 70, height: 50))
            path.addEllipse(in: CGRect(x: 90, y: 10, width: 60, height: 40))
        }
    }

    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var appLock = AppLockManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject var premiumStatus: PremiumStatus
    // ==== Constants ====
    private enum UIConst {
        static let sidePadding: CGFloat = 40
        static let topPadding: CGFloat = 150
        static let targetTimelineCount: Int = 7
        static let bubbleSizeRange: ClosedRange<CGFloat> = 56...94
        static let miniCount = 10
        static let miniSizeRange: ClosedRange<CGFloat> = 6...12
        static let velSpeedRange: ClosedRange<CGFloat> = 0.2...0.7
        // 視覚上の揺れ・拡大を見込んで余裕を大きめに確保
        static let overlapGap: CGFloat = 34
    }

    // ==== 時間帯判定 ====
    enum DayPhase: Equatable {
        case morning   // 05:00-10:59
        case daytime   // 11:00-15:59
        case evening   // 16:00-19:59
        case night     // 20:00-04:59

        static func from(_ date: Date = Date(), timeZone: TimeZone? = nil) -> DayPhase {
            // TimeZone.current はプロセス起動時にキャッシュされるため、
            // resetSystemTimeZone() で最新値を取得する
            if timeZone == nil { NSTimeZone.resetSystemTimeZone() }
            let tz = timeZone ?? .current

            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz

            let h = cal.component(.hour, from: date)
            let m = cal.component(.minute, from: date)
            let minutes = h * 60 + m  // 0...1439

            switch minutes {
            case (5*60)..<(10*60):   return .morning   // 05:00 - 10:59
            case (10*60)..<(16*60):  return .daytime   // 11:00 - 15:59
            case (16*60)..<(19*60):  return .evening   // 16:00 - 19:59
            default:                 return .night     // 20:00 - 04:59
            }
        }
    }

    // ==== つぶやきログ 時間帯別カードスタイル ====
    struct DiaryPhaseStyle {
        let phase: DayPhase          // どの時間帯スタイルか
        let tintColor: Color          // カード全体に薄く重ねる色
        let tintOpacity: Double       // ↑の不透明度
        let shadowColor: Color        // ドロップシャドウの色
        let shadowRadius: CGFloat
        let shadowY: CGFloat
        let shadowOpacity: Double
        let edgeBrightness: Double    // ガラス枠線の白み (0…1)
        let topHighlight: Double      // 上辺ハイライト追加分 (0…1)
        let bottomDarken: Double      // 下辺を暗くする分 (0…1)

        // 朝：青み・冷たい透明感
        static let morning = DiaryPhaseStyle(
            phase:          .morning,
            tintColor:      Color(red: 0.686, green: 0.780, blue: 1.0), // #AFC7FF
            tintOpacity:    0.075,
            shadowColor:    .black,
            shadowRadius:   3,
            shadowY:        1,
            shadowOpacity:  0.10,
            edgeBrightness: 0.32,
            topHighlight:   0.10,
            bottomDarken:   0.0
        )

        // 昼：ほぼ変化なし、微コントラスト増
        static let daytime = DiaryPhaseStyle(
            phase:          .daytime,
            tintColor:      Color.white,
            tintOpacity:    0.22,
            shadowColor:    .black,
            shadowRadius:   4,
            shadowY:        2,
            shadowOpacity:  0.18,
            edgeBrightness: 0.20,
            topHighlight:   0.04,
            bottomDarken:   0.02
        )

        // 夕方：暖色・影を長く
        static let evening = DiaryPhaseStyle(
            phase:          .evening,
            tintColor:      Color(red: 1.0, green: 0.827, blue: 0.651), // #FFD3A6
            tintOpacity:    0.08,
            shadowColor:    .black,
            shadowRadius:   5,
            shadowY:        2,
            shadowOpacity:  0.16,
            edgeBrightness: 0.24,
            topHighlight:   0.04,
            bottomDarken:   0.01
        )

        // 夜：上辺ハイライト・下辺暗く・青寄り
        static let night = DiaryPhaseStyle(
            phase:          .night,
            tintColor:      Color(red: 0.55, green: 0.65, blue: 0.85), // 薄い青
            tintOpacity:    0.065,
            shadowColor:    .black,
            shadowRadius:   4,
            shadowY:        1,
            shadowOpacity:  0.20,
            edgeBrightness: 0.22,
            topHighlight:   0.13,
            bottomDarken:   0.09
        )

        static func from(_ phase: DayPhase) -> DiaryPhaseStyle {
            switch phase {
            case .morning: return .morning
            case .daytime: return .daytime
            case .evening: return .evening
            case .night:   return .night
            }
        }
    }

    // ==== "ねぎらい"フレーズ ====
    var phrasesByPhase: [DayPhase: [String]] {
        let dict = L.phrasesByPhase
        return [
            .morning: dict["morning"] ?? [],
            .daytime: dict["daytime"] ?? [],
            .evening: dict["evening"] ?? [],
            .night:   dict["night"] ?? []
        ]
    }

    // ==== 初期メッセージ ====
    var initialMessages: [String] { L.initialMessages }

    // ==== Timers ====
    #if DEBUG
    // Debug 実行時は描画更新を少し落として、デバッガ接続時の音切れと発熱を抑える
    let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect() // 20fps
    #else
    let timer = Timer.publish(every: 0.033, on: .main, in: .common).autoconnect() // 30fps
    #endif
    let phraseTimer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    let phaseTimer  = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    
    private func phaseSuffix(_ p: DayPhase) -> String {
        switch p {
        case .morning: return "morning"
        case .daytime: return "day"
        case .evening: return "evening"
        case .night:   return "night"
        }
    }

    private func startLaunchSplash() {
        guard !launchSplashActive, !launchSplashHasPlayed else { return }
        launchSplashHasPlayed = true
        launchSplashActive = true
        launchSplashStartedAt = Date()
        launchSplashContentOpacity = 0.05
        launchSplashContentBlur = 30
        BGMManager.shared.stop()
        startLaunchSplashAmbient()

        withAnimation(.easeOut(duration: 2.0).delay(0.6)) {
            launchSplashContentOpacity = 1
            launchSplashContentBlur = 0
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
            withAnimation(.easeOut(duration: 0.4)) {
                launchSplashActive = false
            }
            stopLaunchSplashAmbient()
        }
    }

    private func startLaunchSplashAmbient() {
        guard launchSplashAmbientPlayer == nil else {
            launchSplashAmbientPlayer?.play()
            return
        }
        guard let url = Bundle.main.url(forResource: "泡の音", withExtension: "mp3") else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.volume = 0.045
            player.prepareToPlay()
            player.play()
            launchSplashAmbientPlayer = player
        } catch {
            print("Launch splash ambient load error:", error)
        }
    }

    private func stopLaunchSplashAmbient() {
        launchSplashAmbientPlayer?.stop()
        launchSplashAmbientPlayer = nil
    }

    private func launchSplashValues(at date: Date) -> (reveal: CGFloat, baseBlackOpacity: Double) {
        guard let launchSplashStartedAt else { return (1, 0) }

        let elapsed = date.timeIntervalSince(launchSplashStartedAt)
        let peekDuration = 0.32
        let blinkBackDuration = 0.16
        let settleDuration = 0.10
        let fullOpenDuration = 2.2
        let firstPeak: CGFloat = 0.08
        let blinkBack: CGFloat = 0.05

        let reveal: CGFloat
        if elapsed <= 0 {
            reveal = 0
        } else if elapsed <= peekDuration {
            let t = elapsed / peekDuration
            reveal = firstPeak * CGFloat(1 - pow(1 - min(max(t, 0), 1), 3))
        } else if elapsed <= peekDuration + blinkBackDuration {
            let t = (elapsed - peekDuration) / blinkBackDuration
            reveal = firstPeak + (blinkBack - firstPeak) * CGFloat(-(cos(.pi * min(max(t, 0), 1)) - 1) / 2)
        } else if elapsed <= peekDuration + blinkBackDuration + settleDuration {
            let t = (elapsed - peekDuration - blinkBackDuration) / settleDuration
            reveal = blinkBack + (0.07 - blinkBack) * CGFloat(-(cos(.pi * min(max(t, 0), 1)) - 1) / 2)
        } else if elapsed <= peekDuration + blinkBackDuration + settleDuration + fullOpenDuration {
            let t = (elapsed - peekDuration - blinkBackDuration - settleDuration) / fullOpenDuration
            reveal = 0.07 + (1 - 0.07) * CGFloat(1 - pow(1 - min(max(t, 0), 1), 4))
        } else {
            reveal = 1
        }

        let clampedReveal = min(max(reveal, 0), 1)
        let baseBlackOpacity = max(0, 1 - Double(clampedReveal) * 1.02)
        return (clampedReveal, baseBlackOpacity)
    }

    private func easeOutDouble(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return 1 - pow(1 - x, 3)
    }

    private func easeInOutDouble(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return -(cos(.pi * x) - 1) / 2
    }

    private var launchSplashSubtitle: String {
        switch phase {
        case .morning:
            return L.splashMorning
        case .daytime:
            return L.splashDaytime
        case .evening:
            return L.splashEvening
        case .night:
            return L.splashNight
        }
    }

    private var launchSplashIconImage: UIImage? {
        let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let iconNames = primary?["CFBundleIconFiles"] as? [String]
        for name in (iconNames ?? []).reversed() {
            if let image = UIImage(named: name) { return image }
        }
        return nil
    }

    private var launchSplashLogo: some View {
        ZStack {
            if let image = launchSplashIconImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                .white.opacity(0.16),
                                .white.opacity(0.06)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.white.opacity(0.94))
            }
        }
        .frame(width: 78, height: 78)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func launchSplashOverlay(size: CGSize) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            let values = launchSplashValues(at: timeline.date)
            let reveal = values.reveal

            ZStack {
                Color.black
                    .opacity(values.baseBlackOpacity)
                    .ignoresSafeArea()

                EyelidMaskShape(lid: .top, progress: reveal)
                    .fill(Color.black)
                    .ignoresSafeArea()

                EyelidMaskShape(lid: .bottom, progress: reveal)
                    .fill(Color.black)
                    .ignoresSafeArea()
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .allowsHitTesting(true)
        }
    }
    /// 選択テーマの「現在の時間帯」の画像名（無ければベースにフォールバック）
    private func backgroundImage(for type: BackgroundType, phase: DayPhase) -> Image {
        let base = type.rawValue
        let candidate = "\(base)_\(phaseSuffix(phase))"
        if let ui = UIImage(named: candidate) {
            return Image(uiImage: ui)
        } else if let ui = UIImage(named: base) {
            return Image(uiImage: ui)
        } else {
            return Image(systemName: "photo")
        }
    }

    // ==== Helpers ====
    private func pickRandomPhrase() {
        guard !currentPhrases.isEmpty else { currentPhrase = nil; return }
        if let cur = currentPhrase, currentPhrases.count > 1 {
            var next: String
            repeat { next = currentPhrases.randomElement()! } while next == cur
            currentPhrase = next
        } else {
            currentPhrase = currentPhrases.randomElement()
        }
    }

    private func mistColorForPhase(_ phase: DayPhase) -> Color {
        switch phase {
        case .morning: return Color(red: 1.0, green: 0.85, blue: 0.55)   // warm gold
        case .daytime: return Color(red: 0.65, green: 0.88, blue: 1.0)   // sky blue
        case .evening: return Color(red: 1.0, green: 0.60, blue: 0.40)   // amber orange
        case .night:   return Color(red: 0.55, green: 0.50, blue: 0.95)  // soft indigo
        }
    }

    private func wrappedPhraseText(_ phrase: String) -> String {
        phrase.replacingOccurrences(of: "/n", with: "\n")
    }

    private func startPhraseTypewriter(for phrase: String) {
        phraseTypewriterTask?.cancel()
        phraseTypewriterTask = nil

        let wrapped = wrappedPhraseText(phrase)
        phraseFullText = wrapped
        phraseTypewriterText = ""
        let perChar: UInt64
        switch messageSpeed {
        case .slow: perChar = 105_000_000
        case .normal: perChar = 78_000_000
        case .fast: perChar = 56_000_000
        case .instant: perChar = 42_000_000
        }

        phraseTypewriterTask = Task { @MainActor in
            for ch in wrapped {
                if Task.isCancelled { return }
                phraseTypewriterText.append(ch)
                try? await Task.sleep(nanoseconds: perChar)
            }
        }
    }

    /// 朝フェーズで今日まだ抽選していなければランダム再抽選
    private func applyDailyRandomIfNeeded() {
        guard isRandomShape || isRandomBackground else { return }
        let today = Calendar.current.startOfDay(for: Date())
        let lastDate = UserDefaults.standard.object(forKey: DefaultsKey.lastRandomDate) as? Date ?? .distantPast
        guard today > lastDate else { return }
        // 朝フェーズのみ（起動時は朝なら即、それ以外はphaseTimerで朝到来時）
        guard DayPhase.from() == .morning else { return }
        UserDefaults.standard.set(today, forKey: DefaultsKey.lastRandomDate)
        if isRandomShape {
            let newShape = ShapeType.allCases.filter { $0 != .heart }.randomElement() ?? .glossyBubble
            shapeType = newShape
        }
        if isRandomBackground && premiumStatus.isPremium {
            let newBg = BackgroundType.allCases.randomElement() ?? .lighthouse
            backgroundType = newBg
            AnalyticsService.backgroundChanged(to: newBg.rawValue, source: "daily_random")
        }
    }

    /// バブル配置エリアの下限 y 座標（= 画面高さ × 可動域比率）。
    /// 小画面端末（iPhone SE 3rd / 2nd、iPhone 8 等 Height ≤ 700pt）では
    /// 下部 UI（「つぶやく」ボタン、バナー広告）との重なりを避けるため
    /// 可動域を上に寄せる。
    private var bubbleAreaVerticalLimit: CGFloat {
        let ratio: CGFloat = viewSize.height <= 700 ? 0.52 : 0.62
        return viewSize.height * ratio
    }

    private func clampYToTopTwoThirds(_ y: CGFloat, size: CGFloat) -> CGFloat {
        let maxY = max(UIConst.topPadding, bubbleAreaVerticalLimit - size/2)
        return min(max(y, UIConst.topPadding), maxY)
    }

    private func randomVelocity(speedRange: ClosedRange<CGFloat> = UIConst.velSpeedRange) -> CGVector {
        let angle = CGFloat.random(in: 0...(2 * .pi))
        let speed = CGFloat.random(in: speedRange)
        return CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed)
    }

    private func makePosition(size: CGFloat) -> CGPoint {
        let radius = size / 2
        let verticalLimit = bubbleAreaVerticalLimit
        let yUpper = max(UIConst.topPadding + radius, verticalLimit - radius)
        let xLower = UIConst.sidePadding + radius
        let xUpper = viewSize.width - UIConst.sidePadding - radius
        let safeXUpper = max(xLower, xUpper)
        let x = CGFloat.random(in: xLower...safeXUpper)
        let y = CGFloat.random(in: (UIConst.topPadding + radius)...yUpper)
        return CGPoint(x: x, y: y)
    }

    private func overlaps(_ candidate: Bubble, against current: [Bubble]) -> Bool {
        current.contains { other in
            let d = hypot(candidate.basePosition.x - other.basePosition.x,
                          candidate.basePosition.y - other.basePosition.y)
            return d < ((other.size + candidate.size) / 2 + effectiveOverlapGap)
        }
    }

    /// 既存バブルと重ならない配置を探す。見つからない場合は nil。
    private func placeWithoutOverlap(_ bubble: Bubble, against current: [Bubble]) -> Bubble? {
        if !overlaps(bubble, against: current) { return bubble }

        // ランダムな位置を多数試行（元の位置に依存しない）
        var cand = bubble
        for _ in 0..<200 {
            let pos = makePosition(size: cand.size)
            cand.basePosition = pos
            cand.position = pos
            if !overlaps(cand, against: current) {
                return cand
            }
        }

        // サイズを縮小しながら再試行
        let scales: [CGFloat] = [0.90, 0.80, 0.70]
        for scale in scales {
            cand.size = max(bubble.size * scale, 44)
            for _ in 0..<100 {
                let pos = makePosition(size: cand.size)
                cand.basePosition = pos
                cand.position = pos
                if !overlaps(cand, against: current) {
                    return cand
                }
            }
        }

        return nil
    }

    // 既存：Firestore → Bubble 変換など
    private func resetLikedPostsPaging() {
        likedSortedDocIds = Array(likedDocIds).sorted()
        likedLoadedCount = 0
        hasMoreLikedDiary = !likedSortedDocIds.isEmpty
        likedPosts = []
        fetchNextLikedPostsPage()
    }

    private func fetchNextLikedPostsPage(completion: (() -> Void)? = nil) {
        guard !isLoadingLikedDiaryPage else { completion?(); return }
        guard hasMoreLikedDiary else { completion?(); return }
        guard !likedSortedDocIds.isEmpty else {
            hasMoreLikedDiary = false
            completion?()
            return
        }

        isLoadingLikedDiaryPage = true
        let start = likedLoadedCount
        let end = min(start + diaryRemotePageSize, likedSortedDocIds.count)
        guard start < end else {
            hasMoreLikedDiary = false
            isLoadingLikedDiaryPage = false
            completion?()
            return
        }

        let slice = Array(likedSortedDocIds[start..<end])
        let col = Firestore.firestore().collection("bubbles")
        var collected: [QueryDocumentSnapshot] = []
        let group = DispatchGroup()

        for chunk in slice.chunked(into: 10) {
            group.enter()
            // isPrivate=false のみ。他ユーザが後から private に切り替えたバブルは
            // いいね済みでも表示から外す（Firestore ルールが読み取り自体を拒否するため、
            // 事前に filter しておかないとクエリ全体が失敗する）
            col.whereField(FieldPath.documentID(), in: chunk)
                .whereField("isPrivate", isEqualTo: false)
                .getDocuments { snap, err in
                    if let err = err { print("fetchNextLikedPostsPage error:", err) }
                    if let docs = snap?.documents { collected.append(contentsOf: docs) }
                    group.leave()
                }
        }

        group.notify(queue: .main) {
            var list: [Bubble] = likedPosts
            let currentUID = UserManager.shared.userId
            for doc in collected {
                let docUID = (doc.data()["userId"] as? String) ?? ""
                if docUID == currentUID { continue } // お気に入りは他人投稿のみ扱う
                if let b = mapDocToBubble(doc, isMine: false) { list.append(b) }
            }
            let unique = Dictionary(grouping: list, by: { $0.docId ?? $0.id.uuidString })
                .compactMap { $0.value.first }
                .sorted { $0.timestamp > $1.timestamp }
            likedPosts = unique
            likedLoadedCount = end
            hasMoreLikedDiary = end < likedSortedDocIds.count
            isLoadingLikedDiaryPage = false
            completion?()
        }
    }
    
    private struct RetroPhaseLook {
        let blur: CGFloat
        let tint: Color
        let tintOpacity: Double
        let vignetteOpacity: Double
        let filmOverlayOpacity: Double
        let saturation: Double
        let contrast: Double
        let breatheBlurDelta: CGFloat
        let breatheTintDelta: Double
        let breatheSaturationDelta: Double
        let breatheContrastDelta: Double
        let breatheVignetteDelta: Double
        let breatheFilmDelta: Double
        let breatheScaleDelta: CGFloat
    }

    private func retroLook(for phase: DayPhase) -> RetroPhaseLook {
        switch phase {
        case .morning:
            return .init(
                blur: 0.04,
                tint: Color(red: 0.82, green: 0.90, blue: 1.0),
                tintOpacity: 0.12,
                vignetteOpacity: 0.10,
                filmOverlayOpacity: 0.10,
                saturation: 0.92,
                contrast: 0.94,
                breatheBlurDelta: 0.35,
                breatheTintDelta: 0.018,
                breatheSaturationDelta: 0.030,
                breatheContrastDelta: 0.020,
                breatheVignetteDelta: 0.025,
                breatheFilmDelta: 0.018,
                breatheScaleDelta: 0.035
            )
        case .daytime:
            return .init(
                blur: 0.03,
                tint: Color(red: 1.0, green: 0.94, blue: 0.86),
                tintOpacity: 0.08,
                vignetteOpacity: 0.08,
                filmOverlayOpacity: 0.08,
                saturation: 0.95,
                contrast: 0.97,
                breatheBlurDelta: 0.30,
                breatheTintDelta: 0.012,
                breatheSaturationDelta: 0.022,
                breatheContrastDelta: 0.015,
                breatheVignetteDelta: 0.020,
                breatheFilmDelta: 0.014,
                breatheScaleDelta: 0.030
            )
        case .evening:
            return .init(
                blur: 0.05,
                tint: Color(red: 1.0, green: 0.78, blue: 0.56),
                tintOpacity: 0.14,
                vignetteOpacity: 0.14,
                filmOverlayOpacity: 0.12,
                saturation: 0.90,
                contrast: 0.92,
                breatheBlurDelta: 0.40,
                breatheTintDelta: 0.024,
                breatheSaturationDelta: 0.034,
                breatheContrastDelta: 0.024,
                breatheVignetteDelta: 0.030,
                breatheFilmDelta: 0.020,
                breatheScaleDelta: 0.038
            )
        case .night:
            return .init(
                blur: 0.07,
                tint: Color(red: 0.62, green: 0.72, blue: 0.90),
                tintOpacity: 0.16,
                vignetteOpacity: 0.18,
                filmOverlayOpacity: 0.14,
                saturation: 0.82,
                contrast: 0.90,
                breatheBlurDelta: 0.48,
                breatheTintDelta: 0.028,
                breatheSaturationDelta: 0.040,
                breatheContrastDelta: 0.028,
                breatheVignetteDelta: 0.035,
                breatheFilmDelta: 0.024,
                breatheScaleDelta: 0.042
            )
        }
    }

    private func backgroundView(size: CGSize) -> some View {
        return backgroundImage(for: backgroundType, phase: phase)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
            .ignoresSafeArea()

            // iOS 17+: 画像コンテンツの変更をフェード
            .contentTransition(.opacity)

            // フェーズ/テーマが変わったら別ビューとみなして遷移（クロスフェード）を確実に
            .id("\(backgroundType)-\(phase)")

            // 遷移そのもの（id 変更時の挿入/削除に効く）
            .transition(.opacity)

            // 値ドリブンのアニメーション（phase / backgroundType の更新に反応）
            .animation(suppressBackgroundPhaseAnimation ? nil : .easeInOut(duration: 0.6), value: phase)
            .animation(.easeInOut(duration: 0.6), value: backgroundType)
    }

    private func startRetroOccasionalBlurIfNeeded() {
        guard retroOccasionalBlurTask == nil else { return }
        retroOccasionalBlurTask = Task {
            while !Task.isCancelled {
                let waitSeconds = UInt64(Int.random(in: 8...18))
                try? await Task.sleep(nanoseconds: waitSeconds * 1_000_000_000)
                guard !Task.isCancelled else { break }
                guard Int.random(in: 0..<100) < 60 else { continue }

                let peak = CGFloat.random(in: 0.35...1.20)
                let upDuration = Double.random(in: 1.8...3.0)
                await MainActor.run {
                    withAnimation(.easeInOut(duration: upDuration)) {
                        retroOccasionalBlurBoost = peak
                    }
                }

                let holdSeconds = UInt64(Int.random(in: 1...2))
                try? await Task.sleep(nanoseconds: holdSeconds * 1_000_000_000)
                guard !Task.isCancelled else { break }

                let downDuration = Double.random(in: 2.4...4.8)
                await MainActor.run {
                    withAnimation(.easeInOut(duration: downDuration)) {
                        retroOccasionalBlurBoost = 0
                    }
                }
            }
        }
    }

    private func stopRetroOccasionalBlur() {
        retroOccasionalBlurTask?.cancel()
        retroOccasionalBlurTask = nil
        withAnimation(.easeOut(duration: 0.25)) {
            retroOccasionalBlurBoost = 0
        }
    }

    private func createBubble(position: CGPoint, size: CGFloat, message: String, isMine: Bool, tags: [String] = []) -> Bubble {
        Bubble(
            position: position,
            size: size,
            message: message,
            velocity: randomVelocity(),
            isStar: (shapeType == .star),
            rotation: .degrees(Double.random(in: 0..<360)),
            rotationSpeed: Double.random(in: -2...2),
            basePosition: position,
            wobblePhase: Double.random(in: 0...(2 * .pi)),
            scaleX: 1.0, scaleY: 1.0,
            timestamp: Date(),
            isMine: isMine,
            bubbleColorType: BubbleColor.randomFrom(selectedBubbleColors),
            tags: tags
        )
    }

    private func mapDocToBubble(_ doc: QueryDocumentSnapshot, isMine: Bool) -> Bubble? {
        let data = doc.data()
        guard
            let message = data["message"] as? String,
            let xD = data["x"] as? Double,
            let yD = data["y"] as? Double,
            let sizeD = data["size"] as? Double,
            let ts = data["timestamp"] as? Timestamp
        else { return nil }

        let size = CGFloat(sizeD)
        let pos = CGPoint(x: CGFloat(xD), y: clampYToTopTwoThirds(CGFloat(yD), size: size))
        var b = createBubble(position: pos, size: size, message: message, isMine: isMine)
        b.timestamp = ts.dateValue()
        b.velocity = randomVelocity()
        b.docId = doc.documentID
        if let tagStrings = data["tags"] as? [String] {
            b.tags = tagStrings
        } else if let tagString = data["tag"] as? String {
            b.tags = [tagString]
        }

        // ★ 追加：userId を反映（通報・ブロック機能用）
        b.userId = data["userId"] as? String

        // ★ オリジナルタグをローカルストアから復元
        let storeTags = TagStore.shared.tags(for: doc.documentID)
        b.tags = Array(Set(b.tags + storeTags))

        // ★ 非公開フラグ
        b.isPrivate = (data["isPrivate"] as? Bool) ?? false

        return b
    }

    private func bubbleHitTestable(_ bubble: Bubble) -> Bool {
        explodingBubbleIDs.isEmpty
        && !bubbleTapLock
        && !showOverlay
        && !showDiaryOverlay
        && !showMenu
        && !showSettings
        && !launchSplashActive
        && !fadingOutBubbleIDs.contains(bubble.id)
    }

    private var hideBackgroundBubbles: Bool {
        showDiaryOverlay || showInput || showOverlay
    }

    // ==== View ====
    var body: some View {
        GeometryReader { geo in
            bodyGeoContent(geo: geo)
        }
        .ignoresSafeArea()
    }

    // MARK: - body 分割（型チェック高速化）
    // body が巨大すぎるとコンパイラが型推論できないため、GeometryReader 内部を別関数に切り出し

    private func bodyGeoContent(geo: GeometryProxy) -> some View {
        let zstack = ZStack {
                backgroundView(size: geo.size)

                // Mini bubbles
                ForEach(miniBubbles) { mini in
                    (mini.isStar ? AnyView(StarShape().fill(mini.miniColor.color.opacity(mini.opacity)).rotationEffect(mini.rotation))
                                  : AnyView(Circle().fill(mini.miniColor.color.opacity(mini.opacity))))
                        .frame(width: mini.size, height: mini.size)
                        .position(mini.position)
                }
                .opacity(hideBackgroundBubbles ? 0 : 1)
                .animation(.easeInOut(duration: 0.3), value: hideBackgroundBubbles)

                // ★ 全バブル統一描画（自分も他人も同じ配列・同じロジック）
                // 自分バブルを必ず含め、残りを他人バブルで埋める
                // bubblesReady になるまで非表示（起動時のちらつき防止）
                ForEach(visibleBubbles) { bubble in
                    ZStack {
                        // ★ 自分のバブルだけ光るリング（見た目の違いのみ）
                        if bubble.isMine {
                            // ★ 固定 opacity で sin 計算を毎フレーム回避
                            let glowPulse: CGFloat = 0.45
                            Group {
                                switch shapeType {
                                case .star:
                                    StarShape()
                                        .stroke(Color.white.opacity(glowPulse), lineWidth: 1.5)
                                        .rotationEffect(bubble.rotation)
                                case .snowflake:
                                    SnowflakeShape()
                                        .stroke(Color.white.opacity(glowPulse), lineWidth: 1.5)
                                        .rotationEffect(bubble.rotation)
                                case .speechBubble:
                                    SpeechBubbleShape(tailLeft: bubble.tailLeft)
                                        .stroke(Color.white.opacity(glowPulse), lineWidth: 1.5)
                                case .heart:
                                    HeartShape()
                                        .stroke(Color.white.opacity(glowPulse), lineWidth: 1.5)
                                default:
                                    Circle()
                                        .stroke(Color.white.opacity(glowPulse), lineWidth: 1.5)
                                }
                            }
                            .frame(width: bubble.size + 10, height: bubble.size + 10)

                            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                                myBubbleSweepRing(
                                    for: bubble,
                                    time: timeline.date.timeIntervalSinceReferenceDate
                                )
                                .frame(width: bubble.size + 10, height: bubble.size + 10)
                                .allowsHitTesting(false)
                            }
                        }

                        // バブル本体（自分も他人も同じ）
                        Group {
                            if bubble.isStar {
                                StarShape()
                                    .fill(bubble.bubbleColorType.color.opacity(0.84))
                                    .rotationEffect(bubble.rotation)
                            } else {
                                switch shapeType {
                                case .glossyBubble:
                                    glossyBubble(color: bubble.bubbleColorType.color, size: bubble.size)
                                case .simpleBubble:
                                    Circle().fill(bubble.bubbleColorType.color.opacity(0.78))
                                case .speechBubble:
                                    SpeechBubbleShape(tailLeft: bubble.tailLeft)
                                        .fill(bubble.bubbleColorType.color.opacity(0.82))
                                case .heart:
                                    HeartShape()
                                        .fill(bubble.bubbleColorType.color.opacity(0.80))
                                case .star:
                                    EmptyView()
                                case .snowflake:
                                    SnowflakeShape()
                                        .stroke(bubble.bubbleColorType.color, lineWidth: 2)
                                        .rotationEffect(bubble.rotation)
                                }
                            }
                        }
                        .frame(width: bubble.size, height: bubble.size)
                        bubblePeekOverlay(for: bubble)
                    }
                    .position(bubble.position)
                    .scaleEffect(x: bubble.scaleX, y: bubble.scaleY)
                    // ★ 自分のバブルだけ固定影（sin計算を毎フレームしない）
                    .shadow(color: bubble.isMine ? .white.opacity(0.45) : .clear,
                            radius: bubble.isMine ? 10 : 0)
                    .scaleEffect(pressingBubbleID == bubble.id ? tappedBubbleScale : 1.0)
                    .opacity(explodingBubbleIDs.contains(bubble.id) ? 0 :
                            fadingInBubbleIDs.contains(bubble.id) ? 0 :
                            fadingOutBubbleIDs.contains(bubble.id) ? 0 : 1)
                    .allowsHitTesting(bubbleHitTestable(bubble))
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                guard !showOverlay else { return }
                                if pressingBubbleID != bubble.id {
                                    pressingBubbleID = bubble.id
                                    softTapHaptic()
                                    withAnimation(.easeOut(duration: 0.08)) {
                                        tappedBubbleScale = 0.93
                                    }
                                }
                            }
                            .onEnded { _ in
                                guard pressingBubbleID == bubble.id else { return }
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.62)) {
                                    tappedBubbleScale = 1.0
                                }
                                pressingBubbleID = nil
                                tapBubbleWithBounce(bubble)
                            }
                    )
                    .accessibilityLabel(L.accessBubble)
                    .accessibilityHint(bubble.isMine ? L.accessSwitchMessage : L.accessReadContent)
                    .accessibilityAddTraits(.isButton)
                }
                .opacity(hideBackgroundBubbles ? 0 : (bubblesReady ? 1 : 0) * appOpacity)
                .animation(.easeInOut(duration: 0.3), value: hideBackgroundBubbles)

                // Overlay (selected bubble)
                if showOverlay, let bubble = selectedBubble { overlay(for: bubble) }

                // ★ 前回の自分カード
                lastPostCardOverlay

                if showInput {
                    PostInputSheet(show: $showInput, text: $newMessage, selectedTags: $newMessageTags, isPrivatePost: $newMessageIsPrivate, recentTagOrder: recentFrequencyTagOrder) { message, tags, isPrivate in
                        withAnimation { addBubble(with: message, tags: tags, isPrivate: isPrivate) }
                    }
                    .transition(.opacity)
                    .zIndex(80)
                }

                // Floating chrome
                chrome

                // Phrase ribbon
                if !isChromeHidden { phraseRibbon }

                // Menus
                if showMenu {
                    CustomMenuView(showMenu: $showMenu, shapeType: $shapeType, backgroundType: $backgroundType, selectedBubbleColors: $selectedBubbleColors, isRandomShape: $isRandomShape, isRandomBackground: $isRandomBackground, rewardedAdManager: rewardedAdManager)
                }

                // 設定メニュー（本番）
                if showSettings {
                    SettingsMenuView(
                        showSettings: $showSettings,
                        bgmVolume: $bgmVolume,
                        sfxVolume: $sfxVolume,
                        messageSpeed: $messageSpeed,
                        messageTone: $messageTone,   // ★追加
                        bubblePeekEnabled: $bubblePeekEnabled,
                        bubbles: combinedDiaryBubbles,
                        likedDocIds: likedDocIds
                    )
                }

                // 日記オーバーレイ
                if showDiaryOverlay {
                    diaryOverlayLayer
                }

                // バナー広告（画面下部・adaptive）
                // 設定・投稿・メニュー・オーバーレイ・日記・プレミアム時は非表示
                if !showSettings && !showInput && !showMenu && !showOverlay && !showDiaryOverlay && !premiumStatus.isPremium {
                    VStack {
                        Spacer()
                        GeometryReader { geo in
                            AdBannerView(width: geo.size.width)
                                .frame(width: geo.size.width, height: 60)
                        }
                        .frame(height: 60)
                    }
                }
            }
            .opacity(launchSplashContentOpacity)
            .blur(radius: launchSplashContentBlur)
            .translationTask(overlayTranslationConfiguration) { session in
                let sourceText = overlayTranslationSourceText
                let bubbleKey = overlayTranslationBubbleKey
                let sourceLanguageCode = overlayTranslationSourceLanguageCode
                guard sourceText.isEmpty == false else { return }
                do {
                    let response = try await session.translate(sourceText)
                    await MainActor.run {
                        var transaction = Transaction()
                        transaction.animation = nil
                        withTransaction(transaction) {
                            overlayTranslatedText = response.targetText
                            if let bubbleKey, let sourceLanguageCode {
                                bubbleTranslationCache[bubbleKey] = CachedBubbleTranslation(
                                    text: response.targetText,
                                    sourceLanguageCode: sourceLanguageCode
                                )
                            }
                            overlayIsTranslating = false
                            if showOverlay, let bubble = selectedBubble {
                                restartOverlayTextPresentation(for: bubble)
                            }
                        }
                    }
                } catch {
                    print("[Translation] Error: \(error.localizedDescription)")
                    await MainActor.run {
                        var transaction = Transaction()
                        transaction.animation = nil
                        withTransaction(transaction) {
                            overlayIsTranslating = false
                            if showOverlay, let bubble = selectedBubble {
                                restartOverlayTextPresentation(for: bubble)
                            }
                        }
                    }
                }
            }
            .onAppear {
                prewarmSettings = true
                // 隠しプレウォームは短時間で破棄して常時再描画コストを避ける
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    prewarmSettings = false
                }
            }
            .overlay {
                // 見えないプレースホルダで一度レンダさせる
                if prewarmSettings {
                    SettingsMenuView(
                        showSettings: .constant(false),
                        bgmVolume: .constant(bgmVolume),
                        sfxVolume: .constant(sfxVolume),
                        messageSpeed: .constant(messageSpeed),
                        messageTone: .constant(messageTone),  // ★追加
                        bubblePeekEnabled: .constant(bubblePeekEnabled),
                        bubbles: [],
                        likedDocIds: []
                    )
                    .opacity(0.0001)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .overlay( // ロック時は最前面オーバーレイ
                Group {
                    if appLock.isLocked {
                        LockScreenView()
                            .transition(.opacity)
                    }
                }
            )
            .overlay {
                if onboardingExitBlackOpacity > 0.001 {
                    Color.black
                        .opacity(onboardingExitBlackOpacity)
                        .ignoresSafeArea()
                        .allowsHitTesting(onboardingExitBlackOpacity > 0.98)
                }
            }
            .overlay {
                if launchSplashActive {
                    launchSplashOverlay(size: geo.size)
                }
            }
            .overlay {
                if showTermsAgreement {
                    TermsAgreementView {
                        onboardingExitBlackOpacity = 1
                        showTermsAgreement = false
                        launchSplashHasPlayed = true
                        launchSplashActive = false
                        stopLaunchSplashAmbient()
                        launchSplashContentOpacity = 0.08
                        launchSplashContentBlur = 24
                        withAnimation(.easeOut(duration: 1.9)) {
                            onboardingExitBlackOpacity = 0
                            launchSplashContentOpacity = 1
                            launchSplashContentBlur = 0
                        }
                    }
                    .transition(.opacity)
                }
            }
            let setupView = zstack
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    appLock.appDidBecomeActive()
                    checkReviewEligibility()
                }
            }
            .onChange(of: showTermsAgreement) { _, isShowing in
                if isShowing {
                    BGMManager.shared.stop()
                } else if !launchSplashActive {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        guard !showTermsAgreement, !launchSplashActive else { return }
                        BGMManager.shared.play(for: backgroundType)
                        BGMManager.shared.refreshByTime(fade: 0.8)
                    }
                }
            }
            .onChange(of: showInput) { _, isShowing in
                if isShowing {
                    AnalyticsService.postSheetOpened()
                }
            }
            .onChange(of: launchSplashActive) { _, isActive in
                if isActive {
                    BGMManager.shared.stop()
                } else if !showTermsAgreement {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        guard !launchSplashActive, !showTermsAgreement else { return }
                        BGMManager.shared.play(for: backgroundType)
                        BGMManager.shared.refreshByTime(fade: 1.0)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        guard !launchSplashActive, !showTermsAgreement else { return }
                        showLastPostCardIfNeeded(trigger: .launch)
                    }
                }
            }
            .onAppear {
                // 初回起動時
                appLock.lockIfNeeded()
            }
            .onAppear {
                viewSize = geo.size

                // ▼ ユーザーデフォルトから復元
                let ud = UserDefaults.standard
                isRandomShape = ud.bool(forKey: DefaultsKey.isRandomShape)
                isRandomBackground = ud.bool(forKey: DefaultsKey.isRandomBackground)
                shapeType = ud.enumValue(forKey: DefaultsKey.shapeType, default: .glossyBubble)
                // ★ 複数カラー復元（後方互換：旧単色データも対応）
                if let colorsStr = ud.string(forKey: DefaultsKey.bubbleColor), colorsStr.contains(",") || BubbleColor(rawValue: colorsStr) != nil {
                    selectedBubbleColors = BubbleColor.decode(colorsStr)
                } else {
                    let single: BubbleColor = ud.enumValue(forKey: DefaultsKey.bubbleColor, default: .pastelBlue)
                    selectedBubbleColors = [single]
                }
                if let raw = ud.string(forKey: DefaultsKey.background),
                   let saved = BackgroundType(rawValue: raw) {
                    backgroundType = saved
                } else {
                    backgroundType = .horizon
                    ud.set(BackgroundType.horizon.rawValue, forKey: DefaultsKey.background)
                }
                appendWidgetDebugLog("onAppear loaded background=\(backgroundType.rawValue) stored=\(ud.string(forKey: DefaultsKey.background) ?? "nil")")
                // ★ 朝フェーズかつ今日未抽選ならランダム再抽選
                applyDailyRandomIfNeeded()
                if ud.object(forKey: DefaultsKey.bgmVolume) != nil { bgmVolume = ud.float(forKey: DefaultsKey.bgmVolume) }
                if ud.object(forKey: DefaultsKey.sfxVolume) != nil { sfxVolume = ud.float(forKey: DefaultsKey.sfxVolume) }
                BGMManager.shared.volume = bgmVolume
                SFXManager.shared.volume = sfxVolume
                messageSpeed   = ud.enumValue(forKey: DefaultsKey.messageSpeed, default: .normal)

                // ★ メッセージ音トーンの復元（未保存は .low）
                if let raw = ud.string(forKey: DefaultsKey.messageTone),
                   let t = MessageTone(rawValue: raw) {
                    messageTone = t
                } else {
                    messageTone = .low
                }

                // ★ 現在の時間帯を反映（テーマは backgroundType に保持。画像は phase でバリエーション切替）
                let nowPhase = DayPhase.from()
                if phase != nowPhase {
                    phase = nowPhase
                }

                // データ監視・初期ロード
                listenForNewBubbles()
                fetchMyBubbles()
                AnalyticsService.screenView("main_timeline", params: [
                    "background": backgroundType.rawValue
                ])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    startLikedListener()
                    startBlockedListener()
                }
                // 全バブルロード完了後のセーフティ
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if !bubblesReady { bubblesReady = true }
                }

                // 認証準備完了時の再取得
                if authReadyObserver == nil {
                    authReadyObserver = NotificationCenter.default.addObserver(forName: .authReady, object: nil, queue: .main) { _ in
                        fetchMyBubbles()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                            startLikedListener()
                            startBlockedListener()
                        }
                    }
                }

                // タイムゾーン変更通知でphaseを即更新（海外移動対応）
                if timeZoneObserver == nil {
                    timeZoneObserver = NotificationCenter.default.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: .main) { _ in
                        let now = DayPhase.from()
                        if now != phase {
                            withAnimation(.easeInOut(duration: 0.6)) { phase = now; pickRandomPhrase() }
                        }
                    }
                }

                // 演出/音
                startAnimations()

                if !showTermsAgreement {
                    startLaunchSplash()
                } else {
                    BGMManager.shared.stop()
                }

                // フレーズは現在フェーズに合わせて更新
                pickRandomPhrase()
            }
            .onDisappear {
                stopLaunchSplashAmbient()
                likedListener?.remove()
                blockedListener?.remove()
                likedListener = nil
                blockedListener = nil
                phraseTypewriterTask?.cancel()
                phraseTypewriterTask = nil
                if let token = authReadyObserver {
                    NotificationCenter.default.removeObserver(token)
                    authReadyObserver = nil
                }
                if let token = timeZoneObserver {
                    NotificationCenter.default.removeObserver(token)
                    timeZoneObserver = nil
                }
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .background {
                    didEnterBackground = true
                    backgroundedAt = Date()
                } else if newPhase == .active {
                    // ← 復帰直後に現在の時間帯を即反映
                    let now = DayPhase.from()
                    if didEnterBackground {
                        suppressBackgroundPhaseAnimation = true
                    }
                    if now != phase {
                        phase = now
                        pickRandomPhrase()
                    }
                    if didEnterBackground {
                        didEnterBackground = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            suppressBackgroundPhaseAnimation = false
                        }
                    }
                    // 復帰時: 5 秒以上離席していたら「古い他人バブル」だけ差し替え。
                    // 6 時間を超えたものを強制入れ替え対象にして鮮度を担保する。
                    if let backgrounded = backgroundedAt,
                       Date().timeIntervalSince(backgrounded) >= foregroundRebuildMinimumBackgroundDuration {
                        refreshStaleOtherBubblesOnForeground()
                    }
                    backgroundedAt = nil
                }
            }
            .onChange(of: currentPhrase) { _, newValue in
                guard let phrase = newValue else {
                    phraseTypewriterTask?.cancel()
                    phraseTypewriterTask = nil
                    phraseTypewriterText = ""
                    return
                }
                startPhraseTypewriter(for: phrase)
            }
            return setupView
            .modifier(ValueChangeHandlers(
                onMessageSpeed: { UserDefaults.standard.setEnum($0, forKey: DefaultsKey.messageSpeed) },
                onBgmVolume: { BGMManager.shared.volume = $0; UserDefaults.standard.set($0, forKey: DefaultsKey.bgmVolume) },
                onSfxVolume: { SFXManager.shared.volume = $0; UserDefaults.standard.set($0, forKey: DefaultsKey.sfxVolume) },
                onMessageTone: { UserDefaults.standard.set($0.rawValue, forKey: DefaultsKey.messageTone) },
                messageSpeed: messageSpeed, bgmVolume: bgmVolume,
                sfxVolume: sfxVolume, messageTone: messageTone
            ))
            .onChange(of: showOverlay) { _, newVal in
                if newVal {
                    restartOverlayFadeAnimations()
                } else {
                    stopTypewriter()
                    resetOverlayTranslationState()
                    overlayIsInteractive = false
                    overlayPanelOpacity = 0
                    overlayPanelScale = 0.97
                    overlayBottomLineScale = 0
                    overlayOpacity = 0
                    DispatchQueue.main.asyncAfter(deadline: .now() + bubbleTapUnlockDelay) {
                        bubbleTapLock = false
                    }
                }
            }
            .onDisappear { BGMManager.shared.stop() }
            .onChange(of: appLanguage) { _, _ in
                pickRandomPhrase()
            }
            .onChange(of: backgroundType) { _, newBg in
                UserDefaults.standard.setEnum(newBg, forKey: DefaultsKey.background)
                if !launchSplashActive && !showTermsAgreement {
                    BGMManager.shared.play(for: newBg)
                }
                updateWidgetData(forcedBackground: newBg)
            }
            .onChange(of: showDiaryOverlay) { _, newVal in
                if newVal {
                    if myBubbles.isEmpty { fetchMyBubbles() }
                    if likedPosts.isEmpty && !likedDocIds.isEmpty { resetLikedPostsPaging() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        if showDiaryOverlay { fetchNextDiaryRemotePage() }
                    }
                }
            }
            .onChange(of: blockedUserIds) { _ in
                withAnimation {
                    bubbles.removeAll { bubble in
                        guard let userId = bubble.userId else { return false }
                        return blockedUserIds.contains(userId)
                    }
                }
                if bubbles.count < maxBubbleCount { listenForNewBubbles() }
            }
            .onChange(of: geo.size) { _, newSize in viewSize = newSize }
            .onReceive(timer) { _ in
                guard canAnimateRealtime else { return }
                if !bubbles.isEmpty { updateBubbles() }
                if !miniBubbles.isEmpty { updateMiniBubbles() }
            }
            .modifier(StateChangeHandlers2(
                onShapeType: {
                    UserDefaults.standard.setEnum(shapeType, forKey: DefaultsKey.shapeType)
                    UserDefaults.standard.set(isRandomShape, forKey: DefaultsKey.isRandomShape)
                    updateAllBubbleShapes()
                    updateWidgetData()
                },
                onRandomBg: {
                    UserDefaults.standard.set(isRandomBackground, forKey: DefaultsKey.isRandomBackground)
                    updateWidgetData()
                },
                onPeekOrMenu: { refreshPeekRotationIfNeeded() },
                onSettingsClosed: { refreshPeekRotationIfNeeded(); updateWidgetData() },
                onBubblesReady: {
                    withAnimation(.easeInOut(duration: 2.4)) { appOpacity = 1 }
                    updateWidgetData()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { updateWidgetData() }
                    if bubblePeekEnabled {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { refreshPeekRotationIfNeeded() }
                    }
                },
                onColors: {
                    UserDefaults.standard.set(BubbleColor.encode(selectedBubbleColors), forKey: DefaultsKey.bubbleColor)
                    for i in bubbles.indices { bubbles[i].bubbleColorType = BubbleColor.randomFrom(selectedBubbleColors) }
                    updateWidgetData()
                },
                onMaxBubble: { listenForNewBubbles(forceRebuild: true) },
                shapeType: shapeType, isRandomBackground: isRandomBackground,
                bubblePeekEnabled: bubblePeekEnabled, showMenu: showMenu,
                showSettings: showSettings, showInput: showInput,
                showOverlay: showOverlay, showDiaryOverlay: showDiaryOverlay,
                bubblesReady: bubblesReady, selectedBubbleColors: Array(selectedBubbleColors),
                maxBubbleCount: maxBubbleCount
            ))
            .onReceive(phraseTimer) { _ in withAnimation { pickRandomPhrase() } }
            .onAppear {
                SFXManager.shared.prime()
                updateWidgetData()
                if !retroBreathStarted {
                    retroBreathStarted = true
                    withAnimation(.easeInOut(duration: 6.4).repeatForever(autoreverses: true)) {
                        retroBreathAmount = 1
                    }
                }
                startRetroOccasionalBlurIfNeeded()
                // Fail-safe: even if bubblesReady/onChange chain is missed, avoid permanent blank screen.
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                    if appOpacity < 0.99 {
                        withAnimation(.easeIn(duration: 1.2)) { appOpacity = 1.0 }
                    }
                }
            }
            .onDisappear {
                stopRetroOccasionalBlur()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    if !launchSplashActive && !showTermsAgreement {
                        BGMManager.shared.refreshByTime(fade: 0.2)
                    }
                    startRetroOccasionalBlurIfNeeded()
                } else {
                    stopRetroOccasionalBlur()
                }
            }
            .onReceive(phaseTimer) { _ in
                let newPhase = DayPhase.from()
                if newPhase != phase {
                    withAnimation(.easeInOut(duration: 0.6)) { phase = newPhase; pickRandomPhrase() }
                    if newPhase == .morning { applyDailyRandomIfNeeded() }
                }
                if !launchSplashActive && !showTermsAgreement {
                    BGMManager.shared.refreshByTime()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .diaryPurged)) { _ in
                withAnimation {
                    myBubbles.removeAll()
                    likedPosts.removeAll()
                    bubbles.removeAll(where: \.isMine)
                    showLastPostCard = false
                }
                likedDocIds.removeAll()
                likedSortedDocIds = []
                likedLoadedCount = 0
                hasMoreLikedDiary = false
                isLoadingLikedDiaryPage = false
                myRecentMessages.removeAll()
                persistentMyBubble = nil
                lastPostCardMessage = ""
                lastPostCardTime = ""
                UserDefaults.standard.removeObject(forKey: myBubbleCacheKey)
                updateWidgetData()
            }
            .onReceive(NotificationCenter.default.publisher(for: .bubbleTagRemoved)) { note in
                guard let tag = note.userInfo?["tag"] as? String else { return }
                var changed = false
                for idx in myBubbles.indices where myBubbles[idx].tags.contains(tag) {
                    myBubbles[idx].tags.removeAll { $0 == tag }
                    changed = true
                }
                for idx in bubbles.indices where bubbles[idx].tags.contains(tag) {
                    bubbles[idx].tags.removeAll { $0 == tag }
                    changed = true
                }
                if let p = persistentMyBubble, p.tags.contains(tag) {
                    var updated = p
                    updated.tags.removeAll { $0 == tag }
                    persistentMyBubble = updated
                    changed = true
                }
                if changed {
                    persistMyBubblesCache()
                    updateWidgetData()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .widgetSetBackground)) { note in
                guard let raw = note.userInfo?["raw"] as? String,
                      let newBg = BackgroundType(rawValue: raw) else { return }
                backgroundType = newBg
                UserDefaults.standard.setEnum(newBg, forKey: DefaultsKey.background)
                updateWidgetData(forcedBackground: newBg)
                AnalyticsService.backgroundChanged(to: newBg.rawValue, source: "widget_url")
            }
            .alert(L.postFailedTitle, isPresented: $showPostFailureAlert) {
                Button(L.ok, role: .cancel) { }
            } message: {
                Text(L.postFailedMessage)
            }
        // バブルoverlay用：通報シート
        .sheet(isPresented: $overlayShowReportSheet) {
            if let target = overlayReportTarget {
                ReportReasonSheet(
                    bubble: target,
                    onReport: { reason in
                        guard let docId = target.docId,
                              let reportedUserId = target.userId else {
                            overlayShowReportSheet = false
                            return
                        }
                        let reporterUserId = UserManager.shared.userId
                        ReportService.reportContent(
                            docId: docId,
                            reportedUserId: reportedUserId,
                            reporterUserId: reporterUserId,
                            reason: reason
                        ) { _ in
                            HiddenPostsManager.hide(docId: docId)
                            bubbles.removeAll { $0.docId == docId }
                            explodingBubbleIDs.remove(target.id)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                fillOneFromRecentOthers()
                            }
                        }
                        overlayShowReportSheet = false
                        withAnimation(.easeInOut(duration: 0.18)) {
                            overlayOpacity = 0.0
                            overlayPanelOpacity = 0.0
                            overlayPanelScale = 0.985
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { showOverlay = false }
                        overlayShowReportSuccess = true
                    },
                    onCancel: {
                        overlayShowReportSheet = false
                    }
                )
            }
        }
        .alert(L.reportAccepted, isPresented: $overlayShowReportSuccess) {
            Button(L.ok, role: .cancel) {}
        } message: {
            Text(L.reportAcceptedMessage)
        }
        .alert(L.blockConfirm, isPresented: $overlayShowBlockConfirm) {
            Button(L.cancel, role: .cancel) {
                overlayBlockTarget = nil
            }
            Button(L.block, role: .destructive) {
                let target = overlayBlockTarget
                if let target, let blockedUserId = target.userId {
                    let uid = UserManager.shared.userId
                    BlockService.blockUser(blockedUserId: blockedUserId, by: uid) { _ in
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    }
                }
                overlayBlockTarget = nil
                if let target {
                    explodingBubbleIDs.remove(target.id)
                }
                withAnimation(.easeInOut(duration: 0.18)) {
                    overlayOpacity = 0.0
                    overlayPanelOpacity = 0.0
                    overlayPanelScale = 0.985
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { showOverlay = false }
            }
        } message: {
            Text(L.blockConfirmMessage)
        }
        .alert(L.reviewPromptTitle, isPresented: $showReviewPrompt) {
            Button(L.reviewPromptAction) {
                requestReviewOrOpenStore(appId: "0000000000")
                reviewCompleted = true
            }
            Button(L.reviewPromptLater, role: .cancel) { }
            Button(L.reviewPromptNever, role: .destructive) {
                reviewCompleted = true
            }
        } message: {
            Text(L.reviewPromptMessage)
        }
        .ignoresSafeArea()
    }
    // レビュー促進: 30分以上間隔のフォアグラウンド5回で表示
    private func checkReviewEligibility() {
        guard !reviewCompleted else { return }
        let now = Date().timeIntervalSince1970
        let elapsed = now - reviewLastForegroundDate
        // 初回 or 30分以上経過
        if reviewLastForegroundDate == 0 || elapsed >= 1800 {
            reviewForegroundCount += 1
            reviewLastForegroundDate = now
        }
        if reviewForegroundCount >= 5 {
            reviewForegroundCount = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                showReviewPrompt = true
            }
        }
    }

    // Widget側で言語非依存に識別するための安定キー（= 新 rawValue と同一）
    private func widgetBackgroundCaseName(for type: BackgroundType) -> String {
        return type.rawValue
    }

    // 時間帯（DayPhase）に応じた実画像名を返す：<rawValue>_<suffix>
    private func backgroundImageName(for type: BackgroundType, phase: DayPhase) -> String {
        return "\(type.rawValue)_\(phase.assetSuffix)"
    }
    
    // 自分の投稿 + お気に入りした投稿（重複排除）
    private var combinedDiaryBubbles: [Bubble] {
        let all = myBubbles + likedPosts
        let merged = Dictionary(grouping: all, by: { $0.docId ?? $0.id.uuidString })
            .compactMap { _, group -> Bubble? in
                let preferredGroup = group.sorted {
                    if $0.isMine != $1.isMine { return $0.isMine && !$1.isMine }
                    if $0.isPrivate != $1.isPrivate { return $0.isPrivate && !$1.isPrivate }
                    return $0.timestamp > $1.timestamp
                }
                guard var first = preferredGroup.first else { return nil }
                var tagGroups = group.map(\.tags)
                if let docId = first.docId {
                    tagGroups.append(tagStore.tags(for: docId))
                }
                first.tags = mergedOrderedTags(tagGroups, preferredOrder: tagStore.library)
                first.isMine = group.contains(where: \.isMine)
                first.isPrivate = group.contains(where: \.isPrivate)
                return first
            }
        return merged.sorted { $0.timestamp > $1.timestamp }
    }

    private var diaryOverlayLayer: some View {
        DiaryOverlayView(
            showDiaryOverlay: $showDiaryOverlay,
            bubbles: combinedDiaryBubbles,
            likedDocIds: likedDocIds,
            blockedUserIds: blockedUserIds,
            hasMoreRemoteRows: hasMoreMyDiary || hasMoreLikedDiary,
            isLoadingRemoteRows: isLoadingDiaryRemotePage,
            onLoadMoreRemote: {
                fetchNextDiaryRemotePage()
            },
            onDelete: { deleteMyBubble($0) },
            onEdited: { target, newText, newTags, newIsPrivate in
                applyDiaryEdit(
                    target: target,
                    newText: newText,
                    newTags: newTags,
                    newIsPrivate: newIsPrivate
                )
            },
            onTogglePrivate: { target in
                toggleBubblePrivacy(target)
            },
            onBlock: { blockedUserId in
                blockedUserIds.insert(blockedUserId)
            },
            onHidePost: { _ in
                // 非表示にした投稿はローカルで管理
            },
            phase: phase
        )
    }

    private func applyDiaryEdit(target: Bubble, newText: String, newTags: [String], newIsPrivate: Bool) {
        if let id = target.docId, let idx = myBubbles.firstIndex(where: { $0.docId == id }) {
            myBubbles[idx].message = newText
            myBubbles[idx].tags = newTags
            myBubbles[idx].isPrivate = newIsPrivate
            persistMyBubblesCache()
        }

        // 画面上の自分バブルにも即反映
        if let id = target.docId {
            if let idx = bubbles.firstIndex(where: { $0.docId == id }) {
                bubbles[idx].message = newText
                bubbles[idx].tags = newTags
                bubbles[idx].isPrivate = newIsPrivate
                if bubbles[idx].isMine { persistentMyBubble = bubbles[idx] }
            } else if let mineIdx = bubbles.firstIndex(where: \.isMine) {
                bubbles[mineIdx].message = newText
                bubbles[mineIdx].tags = newTags
                bubbles[mineIdx].isPrivate = newIsPrivate
                persistentMyBubble = bubbles[mineIdx]
            }
        } else if let mineIdx = bubbles.firstIndex(where: \.isMine) {
            bubbles[mineIdx].message = newText
            bubbles[mineIdx].tags = newTags
            bubbles[mineIdx].isPrivate = newIsPrivate
            persistentMyBubble = bubbles[mineIdx]
        }

        // 回転表示やウィジェットも即同期
        if !myRecentMessages.isEmpty {
            myRecentMessages[0].message = newText
        }
        updateWidgetData()
    }

    // ==== Subviews ====
    private let mainBottomAlignmentInset: CGFloat = 70
    private let chromeItemWidth: CGFloat = 98

    private var chrome: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(spacing: 4) {
                    MonochromeCircleButton2(
                        systemName: "plus.bubble",
                        size: 20,
                        label: L.chromePost,
                        bookmarkStyle: .softRounded,
                        showsMist: false,
                        underlineStyle: .lift,
                        contentWidth: chromeItemWidth
                    ) {
                        withAnimation { showInput = true }
                    }
                    .modifier(ChromeItemTransition(hidden: isChromeHidden, showDelay: 0.0))

                    MonochromeCircleButton2(systemName: "book.fill", size: 20, label: L.chromeDiary, bookmarkStyle: .notched, underlineStyle: .calm, contentWidth: chromeItemWidth) {
                        withAnimation(.easeInOut(duration: 0.3)) { showDiaryOverlay = true }
                    }
                    .modifier(ChromeItemTransition(hidden: isChromeHidden, showDelay: 0.10))

                    MonochromeCircleButton2(systemName: "wand.and.stars", size: 20, label: L.chromeDesign, bookmarkStyle: .square, underlineStyle: .drift, contentWidth: chromeItemWidth) {
                        withAnimation(.easeInOut(duration: 0.3))  { showMenu = true }
                    }
                    .modifier(ChromeItemTransition(hidden: isChromeHidden, showDelay: 0.20))

                    MonochromeCircleButton2(systemName: "gearshape", size: 20, label: L.chromeSettings, bookmarkStyle: .scalloped, underlineStyle: .steady, contentWidth: chromeItemWidth) {
                        withAnimation(.easeInOut(duration: 0.3))  { showSettings = true }
                    }
                    .modifier(ChromeItemTransition(hidden: isChromeHidden, showDelay: 0.30))
                }
                .frame(width: chromeItemWidth + 12, alignment: .leading)
            }
            .padding(.bottom, mainBottomAlignmentInset)
            .padding(.trailing, 34)
            .allowsHitTesting(!isChromeHidden)
        }
    }

    private var phraseRibbon: some View {
        VStack {
            Spacer()
            HStack {
                // Invisible full text to reserve the final layout size
                Text(phraseFullText.isEmpty ? " " : phraseFullText)
                    .font(.custom("ZenKurenaido-Regular", size: 15))
                    .fontWeight(.bold)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(6)
                    .tracking(0.6)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .hidden()
                    .overlay(alignment: .topLeading) {
                        // Visible typewriter text
                        Text(phraseTypewriterText)
                            .font(.custom("ZenKurenaido-Regular", size: 15))
                            .foregroundColor(.white)
                            .fontWeight(.bold)
                            .multilineTextAlignment(.leading)
                            .lineSpacing(6)
                            .tracking(0.6)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 20)
                            .shadow(color: .black.opacity(0.85), radius: 2.6, x: 0, y: 1)
                            .shadow(color: .white.opacity(0.50), radius: 2.8, x: 0, y: 0)
                            .shadow(color: .white.opacity(0.34), radius: 8.2, x: 0, y: 0)
                            .overlay(
                                Text(phraseTypewriterText)
                                    .font(.custom("ZenKurenaido-Regular", size: 15))
                                    .fontWeight(.bold)
                                    .foregroundColor(.white.opacity(0.60))
                                    .multilineTextAlignment(.leading)
                                    .lineSpacing(6)
                                    .tracking(0.6)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .padding(.horizontal, 20)
                                    .blur(radius: 3.4)
                                    .blendMode(.plusLighter)
                                    .allowsHitTesting(false)
                            )
                    }
                    .background(alignment: .leading) {
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 30, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.01, green: 0.03, blue: 0.07).opacity(0.30),
                                            Color(red: 0.01, green: 0.03, blue: 0.07).opacity(0.16),
                                            Color(red: 0.01, green: 0.03, blue: 0.07).opacity(0.03),
                                            .clear
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: 300, height: 100)
                                .blur(radius: 16)

                            Ellipse()
                                .fill(Color.white.opacity(0.11))
                                .frame(width: 200, height: 62)
                                .blur(radius: 24)
                                .offset(x: 18, y: -4)
                        }
                        .offset(x: -12, y: 8)
                        .allowsHitTesting(false)
                    }
                    .compositingGroup()
                Spacer()
            }
            .padding(.bottom, mainBottomAlignmentInset)
        }
        .animation(.easeInOut(duration: 0.2), value: isChromeHidden)
    }

    @ViewBuilder private func overlay(for bubble: Bubble) -> some View {
        let horizontalPadding: CGFloat = 40
        let contentPadding: CGFloat = 12
        let lineHeight: CGFloat = 22
        let visibleLines: CGFloat = 7
        let contentHeight = lineHeight * visibleLines + contentPadding * 2
        let labelOffsetX: CGFloat = 14
        let labelOffsetY: CGFloat = -12
        let labelCornerRadius: CGFloat = 6
        let labelBorderLineWidth: CGFloat = 1.35
        let isBlackTheme = (ThemeAccent.current == .black)
        let displayMessage = overlayDisplayMessage(for: bubble)
        let shouldHoldForTranslation = overlayShouldHoldForTranslation(for: bubble)

        ZStack {
            Color.black.opacity(overlayOpacity)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.24), value: overlayOpacity)
                .onTapGesture {
                    guard overlayIsInteractive else { return }
                    dismissOverlayWithPop()
                }

            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: true) {
                    HStack(alignment: .bottom, spacing: 0) {
                        overlayMessageText(for: bubble, displayMessage: displayMessage)
                            .font(.custom("ZenMaruGothic-Regular", size: 16))
                            .multilineTextAlignment(.leading)
                            .accessibilityLabel(displayMessage)
                            .animation(nil, value: overlayTranslatedText)
                            .animation(nil, value: overlayShowOriginalText)

                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, contentPadding)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard overlayIsInteractive else { return }
                        guard shouldHoldForTranslation == false else { return }
                        if typewriterText.count < displayMessage.count {
                            stopTypewriter()
                            typewriterText = displayMessage
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: contentHeight)
                .padding(.horizontal, horizontalPadding)

                Rectangle()
                    .fill(Color.white.opacity(0.9))
                    .frame(height: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .scaleEffect(x: overlayBottomLineScale, y: 1, anchor: .leading)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.bottom, 8)

                HStack(alignment: .center, spacing: 0) {
                    if !bubble.isMine {
                        overlayMetaText(
                            systemImage: "clock",
                            text: relativeTime(from: bubble.timestamp)
                        )

                        if overlayTranslatedText != nil {
                            overlayMetaDivider()
                                .padding(.horizontal, 7)

                            Button {
                                var transaction = Transaction()
                                transaction.animation = nil
                                withTransaction(transaction) {
                                    overlayShowOriginalText.toggle()
                                    restartOverlayTextPresentation(for: bubble)
                                }
                                HapticManager.selection()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: overlayShowOriginalText ? "text.bubble.fill" : "character.book.closed")
                                        .font(.system(size: 10, weight: .medium))
                                        .offset(y: 0.8)
                                    Text(overlayOriginalToggleLabel)
                                        .font(.custom("ZenMaruGothic-Regular", size: 11))
                                        .lineLimit(1)
                                }
                                .foregroundColor(.white.opacity(0.84))
                                .padding(.vertical, 8)
                                .padding(.horizontal, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(overlayShowOriginalText ? L.showTranslation : L.showOriginal)
                        } else if overlayCanTranslate(bubble) {
                            overlayMetaDivider()
                                .padding(.horizontal, 7)

                            Button {
                                startOverlayTranslationIfNeeded()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: overlayIsTranslating ? "hourglass" : "globe")
                                        .font(.system(size: 10, weight: .medium))
                                        .offset(y: 0.8)
                                    Text(overlayTranslateActionLabel)
                                        .font(.custom("ZenMaruGothic-Regular", size: 11))
                                        .lineLimit(1)
                                }
                                .foregroundColor(.white.opacity(0.84))
                                .padding(.vertical, 8)
                                .padding(.horizontal, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(overlayIsTranslating)
                            .accessibilityLabel(overlayTranslateActionLabel)
                        }

                        Spacer(minLength: 0)

                        overlayActionCluster(for: bubble)
                    } else if bubble.isMine {
                        overlayMetaText(
                            systemImage: "clock",
                            text: relativeTime(from: bubble.timestamp)
                        )

                        overlayMetaDivider()
                            .padding(.horizontal, 7)

                        overlayMetaText(
                            systemImage: "person.fill",
                            text: L.myPost
                        )

                        if bubble.isPrivate {
                            overlayMetaDivider()
                                .padding(.horizontal, 7)

                            overlayMetaText(
                                systemImage: "lock.fill",
                                text: L.private
                            )
                        }

                        Spacer(minLength: 0)
                    } else {
                        overlayMetaText(
                            systemImage: "clock",
                            text: relativeTime(from: bubble.timestamp)
                        )

                        Spacer(minLength: 0)

                        overlayActionCluster(for: bubble)
                    }
                }
                .frame(height: 28)
                .padding(.horizontal, horizontalPadding)
                .animation(nil, value: overlayTranslatedText)
                .animation(nil, value: overlayShowOriginalText)
                .transaction { transaction in
                    transaction.animation = nil
                }
                .animation(nil, value: overlayShowOriginalText)
            }
            .padding(.vertical, 14)
            .modifier(OverlayPanelSurfaceModifier())
            .background(alignment: .topLeading) {
                overlayPanelFill(
                    labelOffsetX: labelOffsetX,
                    labelOffsetY: labelOffsetY,
                    labelCornerRadius: labelCornerRadius
                )
            }
            .overlay {
                overlayPanelBorder(
                    labelOffsetX: labelOffsetX,
                    labelBorderLineWidth: labelBorderLineWidth
                )
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    Text(L.whisperLabel)
                        .font(.rpgTitle(11))
                        .rpgKerningTitle()
                        .foregroundColor(isBlackTheme ? .white : .black)
                    TodayBubbles()
                        .scaleEffect(0.88)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .overlay(
                    RoundedRectangle(cornerRadius: labelCornerRadius, style: .continuous)
                        .stroke(.white, lineWidth: labelBorderLineWidth)
                )
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { overlayLabelSize = g.size }
                        .onChange(of: g.size) { _, newSize in
                            overlayLabelSize = newSize
                        }
                })
                .offset(x: labelOffsetX, y: labelOffsetY)
            }
            
            .shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 10)
            .padding(.horizontal, 12)
            .offset(y: -100)
            .opacity(overlayPanelOpacity)
            .scaleEffect(overlayPanelScale)
            .allowsHitTesting(overlayIsInteractive)
        }
    }

    private func overlayPanelFill(
        labelOffsetX: CGFloat,
        labelOffsetY: CGFloat,
        labelCornerRadius: CGFloat
    ) -> some View {
        GeometryReader { proxy in
            Path { path in
                path.addRoundedRect(
                    in: CGRect(origin: .zero, size: proxy.size),
                    cornerSize: CGSize(width: 20, height: 20)
                )
                if overlayLabelSize.width > 0, overlayLabelSize.height > 0 {
                    path.addRoundedRect(
                        in: CGRect(
                            x: labelOffsetX,
                            y: labelOffsetY,
                            width: overlayLabelSize.width,
                            height: overlayLabelSize.height
                        ),
                        cornerSize: CGSize(width: labelCornerRadius, height: labelCornerRadius)
                    )
                }
            }
            .fill(Color.clear)
        }
        .allowsHitTesting(false)
    }

    private func overlayPanelBorder(
        labelOffsetX: CGFloat,
        labelBorderLineWidth: CGFloat
    ) -> some View {
        let panelBorderLineWidth: CGFloat = 2.0
        let cutoutInset = max(panelBorderLineWidth, labelBorderLineWidth) / 2

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(.white, lineWidth: panelBorderLineWidth)

            if overlayLabelSize.width > 0, overlayLabelSize.height > 0 {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.black)
                    .frame(
                        width: overlayLabelSize.width + labelBorderLineWidth,
                        height: overlayLabelSize.height + labelBorderLineWidth
                    )
                    .offset(
                        x: labelOffsetX - cutoutInset,
                        y: -12 - cutoutInset
                    )
                    .blendMode(.destinationOut)
            }
        }
        .compositingGroup()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func overlayActionMenu(for bubble: Bubble) -> some View {
        Menu {
            Button {
                let hiddenDocId = bubble.docId
                if let docId = hiddenDocId {
                    HiddenPostsManager.hide(docId: docId)
                    bubbles.removeAll { $0.docId == docId }
                    lastLayoutByDocId.removeValue(forKey: docId)
                    explodingBubbleIDs.remove(bubble.id)
                }
                withAnimation(.easeInOut(duration: 0.18)) {
                    overlayOpacity = 0.0
                    overlayPanelOpacity = 0.0
                    overlayPanelScale = 0.985
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                    showOverlay = false
                    if bubbles.count < maxBubbleCount {
                        fillOneFromRecentOthers()
                    }
                }
            } label: {
                Label(L.hideThisPost, systemImage: "eye.slash")
            }
            Divider()
            Button(role: .destructive) {
                overlayReportTarget = bubble
                overlayShowReportSheet = true
            } label: {
                Label(L.report, systemImage: "exclamationmark.triangle")
            }
            Button(role: .destructive) {
                overlayBlockTarget = bubble
                overlayShowBlockConfirm = true
            } label: {
                Label(L.blockUser, systemImage: "hand.raised")
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundColor(.white.opacity(0.7))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
    }

    private var overlayOriginalToggleLabel: String {
        if overlayShowOriginalText {
            return L.translatedText
        }
        if let code = overlayTranslationSourceLanguageCode {
            return L.originalText(displayLanguageName(forLanguageCode: code))
        }
        return L.originalText(nil)
    }

    private var overlayTranslateActionLabel: String {
        if overlayIsTranslating {
            return L.translating
        }
        if let code = overlayTranslationSourceLanguageCode {
            return L.translateAction(displayLanguageName(forLanguageCode: code))
        }
        return L.translateAction(nil)
    }

    private func overlayMetaText(systemImage: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .medium))
                .offset(y: 0.8)
            Text(text)
                .font(.custom("ZenMaruGothic-Regular", size: 12))
                .lineLimit(1)
        }
        .foregroundColor(.white.opacity(0.84))
    }

    private func overlayMetaDivider() -> some View {
        Circle()
            .fill(Color.white.opacity(0.30))
            .frame(width: 3, height: 3)
    }

    private func overlayActionCluster(for bubble: Bubble) -> some View {
        HStack(spacing: 2) {
            overlayActionMenu(for: bubble)
            overlayFavoriteButton(for: bubble)
        }
        .padding(.leading, 8)
    }

    @ViewBuilder
    private func overlayFavoriteButton(for bubble: Bubble) -> some View {
        Button(action: {
            guard let id = bubble.docId else { return }
            let uid = UserManager.shared.userId
            let isLiked = likedDocIds.contains(id)

            if isLiked {
                likedDocIds.remove(id)
                LikeService.unlikeAndDecrement(docId: id, by: uid) { err in
                    if let _ = err {
                        likedDocIds.insert(id)
                    }
                }
            } else {
                HapticManager.light()
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                    likeAnimating = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    withAnimation(.easeOut(duration: 0.6)) {
                        likeAnimating = false
                    }
                }

                likedDocIds.insert(id)
                LikeService.likeAndIncrement(docId: id, by: uid) { err in
                    if let _ = err {
                        likedDocIds.remove(id)
                    }
                }
            }
        }) {
            Image(systemName: (bubble.docId.flatMap { likedDocIds.contains($0) } ?? false) ? "star.fill" : "star")
                .scaleEffect(likeAnimating ? 1.22 : 1.0)
                .foregroundColor((bubble.docId.flatMap { likedDocIds.contains($0) } ?? false) ? .yellow : .white)
                .frame(width: 44, height: 44, alignment: .center)
                .contentShape(Rectangle())
        }
    }

    private func rpgRivet() -> some View {
        Circle()
            .fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.88), Color.white.opacity(0.28)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: 8, height: 8)
            .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 0.7))
            .shadow(color: .black.opacity(0.3), radius: 1, x: 0, y: 1)
    }

    private func startLikedListener() {
        likedListener?.remove()
        likedListener = LikeService.listenLikedIds(uid: UserManager.shared.userId) { ids in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                likedDocIds = ids
                resetLikedPostsPaging()
            }
        }
    }

    private func startBlockedListener() {
        blockedListener?.remove()
        blockedListener = BlockService.listenBlockedIds(uid: UserManager.shared.userId) { ids in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                blockedUserIds = ids
            }
        }
    }

    private func restartOverlayFadeAnimations() {
        overlayIsInteractive = false
        overlayOpacity = 0
        overlayPanelOpacity = 0
        overlayPanelScale = 0.95
        overlayBottomLineScale = 0
        stopTypewriter()
        typewriterText = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
            withAnimation(.easeOut(duration: 0.24)) {
                overlayOpacity = OverlayStyle.modalScrimOpacity
            }
            withAnimation(.easeOut(duration: 0.26)) {
                overlayPanelOpacity = 1.0
                overlayPanelScale = 1.0
            }
            withAnimation(.easeOut(duration: 0.22).delay(0.04)) {
                overlayBottomLineScale = 1.0
            }
        }
        if let message = selectedBubble?.message {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                guard showOverlay else { return }
                guard selectedBubble?.message == message else { return }
                if let bubble = selectedBubble {
                    prepareOverlayTranslation(for: bubble)
                    restartOverlayTextPresentation(for: bubble)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + overlayInteractiveDelay) {
            guard showOverlay else { return }
            overlayIsInteractive = true
        }
    }

    /// オーバーレイを閉じる → パッと消える＋ミニバブル弾ける → 0.5秒後フェードイン
    private func dismissOverlayWithPop() {
        guard let bubble = selectedBubble else { return }

        // 元バブルの実体（配列内）を取得
        let actualBubble: Bubble
        if bubble.isMine {
            actualBubble = bubbles.first(where: \.isMine) ?? bubble
        } else {
            actualBubble = bubbles.first { $0.docId == bubble.docId } ?? bubble
        }
        let bubbleID = actualBubble.id

        // ① オーバーレイを閉じる
        withAnimation(.easeInOut(duration: 0.18)) {
            overlayOpacity = 0.0
            overlayPanelOpacity = 0.0
            overlayPanelScale = 0.985
        }
        stopTypewriter()

        // ② 閉じた直後に新しい表示へつなぐ
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            showOverlay = false

            // ③ 別バブルがフェードイン（自分・他人共通）
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                if bubble.isMine {
                    // 自分バブル：ランダム過去投稿に差し替え
                    let nextRandom = myBubbles.randomElement()
                    if let idx = bubbles.firstIndex(where: \.isMine) {
                        let msg = nextRandom?.message ?? bubbles[idx].message
                        let doc = nextRandom?.docId ?? bubbles[idx].docId
                        let ts = nextRandom?.timestamp ?? bubbles[idx].timestamp
                        let relocated = relocateMyBubble(bubbles[idx], message: msg, docId: doc, timestamp: ts)
                        bubbles[idx] = relocated
                        persistentMyBubble = relocated
                        startBubbleFadeIn(for: relocated.id)
                    } else {
                        addMyBubbleToArray(
                            message: nextRandom?.message,
                            docId: nextRandom?.docId,
                            timestamp: nextRandom?.timestamp
                        )
                        if let mineID = bubbles.first(where: \.isMine)?.id {
                            startBubbleFadeIn(for: mineID)
                        }
                    }
                    explodingBubbleIDs.remove(bubbleID)
                    // フェードインアニメーション完了後にウィジェット更新（メインスレッドのブロッキング回避）
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        updateWidgetData()
                    }
                } else {
                    // 他人バブル：削除後、表示に入ってきた1件は必ずフェード
                    let beforeVisibleOtherIDs = Set(
                        visibleBubbles
                            .filter { !$0.isMine }
                            .map(\.id)
                    )

                    bubbles.removeAll { $0.id == bubbleID }
                    explodingBubbleIDs.remove(bubbleID)

                    let mineCount = bubbles.filter(\.isMine).count
                    let othersSlot = max(maxBubbleCount - mineCount, 0)
                    let visibleOtherIDsAfterRemoval = Set(
                        bubbles
                            .filter { !$0.isMine }
                            .prefix(othersSlot)
                            .map(\.id)
                    )

                    // 予備バブルが繰り上がってきた場合も、即表示ではなくフェードさせる
                    if let enteredID = visibleOtherIDsAfterRemoval.first(where: { !beforeVisibleOtherIDs.contains($0) }) {
                        startBubbleFadeIn(for: enteredID)
                    }

                    // 予備バブルがある時は1件間引いてから補充し、
                    // タップのたびに「新しい泡が生まれる」見え方を維持する
                    let hiddenReserveOthers = Array(
                        bubbles
                            .filter { !$0.isMine }
                            .dropFirst(othersSlot)
                    )
                    if let reserveToRemove = hiddenReserveOthers.first {
                        bubbles.removeAll { $0.id == reserveToRemove.id }
                    }

                    fillOneFromRecentOthers { addedBubble in
                        guard addedBubble == nil else { return }

                        var restoredBubble = actualBubble
                        if let placed = placeWithoutOverlap(restoredBubble, against: bubbles) {
                            restoredBubble = placed
                        }
                        bubbles.append(restoredBubble)
                        startBubbleFadeIn(for: restoredBubble.id)
                    }
                }
            }
        }
    }

    private func startBubbleFadeIn(for id: UUID) {
        fadingInBubbleIDs.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.easeInOut(duration: 0.9)) {
                _ = fadingInBubbleIDs.remove(id)
            }
        }
    }

    /// 指定したバブルを fade out させて、完了後にクロージャを呼ぶ。
    /// 実際に `bubbles` 配列から除去するのは呼び出し側の責務。
    private func startBubbleFadeOut(for id: UUID, duration: Double = 0.6, onComplete: @escaping () -> Void) {
        withAnimation(.easeInOut(duration: duration)) {
            fadingOutBubbleIDs.insert(id)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            onComplete()
            fadingOutBubbleIDs.remove(id)
        }
    }

    // ==== Typewriter ====
    private func startTypewriter(for message: String) {
        typewriterTask?.cancel()
        typewriterText = ""

        let perChar = messageSpeed.perCharDelay
        let shouldTick = (messageSpeed != .instant)

        if messageSpeed == .instant {
            typewriterText = message
            return
        }

        let symbols = CharacterSet(charactersIn: "。、．，！？！？…ー-~「」『』（）()[]{}<>〈〉《》【】♪★☆※→←↑↓／\\|・:;\"'.,!?")

        typewriterTask = Task { @MainActor in
            var charCounter = 0
            for ch in message {
                if Task.isCancelled { break }
                if ch == "\n" {
                    typewriterText.append(ch)
                    charCounter = 0
                    if perChar > 0 { try? await Task.sleep(nanoseconds: perChar) }
                    continue
                }
                typewriterText.append(ch)
                if String(ch).rangeOfCharacter(from: symbols) == nil {
                    charCounter += 1
                    if shouldTick && (charCounter % 2 == 1) {
                        // ★ 選択トーン（低/高）で再生
                        SFXManager.shared.playTypewriterTick(tone: messageTone)
                    }
                }
                if perChar > 0 { try? await Task.sleep(nanoseconds: perChar) }
            }
        }
    }

    private func stopTypewriter() {
        typewriterTask?.cancel()
        typewriterTask = nil
    }

    private var preferredTranslationLanguageCode: String {
        canonicalLanguageCode(AppLanguage.current.rawValue)
    }

    private var overlayTranslationStatusText: String {
        guard let code = overlayTranslationSourceLanguageCode else {
            return L.translationReady(nil)
        }
        return L.translationReady(displayLanguageName(forLanguageCode: code))
    }

    private func overlayDisplayMessage(for bubble: Bubble) -> String {
        if overlayShowOriginalText {
            return bubble.message
        }
        return overlayTranslatedText ?? bubble.message
    }

    private func overlayShouldHoldForTranslation(for bubble: Bubble) -> Bool {
        false
    }

    private func overlayCanTranslate(_ bubble: Bubble) -> Bool {
        bubble.isMine == false
        && overlayTranslationSourceLanguageCode != nil
        && overlayShouldSuppressTranslation(for: bubble.message) == false
        && overlayTranslatedText == nil
    }

    private func containsJapaneseScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3040...0x309F, // Hiragana
                 0x30A0...0x30FF, // Katakana
                 0x31F0...0x31FF, // Katakana Phonetic Extensions
                 0xFF66...0xFF9F: // Halfwidth Katakana
                return true
            default:
                return false
            }
        }
    }

    private func overlayShouldSuppressTranslation(for text: String) -> Bool {
        let preferred = canonicalLanguageCode(preferredTranslationLanguageCode)
        guard preferred == "ja" else { return false }
        return containsJapaneseScript(text)
    }

    private func reliableDetectedLanguageCode(for text: String) -> String? {
        let sourceText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sourceText.isEmpty == false else { return nil }

        let letterLikeCount = sourceText.unicodeScalars.reduce(into: 0) { count, scalar in
            if CharacterSet.letters.contains(scalar) || CharacterSet.decimalDigits.contains(scalar) {
                count += 1
            }
        }
        guard letterLikeCount >= 6 else { return nil }

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sourceText)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 2)
        guard let strongest = hypotheses.max(by: { $0.value < $1.value }) else { return nil }
        guard strongest.value >= 0.78 else { return nil }
        return strongest.key.rawValue
    }

    @ViewBuilder
    private func overlayMessageText(for bubble: Bubble, displayMessage: String) -> some View {
        if overlayShouldHoldForTranslation(for: bubble) {
            Text("").foregroundColor(.white)
        } else {
            overlayTypewriterText(for: displayMessage)
        }
    }

    private func restartOverlayTextPresentation(for bubble: Bubble) {
        let message = overlayDisplayMessage(for: bubble)
        if overlayShouldHoldForTranslation(for: bubble) {
            stopTypewriter()
            typewriterText = ""
            return
        }
        startTypewriter(for: message)
    }

    private func resetOverlayTranslationState() {
        overlayTranslatedText = nil
        overlayTranslationSourceText = ""
        overlayTranslationSourceLanguageCode = nil
        overlayTranslationBubbleKey = nil
        // Configuration は nil にしない（invalidate() で再利用するため）
        overlayIsTranslating = false
        overlayShowOriginalText = false
    }

    private func prepareOverlayTranslation(for bubble: Bubble) {
        resetOverlayTranslationState()
        guard bubble.isMine == false else { return }
        let sourceText = bubble.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sourceText.isEmpty == false else { return }

        let bubbleKey = bubble.stableKey
        if let cached = bubbleTranslationCache[bubbleKey] {
            overlayTranslationSourceLanguageCode = cached.sourceLanguageCode
            overlayTranslationBubbleKey = bubbleKey
            overlayTranslationSourceText = sourceText
            return
        }

        guard let rawLanguage = reliableDetectedLanguageCode(for: sourceText) else { return }

        let normalizedSource = canonicalLanguageCode(rawLanguage)
        let normalizedTarget = canonicalLanguageCode(preferredTranslationLanguageCode)
        guard normalizedSource != normalizedTarget else { return }
        guard overlayShouldSuppressTranslation(for: sourceText) == false else { return }

        overlayTranslationSourceText = sourceText
        overlayTranslationSourceLanguageCode = rawLanguage
        overlayTranslationBubbleKey = bubbleKey
    }

    private func startOverlayTranslationIfNeeded() {
        guard overlayIsTranslating == false else { return }
        guard overlayTranslatedText == nil else { return }
        guard let rawLanguage = overlayTranslationSourceLanguageCode else { return }
        guard overlayShouldSuppressTranslation(for: overlayTranslationSourceText) == false else { return }
        let normalizedSource = canonicalLanguageCode(rawLanguage)
        let normalizedTarget = canonicalLanguageCode(preferredTranslationLanguageCode)
        guard normalizedSource != normalizedTarget else { return }

        if let bubbleKey = overlayTranslationBubbleKey,
           let cached = bubbleTranslationCache[bubbleKey] {
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                overlayTranslatedText = cached.text
                overlayShowOriginalText = false
                if showOverlay, let bubble = selectedBubble {
                    restartOverlayTextPresentation(for: bubble)
                }
            }
            return
        }

        overlayIsTranslating = true
        let src = Locale.Language(identifier: canonicalLanguageCode(rawLanguage))
        let tgt = Locale.Language(identifier: normalizedTarget)
        if overlayTranslationConfiguration != nil {
            // 既存のConfigurationを更新 → invalidate()でtranslationTaskを再発火
            overlayTranslationConfiguration?.source = src
            overlayTranslationConfiguration?.target = tgt
            overlayTranslationConfiguration?.invalidate()
        } else {
            // 初回のみ新規作成（nil → non-nil でtranslationTaskが発火）
            overlayTranslationConfiguration = TranslationSession.Configuration(
                source: src,
                target: tgt
            )
        }
    }

    private func canonicalLanguageCode(_ code: String) -> String {
        let normalized = code
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()

        switch normalized {
        case "zh-hans", "zh-cn", "zh-sg":
            return "zh-Hans"
        case "zh-hant", "zh-tw", "zh-hk", "zh-mo":
            return "zh-Hant"
        case "pt-br":
            return "pt-BR"
        default:
            return String(normalized.split(separator: "-").first ?? Substring(normalized))
        }
    }

    private func displayLanguageName(forLanguageCode code: String) -> String {
        let normalized = canonicalLanguageCode(code)
        let locale = Locale(identifier: L.dateLocaleId)
        if normalized == "zh-Hans" {
            return locale.localizedString(forIdentifier: "zh-Hans") ?? "简体中文"
        }
        if normalized == "zh-Hant" {
            return locale.localizedString(forIdentifier: "zh-Hant") ?? "繁體中文"
        }
        if normalized == "pt-BR" {
            return locale.localizedString(forIdentifier: "pt-BR") ?? "Português (Brasil)"
        }
        if let languageName = locale.localizedString(forLanguageCode: normalized) {
            return languageName
        }
        return normalized.uppercased()
    }

    private func overlayTypewriterText(for fullMessage: String) -> Text {
        guard typewriterText.count < fullMessage.count else {
            return Text(fullMessage).foregroundColor(.white)
        }

        let hiddenStart = fullMessage.index(fullMessage.startIndex, offsetBy: typewriterText.count)
        let hiddenSuffix = String(fullMessage[hiddenStart...])
        return Text(typewriterText).foregroundColor(.white)
            + Text(hiddenSuffix).foregroundColor(.clear)
    }

    // ==== Animations ====
    private func startAnimations() {
        withAnimation(.linear(duration: 8).repeatForever(autoreverses: false))  { waveOffset = .pi * 2 }
        withAnimation(.linear(duration: 20).repeatForever(autoreverses: false)) { gradientRotation = 360 }
        withAnimation(.easeInOut(duration: 3).repeatForever(autoreverses: true)) { fireWorkPhase = 1 }
        withAnimation(.linear(duration: 15).repeatForever(autoreverses: false)) { abstractPhase = .pi * 2 }
    }

    // ==== Firestore ====
    /// 他人の公開バブルを最新 300 件取得するクエリ。Snapshot Listener の対象でもある。
    /// 時間フィルタは廃止（300 件の枠に新しい順で自然に新しいバブルが入る）。
    /// 古すぎる投稿は自然に枠から押し出されるので鮮度を担保できる。
    private func recentOtherPostsQuery() -> Query {
        let db = Firestore.firestore()
        return db.collection("bubbles")
            .whereField("isPrivate", isEqualTo: false)
            .order(by: "timestamp", descending: true)
            .limit(to: 300)
    }

    // ドキュメントからBubbleを生成し、条件に合うなら返す（自分除外・重なり回避・未表示除外・ブロックユーザー除外）
    private func candidateBubble(from doc: QueryDocumentSnapshot,
                                 current: [Bubble],
                                 excluding ids: Set<String>) -> Bubble? {
        let data = doc.data()
        let odoc = doc.documentID
        let uid = (data["userId"] as? String) ?? ""
        // 自分の投稿は除外
        if uid == UserManager.shared.userId { return nil }
        // 既に表示済みは除外
        if ids.contains(odoc) { return nil }
        // ブロックしたユーザーの投稿は除外
        if blockedUserIds.contains(uid) { return nil }
        // 非表示にした投稿は除外
        if HiddenPostsManager.isHidden(docId: odoc) { return nil }
        // 他人の非公開投稿は除外
        if (data["isPrivate"] as? Bool) == true { return nil }
        // 同じ投稿者の他人バブルが画面内に既定数以上ある場合は後回し
        // （特定ユーザーがタイムラインを独占するのを防ぐ）
        let maxPerAuthor = 3
        let sameAuthorCount = current.filter { !$0.isMine && $0.userId == uid }.count
        if sameAuthorCount >= maxPerAuthor { return nil }
        return makeDisplayBubble(from: doc, excluding: current)
    }

    /// 「フレッシュ未読」とみなす時間幅（投稿から何時間以内か）。
    /// これを超えた未読は「古い未読」として既読より前だけど後ろに回す。
    private var freshUnseenHours: TimeInterval { 6 * 60 * 60 }

    private func prioritizedDocsByPreferredLanguage(_ docs: [QueryDocumentSnapshot]) -> [QueryDocumentSnapshot] {
        // 6 象限の順序（言語優先 > 鮮度 > 既読）:
        //   1. 未読 × 優先言語 × 直近6h  × top-N シャッフル
        //   2. 未読 × 優先言語 × 6h超    × timestamp 降順
        //   3. 未読 × 非優先言語 × 直近6h × top-N シャッフル
        //   4. 未読 × 非優先言語 × 6h超   × timestamp 降順
        //   5. 既読 × 優先言語 × LRU 昇順
        //   6. 既読 × 非優先言語 × LRU 昇順
        //
        // 言語が一番強い軸: 優先言語のバブルを使い切るまで非優先言語は出ない。
        // 同じ言語内では「鮮度（直近6h 未読 → 古い未読 → 既読）」で並ぶ。
        //
        // 「未読が画面定員未満」になった瞬間に既読リストをリセット。
        // 単純な allSatisfy(seen) 判定だと、画面に出ても一度もタップされない
        // バブルが永久に未読扱いとなり 2 周目突入のトリガーが引かれない。
        // 未読数が maxBubbleCount を下回ったら 1 周終了とみなして seen を全消去 →
        // 1 周目と同じ「未読シャッフル」挙動を取り戻す。
        var seen = SeenBubblesManager.seenSet()
        var seenRank = SeenBubblesManager.seenRank()

        if !docs.isEmpty {
            let unseenCount = docs.lazy.filter { !seen.contains($0.documentID) }.count
            if unseenCount < maxBubbleCount {
                SeenBubblesManager.clear()
                seen = []
                seenRank = [:]
            }
        }

        let freshCutoff = Date().addingTimeInterval(-freshUnseenHours)

        var freshUnseenPreferred: [QueryDocumentSnapshot] = []
        var staleUnseenPreferred: [QueryDocumentSnapshot] = []
        var freshUnseenOther: [QueryDocumentSnapshot] = []
        var staleUnseenOther: [QueryDocumentSnapshot] = []
        var seenPreferred: [QueryDocumentSnapshot] = []
        var seenOther: [QueryDocumentSnapshot] = []

        for doc in docs {
            let isSeen = seen.contains(doc.documentID)
            let isPreferred = documentMatchesPreferredLanguage(doc)
            let isFresh = documentIsFresh(doc, cutoff: freshCutoff)
            switch (isSeen, isPreferred, isFresh) {
            case (false, true,  true):  freshUnseenPreferred.append(doc)
            case (false, true,  false): staleUnseenPreferred.append(doc)
            case (false, false, true):  freshUnseenOther.append(doc)
            case (false, false, false): staleUnseenOther.append(doc)
            case (true,  true,  _):     seenPreferred.append(doc)
            case (true,  false, _):     seenOther.append(doc)
            }
        }

        // 未読のフレッシュ象限: 新しい top N をシャッフル、それ以降は timestamp 降順
        let unseenShuffleTopN = 10
        freshUnseenPreferred = shufflePrefix(freshUnseenPreferred, count: unseenShuffleTopN)
        freshUnseenOther     = shufflePrefix(freshUnseenOther, count: unseenShuffleTopN)
        // 古い未読はあえてシャッフルせず timestamp 降順のまま（新しい方から消化）

        // 既読象限: LRU 昇順（古くに見たものが先）
        seenPreferred.sort { (seenRank[$0.documentID] ?? .max) < (seenRank[$1.documentID] ?? .max) }
        seenOther.sort     { (seenRank[$0.documentID] ?? .max) < (seenRank[$1.documentID] ?? .max) }

        return freshUnseenPreferred
            + staleUnseenPreferred
            + freshUnseenOther
            + staleUnseenOther
            + seenPreferred
            + seenOther
    }

    /// 投稿日時が `cutoff` 以降（=フレッシュ）かどうか判定。
    /// timestamp が欠けているドキュメントは古い扱い。
    private func documentIsFresh(_ doc: QueryDocumentSnapshot, cutoff: Date) -> Bool {
        guard let ts = doc.data()["timestamp"] as? Timestamp else { return false }
        return ts.dateValue() >= cutoff
    }

    /// 配列の先頭 count 件だけをシャッフルして返す（後ろは元の順序を維持）。
    private func shufflePrefix<T>(_ array: [T], count: Int) -> [T] {
        guard array.count > 1, count > 1 else { return array }
        let n = min(count, array.count)
        return Array(array.prefix(n)).shuffled() + Array(array.dropFirst(n))
    }

    private func documentMatchesPreferredLanguage(_ doc: QueryDocumentSnapshot) -> Bool {
        guard let message = doc.data()["message"] as? String else { return false }
        let sourceText = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sourceText.isEmpty == false else { return false }

        guard let rawLanguage = reliableDetectedLanguageCode(for: sourceText) else { return false }

        return canonicalLanguageCode(rawLanguage) == canonicalLanguageCode(preferredTranslationLanguageCode)
    }
    private func fetchMyBubbles() {
        myDiaryCursor = nil
        hasMoreMyDiary = false
        myBubbles = loadCachedMyBubbles()
        fetchNextMyBubblesPage()
    }

    private func fetchNextMyBubblesPage(completion: (() -> Void)? = nil) {
        guard !isLoadingMyDiaryPage else { completion?(); return }

        isLoadingMyDiaryPage = true
        let db = Firestore.firestore()
        let userIds = myBubbleFetchUserIds()
        let group = DispatchGroup()
        var fetchedDocs: [QueryDocumentSnapshot] = []
        var firstError: Error?

        for userId in userIds {
            group.enter()
            db.collection("bubbles")
                .whereField("userId", isEqualTo: userId)
                .getDocuments { snapshot, error in
                    defer { group.leave() }
                    if let error {
                        if firstError == nil { firstError = error }
                        return
                    }
                    guard let docs = snapshot?.documents else { return }
                    fetchedDocs.append(contentsOf: docs)
                }
        }

        group.notify(queue: .main) {
            defer { isLoadingMyDiaryPage = false; completion?() }
            if let error = firstError {
                print("fetchNextMyBubblesPage error:", error)
                fetchMyBubblesFallbackAll()
                return
            }

            var page: [Bubble] = []
            page.reserveCapacity(fetchedDocs.count)
            let uniqueDocs = Dictionary(grouping: fetchedDocs, by: \.documentID)
                .compactMap { $0.value.max(by: { lhs, rhs in
                    let lhsTime = (lhs.data()["timestamp"] as? Timestamp)?.dateValue() ?? .distantPast
                    let rhsTime = (rhs.data()["timestamp"] as? Timestamp)?.dateValue() ?? .distantPast
                    return lhsTime < rhsTime
                }) }
                .sorted {
                    let lhsTime = ($0.data()["timestamp"] as? Timestamp)?.dateValue() ?? .distantPast
                    let rhsTime = ($1.data()["timestamp"] as? Timestamp)?.dateValue() ?? .distantPast
                    return lhsTime > rhsTime
                }
            for doc in uniqueDocs {
                if let b = mapDocToBubble(doc, isMine: true) { page.append(b) }
            }

            myBubbles = mergedMyBubbles(remote: page, cached: loadCachedMyBubbles())
            myDiaryCursor = nil
            hasMoreMyDiary = false
            persistMyBubblesCache()

            // 自己修復: bubble.tags に含まれるがタグライブラリに登録されていないタグを補填
            let tagsFromBubbles = Set(self.myBubbles.flatMap(\.tags))
            TagStore.shared.reconcileWithBubbleTags(tagsFromBubbles)

            // ★ 自分バブルをタイムラインに配置（bubbles 配列に統合）
            let recent = myBubbles.prefix(3).map { (message: $0.message, timestamp: $0.timestamp) }
            myRecentMessages = Array(recent)
            myMessageRotationIndex = 0

            if myBubbles.first != nil {
                self.addMyBubbleToArray()
            }
            if self.initialBubblesLoaded && !self.bubblesReady { self.bubblesReady = true }
            self.updateWidgetData()
        }
    }

    private func fetchMyBubblesFallbackAll() {
        let db = Firestore.firestore()
        let userIds = myBubbleFetchUserIds()
        let group = DispatchGroup()
        var fetchedDocs: [QueryDocumentSnapshot] = []

        for userId in userIds {
            group.enter()
            db.collection("bubbles")
                .whereField("userId", isEqualTo: userId)
                .getDocuments { snapshot, error in
                    defer { group.leave() }
                    if let error {
                        print("fetchMyBubblesFallbackAll error:", error)
                        return
                    }
                    fetchedDocs.append(contentsOf: snapshot?.documents ?? [])
                }
        }

        group.notify(queue: .main) {
            let uniqueDocs = Dictionary(grouping: fetchedDocs, by: \.documentID)
                .compactMap { $0.value.max(by: { lhs, rhs in
                    let lhsTime = (lhs.data()["timestamp"] as? Timestamp)?.dateValue() ?? .distantPast
                    let rhsTime = (rhs.data()["timestamp"] as? Timestamp)?.dateValue() ?? .distantPast
                    return lhsTime < rhsTime
                }) }
            var list: [Bubble] = []
            list.reserveCapacity(uniqueDocs.count)
            for doc in uniqueDocs {
                if let b = mapDocToBubble(doc, isMine: true) { list.append(b) }
            }
            list.sort { $0.timestamp > $1.timestamp }
            myBubbles = mergedMyBubbles(remote: list, cached: loadCachedMyBubbles())
            myDiaryCursor = nil
            hasMoreMyDiary = false
            persistMyBubblesCache()

            // 自己修復: bubble.tags に含まれるがタグライブラリに登録されていないタグを補填
            let tagsFromBubbles = Set(myBubbles.flatMap(\.tags))
            TagStore.shared.reconcileWithBubbleTags(tagsFromBubbles)

            let recent = myBubbles.prefix(3).map { (message: $0.message, timestamp: $0.timestamp) }
            myRecentMessages = Array(recent)
            myMessageRotationIndex = 0

            if myBubbles.first != nil {
                addMyBubbleToArray()
            }
            if initialBubblesLoaded && !bubblesReady { bubblesReady = true }
            updateWidgetData()
        }
    }

    private func myBubbleFetchUserIds() -> [String] {
        let current = UserManager.shared.userId
        let legacy = UserManager.shared.legacyLocalId
        if current == legacy {
            return [current]
        }
        return [current, legacy]
    }

    private func fetchNextDiaryRemotePage() {
        guard !isLoadingDiaryRemotePage else { return }
        guard hasMoreMyDiary || hasMoreLikedDiary else { return }
        isLoadingDiaryRemotePage = true

        let group = DispatchGroup()
        if hasMoreMyDiary {
            group.enter()
            fetchNextMyBubblesPage { group.leave() }
        }
        if hasMoreLikedDiary {
            group.enter()
            fetchNextLikedPostsPage { group.leave() }
        }

        if !hasMoreMyDiary && !hasMoreLikedDiary {
            isLoadingDiaryRemotePage = false
            return
        }

        group.notify(queue: .main) {
            isLoadingDiaryRemotePage = false
        }
    }

    /// 他人バブルの取得口。初回は listener を起動し、最初の snapshot で画面を
    /// 初期化する。2 回目以降の snapshot（= 他ユーザーが新規投稿した瞬間など）
    /// は tryAppendIncomingBubble で自動追加する。
    /// 既にロード済みの状態で呼ばれた場合は不足分の補充だけ行う。
    private func listenForNewBubbles(forceRebuild: Bool = false) {
        if initialBubblesLoaded && !forceRebuild {
            refillChained(remaining: max(0, maxBubbleCount - bubbles.count))
            return
        }

        if forceRebuild {
            hasReceivedInitialOthersSnapshot = false
        }

        if otherBubblesListener == nil {
            startOtherBubblesListener()
            // listener の初回 snapshot で bootstrapOtherBubblesFromPool() が走る。
            return
        }

        // Listener が既に動いていて forceRebuild された場合、
        // プールにデータがあれば即座に bootstrap を走らせる
        // （次の snapshot が来るのを待たない）。
        if forceRebuild, !otherBubblesPool.isEmpty {
            bootstrapOtherBubblesFromPool()
            hasReceivedInitialOthersSnapshot = true
        }
    }

    /// Firestore への snapshot listener を起動。
    private func startOtherBubblesListener() {
        otherBubblesListener?.remove()
        otherBubblesListener = recentOtherPostsQuery().addSnapshotListener { snapshot, error in
            if let error = error {
                print("other bubbles listener error:", error)
                AnalyticsService.recordNonFatal(error, context: ["where": "otherBubblesListener"])
                return
            }
            guard let snapshot = snapshot else { return }

            let isInitial = !self.hasReceivedInitialOthersSnapshot
            self.hasReceivedInitialOthersSnapshot = true
            self.otherBubblesPool = snapshot.documents

            if isInitial {
                self.bootstrapOtherBubblesFromPool()
            } else {
                // 2 回目以降 = サーバ側で何かが変わった。追加分だけを画面に反映。
                for change in snapshot.documentChanges where change.type == .added {
                    self.tryAppendIncomingBubble(from: change.document)
                }
            }
        }
    }

    /// listener の最初の snapshot を受けた時に画面を一括で埋める。
    /// 従来の「recent → older にフォールバック」の挙動はここで再現する。
    private func bootstrapOtherBubblesFromPool() {
        var fetched: [Bubble] = []
        var excluding = Set(bubbles.compactMap { $0.docId })
        if let last = lastPoppedDocId {
            excluding.insert(last)
        }
        // mergeOtherBubbles で自分バブル 1 件が先に追加される前提で、
        // 他人バブルの枠は maxBubbleCount - 1 に抑える。こうしないと画面上の
        // 合計が maxBubbleCount を超え、以降の refill で常に「slot 満杯」
        // 判定となって popした元バブルが復元され続けるループに陥る。
        let targetCount = max(0, maxBubbleCount - 1)

        let docs = prioritizedDocsByPreferredLanguage(otherBubblesPool)
        for doc in docs {
            if let b = candidateBubble(from: doc, current: fetched, excluding: excluding) {
                if profanityFilterEnabled && containsBannedWord(in: b.message) { continue }
                excluding.insert(doc.documentID)
                fetched.append(b)
                if fetched.count >= targetCount { break }
            }
        }

        DispatchQueue.main.async {
            self.mergeOtherBubbles(fetched)
        }
    }

    /// フォアグラウンド復帰時に、画面上の「古い他人バブル」(投稿から6h超)を
    /// フェードアウトで消して、直後に最新のバブルでフェードイン差し替える。
    /// 鮮度を保つための再帰。
    private func refreshStaleOtherBubblesOnForeground() {
        guard hasReceivedInitialOthersSnapshot else { return }
        let cutoff = Date().addingTimeInterval(-foregroundStaleBubbleAge)

        // 古くなった他人バブルを特定
        let stale = bubbles.filter { !$0.isMine && $0.timestamp < cutoff }
        guard !stale.isEmpty else { return }

        // 現在画面に残る（＝差し替え対象ではない）docId 群を除外セットに
        var excluding: Set<String> = []
        for b in bubbles where !stale.contains(where: { $0.id == b.id }) {
            if let id = b.docId { excluding.insert(id) }
        }
        if let last = lastPoppedDocId {
            excluding.insert(last)
        }

        // プールから新鮮な候補を先に確保（フェードアウト中に pool が変わる可能性もあるが
        // 現時点のスナップショットで十分鮮度が高い）
        let prioritized = prioritizedDocsByPreferredLanguage(otherBubblesPool)
        var replacements: [Bubble] = []
        var workingBubbles = bubbles
        // stale を除去した仮想 current で重複チェック
        workingBubbles.removeAll { s in stale.contains(where: { $0.id == s.id }) }

        for doc in prioritized {
            guard replacements.count < stale.count else { break }
            if excluding.contains(doc.documentID) { continue }
            guard var b = candidateBubble(from: doc, current: workingBubbles, excluding: excluding) else { continue }
            if profanityFilterEnabled && containsBannedWord(in: b.message) { continue }
            // ランダム位置を振り直す
            let size = CGFloat.random(in: effectiveBubbleSizeRange)
            let pos = makePosition(size: size)
            b.size = size
            b.basePosition = pos
            b.position = pos
            if let placed = placeWithoutOverlap(b, against: workingBubbles) {
                workingBubbles.append(placed)
                replacements.append(placed)
                excluding.insert(doc.documentID)
            }
        }

        // 何も取れなかったら何もしない（画面を乱さない）
        guard !replacements.isEmpty else { return }

        // 古い方をフェードアウト → 完了後に array から除去 → 新しい方をフェードイン
        let fadeOutDuration: Double = 0.6
        let fadeInDelay: Double     = 0.3   // 重ねて少し先に新しい方が現れる

        // 新しい候補が確保できた数だけ stale を差し替える（足りなければ一部は残す）
        let staleToRemove = Array(stale.prefix(replacements.count))
        for s in staleToRemove {
            startBubbleFadeOut(for: s.id, duration: fadeOutDuration) {
                // fade out 完了時に bubbles 配列から除去
                bubbles.removeAll { $0.id == s.id }
            }
        }

        // 少し遅らせて新しい方を追加・フェードイン開始
        DispatchQueue.main.asyncAfter(deadline: .now() + fadeInDelay) {
            for r in replacements {
                startBubbleFadeIn(for: r.id)
                bubbles.append(r)
            }
        }
    }

    /// listener から届いた新規ドキュメントを画面に積む（枠が空いていれば）。
    private func tryAppendIncomingBubble(from doc: QueryDocumentSnapshot) {
        // 既に表示中
        if bubbles.contains(where: { $0.docId == doc.documentID }) { return }

        // 空き枠確認
        let mineCount = bubbles.filter(\.isMine).count
        let othersSlot = max(maxBubbleCount - mineCount, 0)
        let currentOthersCount = bubbles.filter { !$0.isMine }.count
        guard currentOthersCount < othersSlot else { return }

        var excluding = Set(bubbles.compactMap { $0.docId })
        if let last = lastPoppedDocId {
            excluding.insert(last)
        }

        guard let b = candidateBubble(from: doc, current: bubbles, excluding: excluding) else { return }
        if profanityFilterEnabled && containsBannedWord(in: b.message) { return }

        DispatchQueue.main.async {
            self.startBubbleFadeIn(for: b.id)
            self.bubbles.append(b)
        }
    }


    /// ✅ 足りない場合にNGを除外しつつ再取得
    private func fetchAdditionalNonProfaneBubbles(
        excluding: Set<String>,
        current: [Bubble],
        target: Int,
        completion: @escaping ([Bubble]) -> Void
    ) {
        let db = Firestore.firestore()
        db.collection("bubbles")
            .whereField("isPrivate", isEqualTo: false)
            .order(by: "timestamp", descending: true)
            .limit(to: 300)
            .getDocuments { snapshot, error in
                if let error = error {
                    print("fallback fetch error:", error)
                    completion(current) // ←失敗しても現状返す
                    return
                }

                var result = current
                let docs = prioritizedDocsByPreferredLanguage(snapshot?.documents ?? [])
                for doc in prioritizedDocsByPreferredLanguage(docs) {
                    guard let b = candidateBubble(from: doc, current: result, excluding: excluding) else { continue }
                    if profanityFilterEnabled && containsBannedWord(in: b.message) { continue }

                    result.append(b)
                    if result.count >= target { break }
                }

                completion(result)
            }
    }
    func fetchTimelineBubbles() {
        var fetched: [Bubble] = []
        var excluding = Set<String>()

        func attemptFetch(from query: Query, completion: @escaping () -> Void) {
            query.getDocuments { snapshot, error in
                guard let docs = snapshot?.documents else {
                    completion(); return
                }

                for doc in docs {
                    if excluding.contains(doc.documentID) { continue }
                    if let bubble = candidateBubble(from: doc, current: fetched, excluding: excluding) {
                        if profanityFilterEnabled && containsBannedWord(in: bubble.message) {
                            continue // スキップ！
                        }

                        excluding.insert(doc.documentID)
                        fetched.append(bubble)

                        if fetched.count >= UIConst.targetTimelineCount {
                            break
                        }
                    }
                }

                completion()
            }
        }

        attemptFetch(from: recentOtherPostsQuery()) {
            self.bubbles = fetched
        }
    }
    private func uploadInitialMessagesToFirestore() {
        let db = Firestore.firestore()
        for message in initialMessages {
            let size: CGFloat = .random(in: effectiveBubbleSizeRange)
            let pos = CGPoint(x: .random(in: 100...300), y: .random(in: 200...600))
            let data: [String: Any] = [
                "message": message,
                "x": pos.x,
                "y": pos.y,
                "size": size,
                "timestamp": Timestamp(date: Date())
            ]
            db.collection("bubbles").addDocument(data: data)
        }
    }

    private func saveBubbleToFirestore(_ bubble: Bubble, completion: @escaping (String?) -> Void) {
        let db = Firestore.firestore()
        let data: [String: Any] = [
            "message": bubble.message,
            "x": bubble.position.x,
            "y": bubble.position.y,
            "size": bubble.size,
            "timestamp": Timestamp(date: bubble.timestamp),
            "userId": UserManager.shared.userId,
            "tags": bubble.tags
        ]
        db.collection("bubbles").addDocument(data: data) { error in
            if let error = error { print("saveBubbleToFirestore error:", error); completion(nil); return }
            completion(nil)
        }
    }

    private func deleteBubbleFromFirestore(docId: String, completion: @escaping () -> Void) {
        Firestore.firestore().collection("bubbles").document(docId).delete { _ in completion() }
    }

    /// 公開/非公開を切り替え（記憶画面のメニューから呼ばれる）
    private func toggleBubblePrivacy(_ bubble: Bubble) {
        guard let docId = bubble.docId else { return }
        let newPrivate = !bubble.isPrivate
        // ローカル即時反映
        if let idx = myBubbles.firstIndex(where: { $0.docId == docId }) {
            myBubbles[idx].isPrivate = newPrivate
            persistMyBubblesCache()
        }
        if let idx = bubbles.firstIndex(where: { $0.docId == docId }) {
            bubbles[idx].isPrivate = newPrivate
        }
        // Firestore更新
        FirestoreService.updatePrivacy(docId: docId, isPrivate: newPrivate) { result in
            if case .failure(let err) = result {
                print("❌ updatePrivacy error:", err)
                // 失敗時はロールバック
                if let idx = self.myBubbles.firstIndex(where: { $0.docId == docId }) {
                    self.myBubbles[idx].isPrivate = !newPrivate
                    self.persistMyBubblesCache()
                }
                if let idx = self.bubbles.firstIndex(where: { $0.docId == docId }) {
                    self.bubbles[idx].isPrivate = !newPrivate
                }
            }
        }
        HapticManager.selection()
    }

    // ==== Public API (機能名そのまま) ====
    @discardableResult
    private func generateBubble(targetCount: Int = UIConst.targetTimelineCount) -> Bool {
        guard viewSize != .zero else { return false }

        let size = CGFloat.random(in: effectiveBubbleSizeRange)
        let pos = makePosition(size: size)
        let seed = createBubble(position: pos, size: size, message: initialMessages.randomElement() ?? "Hello", isMine: false)
        guard let placed = placeWithoutOverlap(seed, against: bubbles) else { return false }
        bubbles.append(placed)
        return true
    }

    private func fetchMyBubblesLegacyMap(_ docs: [QueryDocumentSnapshot]) -> [Bubble] { // 互換用途のヘルパ（使っていないが残置）
        docs.compactMap { mapDocToBubble($0, isMine: true) }
    }

    private var myBubbleCacheKey: String {
        "cached_my_bubbles_v1_\(UserManager.shared.userId)"
    }

    private func loadCachedMyBubbles() -> [Bubble] {
        guard let data = UserDefaults.standard.data(forKey: myBubbleCacheKey),
              let entries = try? JSONDecoder().decode([CachedMyBubbleEntry].self, from: data) else {
            return []
        }

        return entries.map { entry in
            var bubble = createBubble(
                position: makePosition(size: .random(in: effectiveBubbleSizeRange)),
                size: .random(in: effectiveBubbleSizeRange),
                message: entry.message,
                isMine: true,
                tags: entry.tags
            )
            bubble.timestamp = entry.timestamp
            bubble.docId = entry.docId
            bubble.isPrivate = entry.isPrivate
            bubble.userId = entry.userId
            return bubble
        }
    }

    private func persistMyBubblesCache() {
        let entries = myBubbles.map { bubble in
            CachedMyBubbleEntry(
                localId: bubble.id.uuidString,
                docId: bubble.docId,
                message: bubble.message,
                timestamp: bubble.timestamp,
                tags: bubble.tags,
                isPrivate: bubble.isPrivate,
                userId: bubble.userId
            )
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: myBubbleCacheKey)
    }

    private func mergedMyBubbles(remote: [Bubble], cached: [Bubble]) -> [Bubble] {
        // 削除しようとして権限不足だったバブルはローカル非表示扱いとして弾く
        let hiddenLocally = LocallyHiddenBubblesManager.loadSet()
        let filterAll = (remote + cached).filter { b in
            guard let id = b.docId else { return true }
            return !hiddenLocally.contains(id)
        }
        let merged = Dictionary(grouping: filterAll, by: { $0.docId ?? "\($0.message)|\($0.timestamp.timeIntervalSince1970)" })
            .compactMap { _, group -> Bubble? in
                let preferred = group.sorted {
                    if $0.isPrivate != $1.isPrivate { return $0.isPrivate && !$1.isPrivate }
                    return $0.timestamp > $1.timestamp
                }
                guard var first = preferred.first else { return nil }
                first.isMine = true
                first.isPrivate = group.contains(where: \.isPrivate)
                first.tags = mergedOrderedTags(group.map(\.tags))
                return first
            }
            .sorted { $0.timestamp > $1.timestamp }
        return merged
    }

    private func generateRandomLocalBubble(message: String) -> Bubble {
        let size: CGFloat = .random(in: effectiveBubbleSizeRange)
        let pos = makePosition(size: size)
        return createBubble(position: pos, size: size, message: message, isMine: false)
    }

    // MARK: - ウィジェットデータ共有
    private func appendWidgetDebugLog(_ message: String) {
#if DEBUG
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.appricot.bubblesns"
        ) else { return }
        let logURL = containerURL.appendingPathComponent("widget_debug.log")
        let ts = ISO8601DateFormatter().string(from: Date())
        let line = "[\(ts)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: logURL.path) {
            if let handle = try? FileHandle(forWritingTo: logURL) {
                defer { try? handle.close() }
                try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
        } else {
            try? data.write(to: logURL, options: .atomic)
        }
#endif
    }

    private func updateWidgetData(forcedBackground: BackgroundType? = nil) {
        let defaults = UserDefaults(suiteName: "group.com.appricot.bubblesns")
        let refreshToken = Date().timeIntervalSince1970
        // 明示的に渡された背景タイプがあればそちらを優先（onChange の timing 問題を回避）
        let effectiveBg = forcedBackground ?? backgroundType
        appendWidgetDebugLog("updateWidgetData forced=\(forcedBackground?.rawValue ?? "nil") current=\(backgroundType.rawValue) effective=\(effectiveBg.rawValue)")

        let shapeRaw = String(describing: shapeType).components(separatedBy: "(").first ?? "glossyBubble"
        let currentMyBubble = bubbles.first(where: \.isMine) ?? persistentMyBubble ?? myBubbles.first

        // ── 軽量データ（メインスレッドで即反映）──
        if let mine = currentMyBubble {
            let data = WidgetBubbleData(
                message: mine.message,
                timestamp: mine.timestamp,
                colorName: mine.bubbleColorType.rawValue,
                shapeType: shapeRaw,
                tailLeft: mine.tailLeft
            )
            if let encoded = try? JSONEncoder().encode(data) {
                defaults?.set(encoded, forKey: "widget_latestBubble")
                defaults?.set(encoded, forKey: "widget_randomBubble")
            }
        } else {
            defaults?.removeObject(forKey: "widget_latestBubble")
            defaults?.removeObject(forKey: "widget_randomBubble")
        }
        defaults?.set(effectiveBg.rawValue, forKey: "widget_backgroundType")
        defaults?.set(effectiveBg.rawValue, forKey: "widget_backgroundRawType")
        defaults?.set(widgetBackgroundCaseName(for: effectiveBg), forKey: "widget_backgroundCase")
        defaults?.set(shapeRaw, forKey: "widget_shapeType")
        defaults?.set(refreshToken, forKey: "widget_refreshToken")

        let bgFileName = "widget_bg_\(Int(refreshToken * 1000)).jpg"
        defaults?.set(bgFileName, forKey: "widget_backgroundFile")

        let payload = WidgetSharedPayload(
            message: currentMyBubble?.message ?? "",
            timestamp: currentMyBubble?.timestamp ?? Date(),
            colorName: currentMyBubble?.bubbleColorType.rawValue ?? "スカイブルー",
            shapeType: shapeRaw,
            tailLeft: currentMyBubble?.tailLeft ?? true,
            backgroundTheme: effectiveBg.rawValue,
            backgroundRawType: effectiveBg.rawValue,
            backgroundCase: widgetBackgroundCaseName(for: effectiveBg),
            refreshToken: refreshToken,
            backgroundFile: bgFileName
        )
        saveWidgetSharedPayload(payload)
        defaults?.synchronize()

        // ── 重い画像処理（バックグラウンドスレッドで実行）──
        let bgImage = resolvedWidgetBackgroundImage(for: effectiveBg)
        DispatchQueue.global(qos: .userInitiated).async {
            let optimizedImage = self.optimizedWidgetImage(bgImage)

            // ファイル書き出し（App Groupコンテナへ）
            self.saveBackgroundImageForWidget(fileName: bgFileName, image: optimizedImage)
            self.saveBackgroundImageForWidget(fileName: "widget_bg_current.jpg", image: optimizedImage)
            self.saveBackgroundImageForWidget(fileName: "widget_bg.jpg", image: optimizedImage)

            // UserDefaults へフォールバック保存（重すぎるデータは避ける）
            if let bgData = optimizedImage.jpegData(compressionQuality: 0.88) {
                defaults?.set(bgData, forKey: "widget_backgroundData")
                defaults?.set(refreshToken, forKey: "widget_backgroundDataToken")
            } else {
                defaults?.removeObject(forKey: "widget_backgroundData")
                defaults?.removeObject(forKey: "widget_backgroundDataToken")
            }
            defaults?.synchronize()

            // 古い画像ファイルの削除
            self.cleanupOldWidgetBackgroundFiles(keep: bgFileName)

            // WidgetKit リロード（メインスレッドで実行）
            DispatchQueue.main.async {
                WidgetCenter.shared.reloadAllTimelines()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
        }
    }

    /// App Groupコンテナ内の古い widget_bg_*.jpg を削除する（最新3件は残す）
    private func cleanupOldWidgetBackgroundFiles(keep currentFileName: String) {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.appricot.bubblesns"
        ) else { return }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: containerURL, includingPropertiesForKeys: nil) else { return }
        // widget_bg_<数字>.jpg だけを対象に、名前降順（=新しい順）でソート
        let bgFiles = files.filter {
            let n = $0.lastPathComponent
            return n.hasPrefix("widget_bg_") && n.hasSuffix(".jpg") && n != "widget_bg.jpg"
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        // 最新3件 + 現在のファイルは残し、それ以外を削除
        for (i, file) in bgFiles.enumerated() {
            let name = file.lastPathComponent
            if name == currentFileName { continue }
            if i < 3 { continue }  // 最新3件はキープ
            try? fm.removeItem(at: file)
        }
    }

    /// 現在の背景画像をApp Group共有コンテナに保存（ウィジェット用）
    private func saveBackgroundImageForWidget(fileName: String = "widget_bg.jpg", bg: BackgroundType? = nil, image: UIImage? = nil) {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.appricot.bubblesns"
        ) else { return }
        let img = image ?? optimizedWidgetImage(resolvedWidgetBackgroundImage(for: bg ?? backgroundType))

        let fileURL = containerURL.appendingPathComponent(fileName)
        // 画質優先を維持しつつ、WidgetKitで扱えるサイズに抑える
        if let data = img.jpegData(compressionQuality: 0.9) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private func optimizedWidgetImage(_ image: UIImage) -> UIImage {
        let maxSide: CGFloat = 1600
        let size = image.size
        guard size.width > maxSide || size.height > maxSide else { return image }

        let ratio = min(maxSide / size.width, maxSide / size.height)
        let newSize = CGSize(width: size.width * ratio, height: size.height * ratio)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    private func saveWidgetSharedPayload(_ payload: WidgetSharedPayload) {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.com.appricot.bubblesns"
        ) else { return }
        let url = containerURL.appendingPathComponent("widget_payload.json")
        guard let data = try? JSONEncoder().encode(payload) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func resolvedWidgetBackgroundImage(for bg: BackgroundType? = nil) -> UIImage {
        let effectiveBg = bg ?? backgroundType
        let phase = DayPhase.from()
        let base = effectiveBg.rawValue
        let candidates = [
            "\(base)_\(phaseSuffix(phase))",
            base
        ]
        for c in candidates {
            if let img = UIImage(named: c) {
                return img
            }
        }
        // アセット解決に失敗しても、必ず画像を書き出して更新させる
        return fallbackWidgetBackgroundImage(for: effectiveBg, phase: phase)
    }

    private func fallbackWidgetBackgroundImage(for type: BackgroundType, phase: DayPhase) -> UIImage {
        let colors: [UIColor]
        switch (type, phase) {
        // 灯台と海
        case (.lighthouse, .morning): colors = [UIColor(red: 0.60, green: 0.75, blue: 0.90, alpha: 1), UIColor(red: 0.85, green: 0.70, blue: 0.50, alpha: 1)]
        case (.lighthouse, .daytime): colors = [UIColor(red: 0.30, green: 0.60, blue: 0.85, alpha: 1), UIColor(red: 0.15, green: 0.40, blue: 0.70, alpha: 1)]
        case (.lighthouse, .evening): colors = [UIColor(red: 0.85, green: 0.40, blue: 0.30, alpha: 1), UIColor(red: 0.20, green: 0.15, blue: 0.35, alpha: 1)]
        case (.lighthouse, .night):   colors = [UIColor(red: 0.05, green: 0.08, blue: 0.20, alpha: 1), UIColor(red: 0.10, green: 0.15, blue: 0.35, alpha: 1)]
        // 風車と丘
        case (.windmillHill, .night): colors = [UIColor(red: 0.02, green: 0.02, blue: 0.10, alpha: 1), UIColor(red: 0.08, green: 0.06, blue: 0.20, alpha: 1)]
        case (.windmillHill, _):      colors = [UIColor(red: 0.40, green: 0.60, blue: 0.90, alpha: 1), UIColor(red: 0.20, green: 0.35, blue: 0.70, alpha: 1)]
        // 木漏れ日
        case (.sunlitLeaves, _):      colors = [UIColor(red: 0.10, green: 0.30, blue: 0.15, alpha: 1), UIColor(red: 0.05, green: 0.15, blue: 0.10, alpha: 1)]
        // 桜と水鏡
        case (.cherryMirror, _):      colors = [UIColor(red: 0.90, green: 0.70, blue: 0.75, alpha: 1), UIColor(red: 0.60, green: 0.35, blue: 0.50, alpha: 1)]
        // 一本道
        case (.lonePath, _):          colors = [UIColor(red: 0.85, green: 0.70, blue: 0.45, alpha: 1), UIColor(red: 0.50, green: 0.30, blue: 0.15, alpha: 1)]
        // 坂道（仮色。画像差し替え後に調整推奨）
        case (.slope, .night):        colors = [UIColor(red: 0.20, green: 0.22, blue: 0.35, alpha: 1), UIColor(red: 0.10, green: 0.12, blue: 0.22, alpha: 1)]
        case (.slope, _):             colors = [UIColor(red: 0.70, green: 0.75, blue: 0.65, alpha: 1), UIColor(red: 0.45, green: 0.50, blue: 0.40, alpha: 1)]
        // 水平線（旧「鳥居」）
        case (.horizon, .night):      colors = [UIColor(red: 0.08, green: 0.08, blue: 0.15, alpha: 1), UIColor(red: 0.15, green: 0.12, blue: 0.25, alpha: 1)]
        case (.horizon, _):           colors = [UIColor(red: 0.50, green: 0.55, blue: 0.65, alpha: 1), UIColor(red: 0.30, green: 0.32, blue: 0.40, alpha: 1)]
        // 雪と街灯
        case (.snowLamp, _):          colors = [UIColor(red: 0.75, green: 0.82, blue: 0.90, alpha: 1), UIColor(red: 0.40, green: 0.50, blue: 0.65, alpha: 1)]
        // カフェ
        case (.cafe, _):              colors = [UIColor(red: 0.55, green: 0.75, blue: 0.85, alpha: 1), UIColor(red: 0.30, green: 0.50, blue: 0.65, alpha: 1)]
        // ベランダ
        case (.balcony, .night):      colors = [UIColor(red: 0.05, green: 0.05, blue: 0.12, alpha: 1), UIColor(red: 0.12, green: 0.10, blue: 0.22, alpha: 1)]
        case (.balcony, _):           colors = [UIColor(red: 0.40, green: 0.42, blue: 0.50, alpha: 1), UIColor(red: 0.20, green: 0.22, blue: 0.30, alpha: 1)]
        default: colors = [UIColor(red: 0.10, green: 0.15, blue: 0.30, alpha: 1), UIColor(red: 0.05, green: 0.08, blue: 0.20, alpha: 1)]
        }

        let size = CGSize(width: 1024, height: 1024)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            let locs: [CGFloat] = [0, 1]
            if let gradient = CGGradient(colorsSpace: space, colors: colors.map(\.cgColor) as CFArray, locations: locs) {
                cg.drawLinearGradient(gradient,
                                      start: CGPoint(x: 0, y: 0),
                                      end: CGPoint(x: size.width, y: size.height),
                                      options: [])
            } else {
                cg.setFillColor(colors[0].cgColor)
                cg.fill(CGRect(origin: .zero, size: size))
            }
        }
    }

    private func addBubble(with message: String, tags: [String] = [], isPrivate: Bool = false) {
        // 投稿時のHapticフィードバック
        HapticManager.medium()

        let size: CGFloat = .random(in: effectiveBubbleSizeRange)
        let pos = makePosition(size: size)

        var pending = createBubble(position: pos, size: size, message: message, isMine: true, tags: tags)
        pending.isPrivate = isPrivate
        myBubbles.insert(pending, at: 0) // 先にUIへ反映
        persistMyBubblesCache()

        FirestoreService.addBubble(pending) { result in
            switch result {
            case .success(let docId):
                // 成功時のHapticフィードバック
                HapticManager.success()
                AnalyticsService.postSubmitted(length: message.count)
                if let idx = myBubbles.firstIndex(where: { $0.id == pending.id }) {
                    myBubbles[idx].docId = docId
                    myBubbles[idx].isPrivate = isPrivate
                }
                persistMyBubblesCache()
                TagStore.shared.setTags(tags, for: docId)

                myRecentMessages.insert((message: message, timestamp: Date()), at: 0)
                if myRecentMessages.count > 3 { myRecentMessages = Array(myRecentMessages.prefix(3)) }
                myMessageRotationIndex = 0

                // ★ タイムライン上の自分バブルを再配置（投稿後に位置も変える）
                if let idx = self.bubbles.firstIndex(where: \.isMine) {
                    let relocated = self.relocateMyBubble(self.bubbles[idx], message: message, docId: docId, timestamp: Date())
                    self.bubbles[idx] = relocated
                    self.persistentMyBubble = relocated
                } else {
                    self.addMyBubbleToArray(message: message, docId: docId, timestamp: Date())
                }
                // ★ 反映順を統一: 画面内バブル更新後にウィジェットへ同期
                self.updateWidgetData()

                // つぶやきカウンターをインクリメント
                postCount += 1

                // 5回のつぶやきごとにインタースティシャル広告を表示
                if !premiumStatus.isPremium, postCount % 5 == 0 {
                    // 少し遅延させて広告を表示（UX向上）
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        Task { @MainActor in
                            interstitialAdManager.showAd()
                        }
                    }
                }

            case .failure(let error):
                // 失敗時のHapticフィードバック
                HapticManager.error()
                print("save error:", error)
                AnalyticsService.recordNonFatal(error, context: [
                    "where": "addBubble",
                    "messageLen": message.count
                ])
                if let idx = myBubbles.firstIndex(where: { $0.id == pending.id }) {
                    withAnimation { myBubbles.remove(at: idx) }
                }
                persistMyBubblesCache()
                // ユーザーにも失敗を伝える（ネットワーク断時に無音で消えるのを防ぐ）
                showPostFailureAlert = true
            }
        }
    }

    private func deleteMyBubble(_ bubble: Bubble) {
        if let id = bubble.docId {
            FirestoreService.delete(docId: id) { result in
                DispatchQueue.main.async {
                    switch result {
                    case .success:
                        withAnimation { myBubbles.removeAll { $0.docId == id } }
                        persistMyBubblesCache()
                        refreshMyTimelineBubble()
                    case .failure(let err):
                        print("delete error:", err)
                        AnalyticsService.recordNonFatal(err, context: [
                            "where": "deleteMyBubble",
                            "docId": id
                        ])
                        // 権限不足など Firestore 側で削除できない場合は
                        // ローカル非表示にフォールバックして UI からだけ消す。
                        let nsErr = err as NSError
                        let isPermission = nsErr.domain == "FIRFirestoreErrorDomain"
                            && nsErr.code == 7  // PermissionDenied
                        if isPermission {
                            LocallyHiddenBubblesManager.hide(docId: id)
                            withAnimation { myBubbles.removeAll { $0.docId == id } }
                            persistMyBubblesCache()
                            refreshMyTimelineBubble()
                        }
                    }
                }
            }
        } else {
            withAnimation { myBubbles.removeAll { $0.id == bubble.id } }
            persistMyBubblesCache()
            refreshMyTimelineBubble()
        }
    }

    /// 削除後に自分バブル（タイムライン表示 + ローテーション）を再構築
    private func refreshMyTimelineBubble() {
        let recent = myBubbles.prefix(3).map { (message: $0.message, timestamp: $0.timestamp) }
        myRecentMessages = Array(recent)
        myMessageRotationIndex = 0

        if myBubbles.isEmpty {
            // 投稿が0件になったらバブルを消す
            withAnimation { bubbles.removeAll(where: \.isMine) }
            persistentMyBubble = nil
        } else if let idx = bubbles.firstIndex(where: \.isMine) {
            // 最新の内容に更新（位置は維持）
            bubbles[idx].message = myBubbles[0].message
            bubbles[idx].docId = myBubbles[0].docId
            bubbles[idx].tags = myBubbles[0].tags
            bubbles[idx].isPrivate = myBubbles[0].isPrivate
            persistentMyBubble = bubbles[idx]
        } else {
            addMyBubbleToArray()
        }
    }

    private func updateAllBubbleShapes() {
        let isStar = (shapeType == .star)
        for i in bubbles.indices { bubbles[i].isStar = isStar }
    }

    private func updateBubbles() {
        for i in bubbles.indices {
            var b = bubbles[i]
            b.wobblePhase += 0.038
            b.scaleX = 1.0 + 0.03 * CGFloat(sin(b.wobblePhase * 2))
            b.scaleY = 1.0 + 0.03 * CGFloat(cos(b.wobblePhase * 2))
            if b.isStar || shapeType == .snowflake {
                b.rotation += .degrees(b.rotationSpeed)
            }
            let wobbleX = sin(b.wobblePhase) * 4.0
            let wobbleY = cos(b.wobblePhase * 1.5) * 3.0
            b.position = CGPoint(x: b.basePosition.x + wobbleX, y: b.basePosition.y + wobbleY)
            bubbles[i] = b
        }
        // ★ 自分バブルも bubbles 配列内に統合済み — 上のループで同一処理される
    }

    private func updateMiniBubbles() {
        // ★ タイマー間隔 3.3倍に合わせてステップも調整
        for i in miniBubbles.indices {
            miniBubbles[i].position.x += miniBubbles[i].velocity.dx * 6.6
            miniBubbles[i].position.y += miniBubbles[i].velocity.dy * 6.6
            miniBubbles[i].opacity -= 0.099
            miniBubbles[i].rotation += .degrees(miniBubbles[i].rotationSpeed * 3.3)
        }
        miniBubbles.removeAll { $0.opacity <= 0 }
    }

    /// タップ時バネ演出 → 戻ったらオーバーレイ表示
    private func tapBubbleWithBounce(_ bubble: Bubble) {
        guard !bubbleTapLock else { return }
        bubbleTapLock = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if !showOverlay {
                bubbleTapLock = false
            }
        }
        selectedBubble = bubble
        tappedBubbleScale = 1.0
        // ギュッと縮む
        withAnimation(.easeIn(duration: 0.08)) {
            tappedBubbleScale = 0.93
        }
        // バネで戻る（つぶやき表示と同時）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) {
                tappedBubbleScale = 1.0
            }
            explodeBubble(bubble)
        }
    }

    private func playBubblePopEffect(for bubble: Bubble) {
        explodingBubbleIDs.insert(bubble.id)
        SFXManager.shared.playPop()

        let center = bubble.position
        for _ in 0..<UIConst.miniCount {
            let velocity = randomVelocity(speedRange: 1.0...2.5)
            miniBubbles.append(MiniBubble(
                position: center,
                size: .random(in: UIConst.miniSizeRange),
                opacity: 1.0,
                velocity: velocity,
                isStar: bubble.isStar,
                rotation: .degrees(Double.random(in: 0..<360)),
                rotationSpeed: Double.random(in: -3...3),
                miniColor: bubble.bubbleColorType
            ))
        }
    }

    private func explodeBubble(_ bubble: Bubble) {
        playBubblePopEffect(for: bubble)
        openBubbleOverlay(bubble)
    }

    private func openBubbleOverlay(_ bubble: Bubble) {
        if bubble.isMine {
            openMyBubbleOverlay(bubble)
            return
        }

        AnalyticsService.bubbleOpened(isMine: false)
        if let id = bubble.docId {
            lastPoppedDocId = id
            // 既読として記録（次回以降の表示優先度を下げるため）
            SeenBubblesManager.markSeen(docId: id)
        }
        selectedBubble = bubble

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            showOverlay = true
        }
        LocalAnalyticsCounters.incrementBubblePop()
    }

    /// 自分のバブルタップ：そのままオーバーレイ表示
    private func openMyBubbleOverlay(_ bubble: Bubble) {
        AnalyticsService.bubbleOpened(isMine: true)
        selectedBubble = bubble
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            showOverlay = true
        }
    }

    /// 自分バブルを「他バブルと重ならず、かつ見た目が必ず変わる」ように再配置
    private func relocateMyBubble(_ bubble: Bubble, message: String, docId: String?, timestamp: Date) -> Bubble {
        let others = bubbles.filter { $0.id != bubble.id }
        let oldPos = bubble.basePosition
        // 「動いた感」を出すため、前回位置から画面幅の 40% 以上離れた位置を優先採用する。
        // 見つからなければ距離要件を緩和してリトライ。
        let minMoveDistance = max(viewSize.width * 0.40, 120)

        func makeCandidate(requireFarFrom oldPos: CGPoint?, minDist: CGFloat) -> Bubble? {
            for _ in 0..<30 {
                let size = CGFloat.random(in: effectiveBubbleSizeRange)
                let pos = makePosition(size: size)
                if let oldPos {
                    let dist = hypot(pos.x - oldPos.x, pos.y - oldPos.y)
                    if dist < minDist { continue }
                }
                var candidate = createBubble(position: pos, size: size, message: message, isMine: true)
                candidate.docId = docId
                candidate.timestamp = timestamp
                candidate.tailLeft = Bool.random()
                candidate.bubbleColorType = BubbleColor.randomFrom(selectedBubbleColors)
                if let placed = placeWithoutOverlap(candidate, against: others) {
                    return placed
                }
            }
            return nil
        }

        // 1st: 離れた位置を要求
        if let placed = makeCandidate(requireFarFrom: oldPos, minDist: minMoveDistance) {
            return placed
        }
        // 2nd: 距離要件を撤廃して再挑戦
        if let placed = makeCandidate(requireFarFrom: nil, minDist: 0) {
            return placed
        }

        // フォールバック: 重なり無視で位置だけ別ランダムに
        let size = CGFloat.random(in: effectiveBubbleSizeRange)
        let pos = makePosition(size: size)
        var fallback = createBubble(position: pos, size: size, message: message, isMine: true)
        fallback.docId = docId
        fallback.timestamp = timestamp
        fallback.tailLeft = Bool.random()
        fallback.bubbleColorType = BubbleColor.randomFrom(selectedBubbleColors)
        return placeWithoutOverlap(fallback, against: others) ?? fallback
    }

    /// ★ 他人バブルをマージし、全バブルをランダム配置
    private func mergeOtherBubbles(_ fetched: [Bubble]) {
        // 自分バブルを保持
        let myBub = bubbles.filter(\.isMine)
        if let mine = myBub.first { persistentMyBubble = mine }

        // 全バブル（自分＋他人）をランダムな位置に1つずつ配置
        var merged: [Bubble] = []

        // まず自分バブルを配置
        for mine in myBub {
            var b = mine
            let size = CGFloat.random(in: effectiveBubbleSizeRange)
            let pos = makePosition(size: size)
            b.size = size
            b.basePosition = pos
            b.position = pos
            if let placed = placeWithoutOverlap(b, against: merged) {
                merged.append(placed)
            } else {
                merged.append(b)
            }
        }
        if merged.isEmpty, let fallbackMine = persistentMyBubble {
            var b = fallbackMine
            let pos = makePosition(size: b.size)
            b.basePosition = pos
            b.position = pos
            merged.append(placeWithoutOverlap(b, against: merged) ?? b)
        }

        // 他人バブルもランダムな位置に配置（Firestoreの位置を使わない）
        for original in fetched {
            var b = original
            let size = CGFloat.random(in: effectiveBubbleSizeRange)
            let pos = makePosition(size: size)
            b.size = size
            b.basePosition = pos
            b.position = pos
            if let placed = placeWithoutOverlap(b, against: merged) {
                merged.append(placed)
            }
        }

        bubbles = merged
        // まれに自分バブルが欠落した場合の保険
        if !myBubbles.isEmpty && !bubbles.contains(where: \.isMine) {
            addMyBubbleToArray()
            if !bubbles.contains(where: \.isMine), let fallbackMine = persistentMyBubble {
                bubbles.append(fallbackMine)
            }
        }
        if let mine = bubbles.first(where: \.isMine) {
            persistentMyBubble = mine
        }
        refillToMaxVisibleIfNeeded()
        initialBubblesLoaded = true
        if bubbles.contains(where: \.isMine) {
            bubblesReady = true
        }
    }

    private func refillToMaxVisibleIfNeeded() {
        refillChained(remaining: max(0, maxBubbleCount - visibleBubbles.count))
    }

    /// 1件ずつ順番にバブルを補充（前の補充完了後に次を開始し、重なりを防ぐ）
    private func refillChained(remaining: Int) {
        guard remaining > 0 else { return }
        fillOneFromRecentOthers { _ in
            self.refillChained(remaining: remaining - 1)
        }
    }

    /// ★ 自分のバブルを bubbles 配列に追加（他人バブルと完全に同じ配置ロジック）
    /// - message / docId を指定すればその内容で表示（タップ後のランダム再出現用）
    /// - 省略すると最新の投稿メッセージを使用（初回配置・新規投稿時）
    /// - 既に bubbles 内に isMine==true があればメッセージだけ更新
    private func addMyBubbleToArray(
        message overrideMessage: String? = nil,
        docId overrideDocId: String? = nil,
        timestamp overrideTimestamp: Date? = nil
    ) {
        guard !myBubbles.isEmpty else { return }
        let message = overrideMessage ?? myRecentMessages.first?.message ?? myBubbles.first?.message ?? ""
        let docId = overrideDocId ?? myBubbles.first?.docId
        let timestamp: Date = {
            if let overrideTimestamp { return overrideTimestamp }
            if let docId, let matched = myBubbles.first(where: { $0.docId == docId }) {
                return matched.timestamp
            }
            if let latest = myRecentMessages.first {
                return latest.timestamp
            }
            return myBubbles.first?.timestamp ?? Date()
        }()

        // 既に配列内にいる場合はメッセージだけ更新
        if let idx = bubbles.firstIndex(where: \.isMine) {
            bubbles[idx].message = message
            bubbles[idx].docId = docId
            bubbles[idx].timestamp = timestamp
            persistentMyBubble = bubbles[idx]
            return
        }

        // 他人バブルと同じ配置ロジック
        let tryCount = 28
        for _ in 0..<tryCount {
            let size: CGFloat = .random(in: effectiveBubbleSizeRange)
            let pos = makePosition(size: size)
            var b = createBubble(position: pos, size: size, message: message, isMine: true)
            b.docId = docId
            b.timestamp = timestamp
            guard let placed = placeWithoutOverlap(b, against: bubbles) else { continue }
            bubbles.append(placed)
            persistentMyBubble = placed
            return
        }

        // 消失防止フォールバック（位置は最後の有効状態を再利用、重なりチェック付き）
        if var fallback = persistentMyBubble {
            fallback.message = message
            fallback.docId = docId
            fallback.timestamp = timestamp
            fallback.isMine = true
            if let placed = placeWithoutOverlap(fallback, against: bubbles) {
                bubbles.append(placed)
                persistentMyBubble = placed
            } else {
                bubbles.append(fallback)
                persistentMyBubble = fallback
            }
            return
        }

        // 最後の保険：最低限表示だけ維持（重なりチェック付き）
        let size: CGFloat = .random(in: effectiveBubbleSizeRange)
        let pos = makePosition(size: size)
        var b = createBubble(position: pos, size: size, message: message, isMine: true)
        b.docId = docId
        b.timestamp = timestamp
        if let placed = placeWithoutOverlap(b, against: bubbles) {
            bubbles.append(placed)
            persistentMyBubble = placed
        } else {
            bubbles.append(b)
            persistentMyBubble = b
        }
    }

    /// doc から「表示用バブル」を作る：位置/サイズは毎回再計算
    private func makeDisplayBubble(from doc: QueryDocumentSnapshot,
                                   excluding current: [Bubble]) -> Bubble? {
        let data = doc.data()
        guard
            let message = data["message"] as? String,
            let ts = data["timestamp"] as? Timestamp
        else { return nil }

        let tryCount = 28
        // 前回配置と近い位置が選ばれた場合の予備（位置違いが見つからなくても最後は返す）
        var fallbackPlaced: Bubble? = nil

        for _ in 0..<tryCount {
            let size = CGFloat.random(in: effectiveBubbleSizeRange)
            let pos  = makePosition(size: size)

            var b = createBubble(position: pos, size: size, message: message, isMine: false)
            b.timestamp = ts.dateValue()
            b.docId = doc.documentID
            guard let placed = placeWithoutOverlap(b, against: current) else { continue }
            b = placed

            // 前回の配置と近ければ別候補を試す（ただし見つからなくても諦めない）
            if let last = lastLayoutByDocId[b.docId ?? ""] {
                let dist = hypot(last.pos.x - b.basePosition.x, last.pos.y - b.basePosition.y)
                let sizeDiff = abs(last.size - b.size)
                let minDist: CGFloat = max(24, b.size * 0.35)
                let minSize: CGFloat = 10
                if dist < minDist || sizeDiff < minSize {
                    if fallbackPlaced == nil { fallbackPlaced = b }
                    continue
                }
            }

            lastLayoutByDocId[b.docId ?? ""] = (b.basePosition, b.size)
            return b
        }

        // 28 回試しても前回と十分離れた位置が見つからなかった場合も、
        // placeWithoutOverlap は通った位置は採用する。ここで nil を返すと
        // 呼び出し側 (candidateBubble → fillOneFromRecentOthers) で候補扱いから
        // 外れ、タイムラインが「popした bubble を復元」するループに入ってしまうため。
        if let b = fallbackPlaced {
            lastLayoutByDocId[b.docId ?? ""] = (b.basePosition, b.size)
            return b
        }
        return nil
    }

    private func fillOneFromRecentOthers(onAdded: ((Bubble?) -> Void)? = nil) {
        let mineCount = bubbles.filter(\.isMine).count
        let othersSlot = max(maxBubbleCount - mineCount, 0)
        let currentOthersCount = bubbles.filter { !$0.isMine }.count
        guard currentOthersCount < othersSlot else {
            onAdded?(nil)
            return
        }

        var excluding = Set(bubbles.compactMap { $0.docId })
        if let last = lastPoppedDocId {
            excluding.insert(last)
        }

        // Listener が保持しているプール（最新 100 件）から 1 件選ぶ。
        // 未読優先 × timestamp 降順で並んでいるため、条件に合う最初の 1 件を採用。
        let sortedPool = prioritizedDocsByPreferredLanguage(otherBubblesPool)
        for doc in sortedPool {
            guard let b = candidateBubble(from: doc, current: bubbles, excluding: excluding) else { continue }
            if profanityFilterEnabled && containsBannedWord(in: b.message) { continue }

            excluding.insert(doc.documentID)
            DispatchQueue.main.async {
                self.startBubbleFadeIn(for: b.id)
                self.bubbles.append(b)
                onAdded?(b)
            }
            return
        }

        // プールから選べなかった = 表示可能なバブルが現在存在しない。
        onAdded?(nil)
    }

    private func fetchOneRecentOtherBubble(
        excludingDocIds: Set<String>,
        completion: @escaping (Bubble?) -> Void
    ) {
        let q = recentOtherPostsQuery()
        q.getDocuments { snapshot, error in
            guard error == nil, let docs = snapshot?.documents, !docs.isEmpty else {
                completion(nil); return
            }

            for doc in prioritizedDocsByPreferredLanguage(docs) {
                let data = doc.data()
                let uid = (data["userId"] as? String) ?? ""
                if uid == UserManager.shared.userId { continue }
                if excludingDocIds.contains(doc.documentID) { continue }

                guard let b = mapDocToBubble(doc, isMine: false) else { continue }

                if let placed = placeWithoutOverlap(b, against: bubbles) {
                    completion(placed)
                    return
                }
                continue
            }
            completion(nil)
        }
    }

    /// 重なりを避けるため、黄金角スパイラルで周辺を探索して配置を見つける
    /// ★ current に自分バブルも含まれるので、myTimelineBubble 個別チェック不要
    private func nudgeIfOverlapping(_ b: Bubble, against current: [Bubble]) -> Bubble? {
        var cand = b
        let attempts = 36
        let baseStep: CGFloat = max(8, b.size * 0.1)
        let golden = CGFloat.pi * (3 - sqrt(5))

        let radius = b.size * 0.5
        let minX = UIConst.sidePadding + radius
        let maxX = max(minX, (viewSize.width - UIConst.sidePadding - radius))

        // 1st: 通常探索
        for i in 0..<attempts {
            let r = baseStep * sqrt(CGFloat(i + 1))
            let theta = golden * CGFloat(i)
            var px = b.basePosition.x + cos(theta) * r
            var py = b.basePosition.y + sin(theta) * r
            px = min(max(px, minX), maxX)
            py = clampYToTopTwoThirds(py, size: b.size)

            let ok = !current.contains { other in
                let d = hypot(px - other.basePosition.x, py - other.basePosition.y)
                return d < ((other.size + b.size) / 2 + effectiveOverlapGap)
            }
            if ok {
                cand.basePosition = CGPoint(x: px, y: py)
                cand.position     = cand.basePosition
                return cand
            }
        }

        // 2nd: 探索半径を広げて同条件で追加探索
        for i in attempts..<(attempts * 3) {
            let r = baseStep * sqrt(CGFloat(i + 1))
            let theta = golden * CGFloat(i)
            var px = b.basePosition.x + cos(theta) * r
            var py = b.basePosition.y + sin(theta) * r
            px = min(max(px, minX), maxX)
            py = clampYToTopTwoThirds(py, size: b.size)

            let ok = !current.contains { other in
                let d = hypot(px - other.basePosition.x, py - other.basePosition.y)
                return d < ((other.size + b.size) / 2 + effectiveOverlapGap)
            }
            if ok {
                cand.basePosition = CGPoint(x: px, y: py)
                cand.position     = cand.basePosition
                return cand
            }
        }

        return nil
    }
}
private extension BubbleSNSView.DayPhase {
    var assetSuffix: String {
        switch self {
        case .morning: return "morning" // 例: 森_morning
        case .daytime: return "day"     // 例: 森_day
        case .evening: return "evening" // 例: 森_evening
        case .night:   return "night"   // 例: 森_night
        }
    }
}
extension Notification.Name {
    static let diaryPurged = Notification.Name("diaryPurged")
    static let widgetSetBackground = Notification.Name("widgetSetBackground")
    static let bubbleTagRemoved = Notification.Name("bubbleTagRemoved")
}

// MARK: - Utils

// 10件ずつに割る
extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var res: [[Element]] = []
        var i = 0
        while i < count {
            let j = Swift.min(i + size, count)
            res.append(Array(self[i..<j]))
            i = j
        }
        return res
    }
}

extension Query {
    func getAllCombine(_ completion: @escaping ([QueryDocumentSnapshot]) -> Void) {
        self.getDocuments { snap, _ in
            completion(snap?.documents ?? [])
        }
    }
}

// MARK: - Color Extension
extension Color {
    static var random: Color {
        Color(red: Double.random(in: 0...1),
              green: Double.random(in: 0...1),
              blue: Double.random(in: 0...1))
    }
}

// MARK: - 型チェック分割用 ViewModifiers
// body が巨大すぎるとコンパイラが型推論できないため、onChange チェーンを ViewModifier に抽出

/// 値型プロパティの永続化ハンドラ（messageSpeed / bgmVolume / sfxVolume / messageTone）
private struct ValueChangeHandlers: ViewModifier {
    let onMessageSpeed: (MessageSpeed) -> Void
    let onBgmVolume: (Float) -> Void
    let onSfxVolume: (Float) -> Void
    let onMessageTone: (MessageTone) -> Void
    let messageSpeed: MessageSpeed
    let bgmVolume: Float
    let sfxVolume: Float
    let messageTone: MessageTone

    func body(content: Content) -> some View {
        content
            .onChange(of: messageSpeed) { _, v in onMessageSpeed(v) }
            .onChange(of: bgmVolume)    { _, v in onBgmVolume(v) }
            .onChange(of: sfxVolume)    { _, v in onSfxVolume(v) }
            .onChange(of: messageTone)  { _, v in onMessageTone(v) }
    }
}

/// 状態変化ハンドラ（shapeType / isRandomBackground / peek / settings / bubblesReady / colors / maxBubbleCount）
private struct StateChangeHandlers2: ViewModifier {
    let onShapeType: () -> Void
    let onRandomBg: () -> Void
    let onPeekOrMenu: () -> Void
    let onSettingsClosed: () -> Void
    let onBubblesReady: () -> Void
    let onColors: () -> Void
    let onMaxBubble: () -> Void

    let shapeType: ShapeType
    let isRandomBackground: Bool
    let bubblePeekEnabled: Bool
    let showMenu: Bool
    let showSettings: Bool
    let showInput: Bool
    let showOverlay: Bool
    let showDiaryOverlay: Bool
    let bubblesReady: Bool
    let selectedBubbleColors: [BubbleColor]
    let maxBubbleCount: Int

    func body(content: Content) -> some View {
        content
            .onChange(of: shapeType) { _ in onShapeType() }
            .onChange(of: isRandomBackground) { _ in onRandomBg() }
            .onChange(of: bubblePeekEnabled) { _ in onPeekOrMenu() }
            .onChange(of: showMenu) { _ in onPeekOrMenu() }
            .onChange(of: showSettings) { _ in
                if !showSettings { onSettingsClosed() } else { onPeekOrMenu() }
            }
            .onChange(of: showInput) { _ in onPeekOrMenu() }
            .onChange(of: showOverlay) { _ in onPeekOrMenu() }
            .onChange(of: showDiaryOverlay) { _ in onPeekOrMenu() }
            .onChange(of: bubblesReady) { _ in if bubblesReady { onBubblesReady() } }
            .onChange(of: selectedBubbleColors) { _ in onColors() }
            .onChange(of: maxBubbleCount) { _, _ in onMaxBubble() }
    }
}

/// メニュー項目のトランジション: 消える時はフェードのみ、出る時はスライドイン
struct ChromeItemTransition: ViewModifier {
    let hidden: Bool
    let showDelay: Double
    @State private var slideOffset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .opacity(hidden ? 0 : 1)
            .animation(.easeInOut(duration: 0.3), value: hidden)
            .offset(x: slideOffset)
            .onChange(of: hidden) { _, newHidden in
                if newHidden {
                    // 消える: 位置はそのまま、フェード完了後に退避
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        slideOffset = UIScreen.main.bounds.width
                    }
                } else {
                    // 出現: 画面外からスライドイン
                    slideOffset = UIScreen.main.bounds.width
                    withAnimation(.easeOut(duration: 0.55).delay(showDelay)) {
                        slideOffset = 0
                    }
                }
            }
            .onAppear {
                slideOffset = hidden ? UIScreen.main.bounds.width : 0
            }
    }
}

struct MonochromeCircleButton2: View {
    enum BookmarkStyle {
        case softRounded
        case notched
        case square
        case scalloped
    }

    enum UnderlineStyle {
        case lift
        case calm
        case drift
        case steady
    }

    let systemName: String
    let size: CGFloat
    var warmPulse: Bool = false
    var label: String? = nil
    var bookmarkStyle: BookmarkStyle = .softRounded
    var showsUnderline: Bool = false
    var showsMist: Bool = false
    var mistColor: Color = .white
    var isPrimary: Bool = false
    var underlineStyle: UnderlineStyle = .calm
    var contentWidth: CGFloat = 98
    let action: () -> Void
    @State private var pulseOn = false

    var body: some View {
        Button {
            SFXManager.shared.playMenuClick()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    ZStack {
                        if warmPulse {
                            Circle()
                                .fill(
                                    RadialGradient(
                                        colors: [
                                            Color.white.opacity(pulseOn ? 0.22 : 0.10),
                                            Color.white.opacity(0.0)
                                        ],
                                        center: .center,
                                        startRadius: 2,
                                        endRadius: size * 1.45
                                    )
                                )
                                .frame(width: size * 2.2, height: size * 2.2)
                                .blur(radius: pulseOn ? 3.0 : 1.6)
                        }

                        Image(systemName: systemName)
                            .font(.system(size: size, weight: .regular))
                            .foregroundStyle(showsMist ? mistColor : .white)
                            .shadow(color: .black.opacity(0.48), radius: 6, x: 0, y: 1)
                            .shadow(color: .black.opacity(0.22), radius: 14, x: 0, y: 1)
                    }
                    .frame(width: size * 1.9, height: size * 1.9)

                    if let label {
                        Text(label)
                            .font(.custom("ZenMaruGothic-Regular", size: 11))
                            .fontWeight(.bold)
                            .foregroundStyle(showsMist ? mistColor : .white)
                            .tracking(0.25)
                            .lineLimit(1)
                            .fixedSize()
                            .shadow(color: .black.opacity(0.56), radius: 5, x: 0, y: 1)
                            .shadow(color: .black.opacity(0.24), radius: 12, x: 0, y: 1)
                    }

                    Spacer(minLength: 0)
                }
                .frame(width: contentWidth, alignment: .leading)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: (showsMist ? mistColor : .white).opacity(0.92), location: 0.0),
                                    .init(color: (showsMist ? mistColor : .white).opacity(0.18), location: 0.32),
                                    .init(color: (showsMist ? mistColor : .white).opacity(0.12), location: 1.0),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 106, height: 4.6)
                        .blur(radius: 3.6)

                    Capsule()
                        .fill(
                            LinearGradient(
                                stops: [
                                    .init(color: (showsMist ? mistColor : .white).opacity(1.0), location: 0.0),
                                    .init(color: (showsMist ? mistColor : .white).opacity(0.74), location: 0.16),
                                    .init(color: (showsMist ? mistColor : .white).opacity(0.34), location: 0.48),
                                    .init(color: (showsMist ? mistColor : .white).opacity(0.50), location: 1.0),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: 106, height: 1.7)

                    Circle()
                        .fill((showsMist ? mistColor : .white).opacity(0.85))
                        .frame(width: 4.2, height: 4.2)
                        .blur(radius: 1.4)
                        .offset(x: -1, y: 0)

                    HStack(spacing: 4) {
                        Capsule()
                            .fill((showsMist ? mistColor : .white).opacity(0.50))
                            .frame(width: 4.6, height: 2.4)
                        Circle()
                            .fill((showsMist ? mistColor : .white).opacity(0.34))
                            .frame(width: 2.0, height: 2.0)
                        Circle()
                            .fill((showsMist ? mistColor : .white).opacity(0.20))
                            .frame(width: 1.6, height: 1.6)
                    }
                    .shadow(color: (showsMist ? mistColor : .white).opacity(0.12), radius: 2.0, x: 0, y: 0)
                    .offset(x: 111, y: 0.0)
                }
                .frame(width: 106, height: 6, alignment: .leading)
            }
            .frame(width: contentWidth, alignment: .leading)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear {
            if warmPulse {
                pulseOn = false
                withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                    pulseOn = true
                }
            }
        }
        .onDisappear {
            pulseOn = false
        }
    }

}

struct VisualEffectBlur: UIViewRepresentable {
    var blurStyle: UIBlurEffect.Style
    func makeUIView(context: Context) -> UIVisualEffectView {
        UIVisualEffectView(effect: UIBlurEffect(style: blurStyle))
    }
    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {}
}

/// 色味を残したままぼかすだけのブラー（グレー膜なし）
/// くもりガラス：ブラーは残しつつティント膜を薄くして背景色を透かす
struct FrostedGlassBlur: UIViewRepresentable {
    var tintAlpha: CGFloat = 0.12

    func makeUIView(context: Context) -> UIVisualEffectView {
        let blur = UIBlurEffect(style: .systemUltraThinMaterialDark)
        let v = UIVisualEffectView(effect: blur)
        stripTint(v)
        return v
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {
        stripTint(uiView)
    }

    private func stripTint(_ v: UIVisualEffectView) {
        DispatchQueue.main.async {
            // UIVisualEffectView のサブビュー構造:
            //   [0] _UIVisualEffectBackdropView  ← ブラー本体（残す）
            //   [1] _UIVisualEffectSubview        ← ティント膜（薄くする）
            for (i, sub) in v.subviews.enumerated() {
                if i >= 1 { // ティント膜以降を薄く
                    sub.alpha = tintAlpha
                }
            }
        }
    }
}

private extension UserDefaults {
    func enumValue<T: RawRepresentable>(forKey key: String, default defaultValue: T) -> T where T.RawValue == String {
        if let raw = string(forKey: key), let v = T(rawValue: raw) { return v }
        return defaultValue
    }
    func setEnum<T: RawRepresentable>(_ value: T, forKey key: String) where T.RawValue == String {
        set(value.rawValue, forKey: key)
    }
}

final class UserManager {
    static let shared = UserManager()

    private let localKey = "bubble_user_id"
    private var localUUID: String
    private(set) var authUID: String?

    private init() {
        if let saved = UserDefaults.standard.string(forKey: localKey) {
            self.localUUID = saved
        } else {
            let new = UUID().uuidString
            UserDefaults.standard.set(new, forKey: localKey)
            self.localUUID = new
        }
    }

    func setAuthUID(_ uid: String) {
        self.authUID = uid
        AnalyticsService.setUserID(userId)
        AnalyticsService.setAuthState("signed_in")
        syncPurchasesLogin()
    }
    func clearAuthUID() {
        self.authUID = nil
        AnalyticsService.setUserID(userId)
        AnalyticsService.setAuthState("anonymous")
        syncPurchasesLogin()
    }

    /// RevenueCat に現在の userId（= 認証後は Firebase Auth UID、それ以前は
    /// 端末ローカル UUID）をログインさせる。同じ userId で複数端末に跨る
    /// ユーザーのプレミアム状態を正しく復元させるのに必要。
    private func syncPurchasesLogin() {
        let id = userId
        Purchases.shared.logIn(id) { _, _, error in
            if let error = error {
                AnalyticsService.recordNonFatal(error, context: [
                    "where": "UserManager.syncPurchasesLogin",
                    "userIdLen": id.count
                ])
            }
        }
    }

    /// Firestoreの userId として使うID（認証uidがあればそれを使う）
    var userId: String { authUID ?? localUUID }
    var legacyLocalId: String { localUUID }
}

import FirebaseFirestore
import FirebaseAuth

enum MigrationService {
    static func migrateLocalDataToCurrentUID(completion: @escaping (Result<Void, Error>) -> Void) {
        guard let uid = Auth.auth().currentUser?.uid else { completion(.success(())); return }
        let oldId = UserManager.shared.legacyLocalId
        guard oldId != uid else { completion(.success(())); return }

        let db = Firestore.firestore()

        func migratePosts(_ done: @escaping (Result<Void, Error>) -> Void) {
            let q = db.collection("bubbles").whereField("userId", isEqualTo: oldId).limit(to: 500)
            q.getDocuments { snap, err in
                if let err = err { done(.failure(err)); return }
                guard let docs = snap?.documents, !docs.isEmpty else { done(.success(())); return }
                let batch = db.batch()
                docs.forEach { batch.updateData(["userId": uid], forDocument: $0.reference) }
                batch.commit { err in
                    if let err = err { done(.failure(err)) }
                    else { migratePosts(done) }
                }
            }
        }

        func migrateLikes(_ done: @escaping (Result<Void, Error>) -> Void) {
            let oldCol = db.collection("users").document(oldId).collection("liked_bubbles")
            let newCol = db.collection("users").document(uid).collection("liked_bubbles")
            oldCol.limit(to: 500).getDocuments { snap, err in
                if let err = err { done(.failure(err)); return }
                guard let docs = snap?.documents, !docs.isEmpty else { done(.success(())); return }

                let batch = db.batch()
                for d in docs {
                    batch.setData(d.data(), forDocument: newCol.document(d.documentID))
                    batch.deleteDocument(d.reference)
                }
                batch.commit { err in
                    if let err = err { done(.failure(err)) }
                    else { migrateLikes(done) }
                }
            }
        }

        /// 汎用: users/{oldId}/{subcol} のドキュメントを新 UID 側にコピーしつつ
        /// 旧側を削除する。subcollection の再帰ページングにも対応。
        func migrateSubcollection(_ subcolName: String,
                                  done: @escaping (Result<Void, Error>) -> Void) {
            let oldCol = db.collection("users").document(oldId).collection(subcolName)
            let newCol = db.collection("users").document(uid).collection(subcolName)
            oldCol.limit(to: 500).getDocuments { snap, err in
                if let err = err { done(.failure(err)); return }
                guard let docs = snap?.documents, !docs.isEmpty else { done(.success(())); return }
                let batch = db.batch()
                for d in docs {
                    batch.setData(d.data(), forDocument: newCol.document(d.documentID), merge: true)
                    batch.deleteDocument(d.reference)
                }
                batch.commit { err in
                    if let err = err { done(.failure(err)) }
                    else { migrateSubcollection(subcolName, done: done) }
                }
            }
        }

        migratePosts { res1 in
            switch res1 {
            case .failure(let e): completion(.failure(e))
            case .success:
                migrateLikes { res2 in
                    switch res2 {
                    case .failure(let e): completion(.failure(e))
                    case .success:
                        // タグメタとタグ紐付けも新 UID 側へ移す
                        migrateSubcollection("private_tag_meta") { res3 in
                            switch res3 {
                            case .failure(let e): completion(.failure(e))
                            case .success:
                                migrateSubcollection("private_tag_links") { res4 in
                                    switch res4 {
                                    case .failure(let e): completion(.failure(e))
                                    case .success: completion(.success(()))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - アカウントマージサービス

/// 端末Bで別の Apple ID に既に紐付いている(= credentialAlreadyInUse) ケースで、
/// 端末Bの匿名UID(B_anon)配下のデータを、既存の Apple ID 紐付き UID(A_anon) 側にマージするサービス。
///
/// Firestore rules の `keepUserId()` 制約で userId の更新ができないため、
///   1. B_anon セッションで B_anon データを全読込 → UserDefaults に checkpoint
///   2. B_anon セッションで B_anon データを全削除
///   3. Auth.signIn(with: updatedCredential) で A_anon に切替
///   4. A_anon セッションで payload を userId=A_anon として再作成
///   5. checkpoint クリア
/// というフローで実現する。手順3〜4の途中でクラッシュしても起動時に checkpoint から再開可能。
enum AccountMergeService {
    private static let pendingKey = "pending_account_merge_v1"

    // MARK: - Payload 型

    struct PendingMergePayload: Codable {
        let previousUID: String
        let capturedAt: Date
        let bubbles: [BubbleSnapshot]
        let tagLinks: [TagLinkEntry]
        let likedBubbleIds: [String]
        let tagLibrary: TagLibrarySnapshot?

        /// 引き継ぐべき実データが一切ないか。
        /// 同一端末でサインアウト→再サインインしたケース等で使う。
        var isEmpty: Bool {
            bubbles.isEmpty
                && tagLinks.isEmpty
                && likedBubbleIds.isEmpty
                && (tagLibrary == nil
                    || (tagLibrary!.tags.isEmpty
                        && tagLibrary!.deleted.isEmpty
                        && tagLibrary!.timestamps.isEmpty))
        }
    }

    struct BubbleSnapshot: Codable {
        let docId: String
        let message: String
        let x: Double
        let y: Double
        let size: Double
        let timestamp: Date
        let tags: [String]
        let isPrivate: Bool
    }

    struct TagLinkEntry: Codable {
        let docId: String
        let tags: [String]
    }

    struct TagLibrarySnapshot: Codable {
        let tags: [String]
        let deleted: [String]
        let timestamps: [String: Date]
    }

    // MARK: - Step 1: capture

    /// 現在の UID 配下の Firestore データをすべて読み込んで Payload を作る。
    /// 呼び出し時点のセッションが previousUID 所有者であることが前提。
    static func captureLocalData(
        previousUID: String,
        completion: @escaping (Result<PendingMergePayload, Error>) -> Void
    ) {
        let db = Firestore.firestore()
        var bubbles: [BubbleSnapshot] = []
        var tagLinks: [TagLinkEntry] = []
        var likedIds: [String] = []
        var tagLibrary: TagLibrarySnapshot? = nil

        let group = DispatchGroup()
        var captureError: Error?

        // 1. bubbles
        group.enter()
        db.collection("bubbles")
            .whereField("userId", isEqualTo: previousUID)
            .limit(to: 1000)
            .getDocuments { snap, err in
                defer { group.leave() }
                if let err = err { captureError = err; return }
                for doc in snap?.documents ?? [] {
                    let data = doc.data()
                    let ts = (data["timestamp"] as? Timestamp)?.dateValue() ?? Date()
                    let bub = BubbleSnapshot(
                        docId: doc.documentID,
                        message: (data["message"] as? String) ?? "",
                        x: (data["x"] as? Double) ?? 0,
                        y: (data["y"] as? Double) ?? 0,
                        size: (data["size"] as? Double) ?? 50,
                        timestamp: ts,
                        tags: (data["tags"] as? [String]) ?? [],
                        isPrivate: (data["isPrivate"] as? Bool) ?? false
                    )
                    bubbles.append(bub)
                }
            }

        // 2. private_tag_links
        group.enter()
        db.collection("users").document(previousUID).collection("private_tag_links")
            .limit(to: 1000)
            .getDocuments { snap, err in
                defer { group.leave() }
                if let err = err { captureError = err; return }
                for doc in snap?.documents ?? [] {
                    let tags = (doc.data()["tags"] as? [String]) ?? []
                    tagLinks.append(TagLinkEntry(docId: doc.documentID, tags: tags))
                }
            }

        // 3. tag library
        group.enter()
        db.collection("users").document(previousUID).collection("private_tag_meta")
            .document("library")
            .getDocument { snap, err in
                defer { group.leave() }
                if let err = err { captureError = err; return }
                guard let data = snap?.data() else { return }
                let tags = (data["tags"] as? [String]) ?? []
                let deleted = (data["deleted"] as? [String]) ?? []
                var timestamps: [String: Date] = [:]
                if let raw = data["timestamps"] as? [String: Any] {
                    for (k, v) in raw {
                        if let ts = v as? Timestamp {
                            timestamps[k] = ts.dateValue()
                        }
                    }
                }
                tagLibrary = TagLibrarySnapshot(tags: tags, deleted: deleted, timestamps: timestamps)
            }

        // 4. liked_bubbles
        group.enter()
        db.collection("users").document(previousUID).collection("liked_bubbles")
            .limit(to: 1000)
            .getDocuments { snap, err in
                defer { group.leave() }
                if let err = err { captureError = err; return }
                likedIds = (snap?.documents ?? []).map { $0.documentID }
            }

        group.notify(queue: .main) {
            if let err = captureError {
                completion(.failure(err))
                return
            }
            let payload = PendingMergePayload(
                previousUID: previousUID,
                capturedAt: Date(),
                bubbles: bubbles,
                tagLinks: tagLinks,
                likedBubbleIds: likedIds,
                tagLibrary: tagLibrary
            )
            completion(.success(payload))
        }
    }

    // MARK: - Step 2: checkpoint 永続化

    static func savePendingPayload(_ payload: PendingMergePayload) {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(payload)
            UserDefaults.standard.set(data, forKey: pendingKey)
        } catch {
            print("❌ AccountMergeService: failed to save pending payload: \(error)")
        }
    }

    static func loadPendingPayload() -> PendingMergePayload? {
        guard let data = UserDefaults.standard.data(forKey: pendingKey) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(PendingMergePayload.self, from: data)
    }

    static func clearPendingPayload() {
        UserDefaults.standard.removeObject(forKey: pendingKey)
    }

    // MARK: - Step 3: 旧データ削除

    /// 現在のセッションが previousUID の所有者であることが前提。
    /// bubbles, private_tag_links, private_tag_meta, liked_bubbles を全削除する。
    static func deletePreviousData(
        previousUID: String,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        let db = Firestore.firestore()

        func deleteDocs(query: Query, onComplete: @escaping (Result<Void, Error>) -> Void) {
            query.limit(to: 500).getDocuments { snap, err in
                if let err = err { onComplete(.failure(err)); return }
                guard let docs = snap?.documents, !docs.isEmpty else { onComplete(.success(())); return }
                let batch = db.batch()
                for d in docs { batch.deleteDocument(d.reference) }
                batch.commit { err in
                    if let err = err { onComplete(.failure(err)); return }
                    // ページング
                    deleteDocs(query: query, onComplete: onComplete)
                }
            }
        }

        let bubblesQuery = db.collection("bubbles").whereField("userId", isEqualTo: previousUID)
        let tagLinksCol = db.collection("users").document(previousUID).collection("private_tag_links")
        let tagMetaCol  = db.collection("users").document(previousUID).collection("private_tag_meta")
        let likedCol    = db.collection("users").document(previousUID).collection("liked_bubbles")

        deleteDocs(query: bubblesQuery) { res1 in
            switch res1 {
            case .failure(let e): completion(.failure(e))
            case .success:
                deleteDocs(query: tagLinksCol) { res2 in
                    switch res2 {
                    case .failure(let e): completion(.failure(e))
                    case .success:
                        deleteDocs(query: tagMetaCol) { res3 in
                            switch res3 {
                            case .failure(let e): completion(.failure(e))
                            case .success:
                                deleteDocs(query: likedCol, onComplete: completion)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Step 4: 新 UID で再作成 + 既存ライブラリと名前ベースマージ

    /// Apple Sign In 後の A_anon セッションで呼び出す。
    /// Firestore ルール上、bubble は新 UID で create しないと通らないため、
    /// 呼び出し時点で Auth.currentUser の uid == newUID であることが前提。
    ///
    /// 完了時に返す Int は新規作成に成功した bubble 件数。
    static func applyPayload(
        _ payload: PendingMergePayload,
        newUID: String,
        completion: @escaping (Result<Int, Error>) -> Void
    ) {
        guard newUID != payload.previousUID else {
            completion(.failure(NSError(
                domain: "AccountMerge",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "newUID が previousUID と同一です"]
            )))
            return
        }

        let db = Firestore.firestore()
        var bubblesWritten = 0

        // ---------- 1. bubbles ----------
        let bubbleChunks = payload.bubbles.chunked(into: 500)
        var bubbleQueue = bubbleChunks

        func applyNextBubbleChunk() {
            guard let chunk = bubbleQueue.first else {
                applyTagLinks()
                return
            }
            bubbleQueue.removeFirst()
            let batch = db.batch()
            for b in chunk {
                // 元の docId を再利用（private_tag_links との整合）
                let ref = db.collection("bubbles").document(b.docId)
                var data: [String: Any] = [
                    "userId": newUID,
                    "message": b.message,
                    "x": b.x,
                    "y": b.y,
                    "size": b.size,
                    "timestamp": Timestamp(date: b.timestamp),
                    "isPrivate": b.isPrivate
                ]
                if !b.tags.isEmpty { data["tags"] = b.tags }
                batch.setData(data, forDocument: ref)
            }
            batch.commit { err in
                if let err = err { completion(.failure(err)); return }
                bubblesWritten += chunk.count
                applyNextBubbleChunk()
            }
        }

        // ---------- 2. private_tag_links ----------
        var tagLinkQueue = payload.tagLinks.chunked(into: 500)

        func applyTagLinks() {
            guard let chunk = tagLinkQueue.first else {
                applyTagLibrary()
                return
            }
            tagLinkQueue.removeFirst()
            let batch = db.batch()
            for link in chunk {
                let ref = db.collection("users").document(newUID)
                    .collection("private_tag_links").document(link.docId)
                batch.setData(["tags": link.tags], forDocument: ref, merge: true)
            }
            batch.commit { err in
                if let err = err { completion(.failure(err)); return }
                applyTagLinks()
            }
        }

        // ---------- 3. tag library (name-based union merge + self-heal) ----------
        //
        // 旧 UID にライブラリ doc がない場合（= snap が nil）でも、bubble.tags や
        // tagLinks に含まれるタグ名をライブラリに必ず反映する（自己修復）。
        // これが無いと「バブルにはタグが付いてるのにライブラリにない」状態が発生する。
        func applyTagLibrary() {
            // bubble.tags + tagLinks のタグ名を回収
            var harvestedTags = Set<String>()
            for b in payload.bubbles {
                for t in b.tags { harvestedTags.insert(t) }
            }
            for link in payload.tagLinks {
                for t in link.tags { harvestedTags.insert(t) }
            }

            let snap = payload.tagLibrary
            let hasAnythingToMerge =
                snap != nil ||
                !harvestedTags.isEmpty

            guard hasAnythingToMerge else {
                applyLiked()
                return
            }

            let libraryRef = db.collection("users").document(newUID)
                .collection("private_tag_meta").document("library")
            libraryRef.getDocument { doc, err in
                if let err = err { completion(.failure(err)); return }
                let existing = doc?.data() ?? [:]
                let existingTags = (existing["tags"] as? [String]) ?? []
                let existingDeleted = Set((existing["deleted"] as? [String]) ?? [])
                var existingTimestamps: [String: Date] = [:]
                if let raw = existing["timestamps"] as? [String: Any] {
                    for (k, v) in raw {
                        if let ts = v as? Timestamp {
                            existingTimestamps[k] = ts.dateValue()
                        }
                    }
                }

                // タグ名ベースで union（A 側を先頭、B 側で重複してない分のみ追記、
                // さらに harvested（bubble.tags / tagLinks 由来）を追補）
                var mergedTags: [String] = existingTags
                var seenNames = Set(existingTags)
                if let snap = snap {
                    for t in snap.tags where seenNames.insert(t).inserted {
                        mergedTags.append(t)
                    }
                }
                for t in harvestedTags where seenNames.insert(t).inserted {
                    mergedTags.append(t)
                }

                // タイムスタンプはタグごとに新しい方を採用
                var mergedTimestamps = existingTimestamps
                if let snap = snap {
                    for (k, v) in snap.timestamps {
                        if let prev = mergedTimestamps[k] {
                            mergedTimestamps[k] = max(prev, v)
                        } else {
                            mergedTimestamps[k] = v
                        }
                    }
                }
                // harvested タグにタイムスタンプが無ければ capturedAt を補う
                for t in harvestedTags where mergedTimestamps[t] == nil {
                    mergedTimestamps[t] = payload.capturedAt
                }

                // deleted は「タグごとに新しい方の削除状態」を採用（snap が無ければ既存のまま）
                var mergedDeleted: Set<String> = []
                let allTagNames = Set(mergedTags)
                    .union(existingDeleted)
                    .union(snap?.deleted ?? [])
                for t in allTagNames {
                    let localTs = snap?.timestamps[t]
                    let remoteTs = existingTimestamps[t]
                    let localDeleted = (snap?.deleted.contains(t)) ?? false
                    let remoteDeleted = existingDeleted.contains(t)
                    if localTs == nil && remoteTs == nil {
                        if localDeleted || remoteDeleted { mergedDeleted.insert(t) }
                    } else if (localTs ?? .distantPast) >= (remoteTs ?? .distantPast) {
                        if localDeleted { mergedDeleted.insert(t) }
                    } else {
                        if remoteDeleted { mergedDeleted.insert(t) }
                    }
                }

                var tsData: [String: Any] = [:]
                for (k, v) in mergedTimestamps {
                    tsData[k] = Timestamp(date: v)
                }

                let libraryPayload: [String: Any] = [
                    "tags": mergedTags,
                    "deleted": Array(mergedDeleted),
                    "timestamps": tsData
                ]
                libraryRef.setData(libraryPayload, merge: true) { err in
                    if let err = err { completion(.failure(err)); return }
                    applyLiked()
                }
            }
        }

        // ---------- 4. liked_bubbles ----------
        var likedQueue = payload.likedBubbleIds.chunked(into: 500)

        func applyLiked() {
            guard let chunk = likedQueue.first else {
                // 全工程完了
                completion(.success(bubblesWritten))
                return
            }
            likedQueue.removeFirst()
            let batch = db.batch()
            for id in chunk {
                let ref = db.collection("users").document(newUID)
                    .collection("liked_bubbles").document(id)
                batch.setData(["likedAt": FieldValue.serverTimestamp()],
                              forDocument: ref, merge: true)
            }
            batch.commit { err in
                if let err = err { completion(.failure(err)); return }
                applyLiked()
            }
        }

        applyNextBubbleChunk()
    }

    // MARK: - 起動時の再開ロジック

    /// アプリ起動（もしくは認証状態変化）時に呼ばれる。
    /// UserDefaults に未完了の merge payload があり、かつ現在のユーザーが
    /// payload.previousUID と異なる（＝すでに A_anon に切替済み）場合に限り
    /// applyPayload を再実行する。
    static func resumeIfNeeded() {
        guard let payload = loadPendingPayload() else { return }
        guard let currentUser = Auth.auth().currentUser, !currentUser.uid.isEmpty else {
            // 認証セッションがまだ確立していない → 次回の状態変化で再チェック
            return
        }

        if currentUser.uid == payload.previousUID {
            // まだ B_anon のまま = signIn 前にアプリが終了した。
            // この場合 B_anon の Firestore データが残っている可能性があり、
            // 強引に再作成すると重複する。安全側に倒して checkpoint を破棄する。
            print("⚠️ merge payload: still on previousUID, dropping checkpoint")
            clearPendingPayload()
            return
        }

        print("🔄 merge payload: resuming applyPayload for uid=\(currentUser.uid)")
        applyPayload(payload, newUID: currentUser.uid) { result in
            switch result {
            case .success(let count):
                print("✅ merge resume success: \(count) bubbles")
                clearPendingPayload()
                NotificationCenter.default.post(name: .authReady, object: nil)
            case .failure(let err):
                // checkpoint は残す → 次回起動で再試行
                AnalyticsService.recordNonFatal(err, context: [
                    "where": "accountMerge",
                    "phase": "resumeApply"
                ])
            }
        }
    }

    // MARK: - エラー

    enum MergeError: Error {
        case noAuthSession
        case uidMismatch
    }
}

// MARK: - アカウント削除サービス

/// Apple Sign In 再認証のために使う軽量ヘルパ。
/// AppleAuth と違って Firebase サインインはせず、credential と authorizationCode を返すだけ。
final class AppleReauthHelper: NSObject {
    private var currentNonce: String?
    private var completion: ((Result<(credential: AuthCredential, authorizationCode: String), Error>) -> Void)?

    func start(completion: @escaping (Result<(credential: AuthCredential, authorizationCode: String), Error>) -> Void) {
        self.completion = completion
        let nonce = AppleAuthHelper.randomNonceString()
        currentNonce = nonce

        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = AppleAuthHelper.sha256(nonce)

        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        controller.performRequests()
    }
}

extension AppleReauthHelper: ASAuthorizationControllerDelegate {
    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard
            let cred = authorization.credential as? ASAuthorizationAppleIDCredential,
            let idTokenData = cred.identityToken,
            let idToken = String(data: idTokenData, encoding: .utf8),
            let authCodeData = cred.authorizationCode,
            let authCode = String(data: authCodeData, encoding: .utf8),
            let nonce = currentNonce
        else {
            completion?(.failure(NSError(domain: "AppleReauth", code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Apple 認証情報の取得に失敗しました"])))
            return
        }
        let credential = OAuthProvider.appleCredential(
            withIDToken: idToken,
            rawNonce: nonce,
            fullName: cred.fullName
        )
        completion?(.success((credential, authCode)))
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        let nsError = error as NSError
        if nsError.domain == ASAuthorizationError.errorDomain,
           nsError.code == ASAuthorizationError.canceled.rawValue {
            completion?(.failure(NSError(domain: "AppleReauth", code: -999,
                userInfo: [NSLocalizedDescriptionKey: L.cancelled])))
            return
        }
        completion?(.failure(error))
    }
}

extension AppleReauthHelper: ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow }) ?? ASPresentationAnchor()
    }
}

enum AccountDeletionService {
    /// アカウント完全削除を実行。
    /// - Apple 連携中の場合は再認証を先に求める（Firebase の requires-recent-login 対策）
    /// - 削除順: Firestore データ → Apple トークン失効 → Firebase Auth → ローカル状態
    static func deleteAccount(completion: @escaping (Result<Void, Error>) -> Void) {
        guard let user = Auth.auth().currentUser else {
            completion(.failure(NSError(domain: "AccountDeletion", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "ログイン状態ではありません"])))
            return
        }
        let uid = user.uid
        let isApple = user.providerData.contains { $0.providerID == "apple.com" }

        // Apple 連携中: 再認証してから削除
        if isApple {
            let helper = AppleReauthHelper()
            // 参照保持のため一時変数に束ねる
            var strongRef: AppleReauthHelper? = helper
            helper.start { result in
                switch result {
                case .success(let (credential, authCode)):
                    user.reauthenticate(with: credential) { _, reauthError in
                        if let e = reauthError {
                            strongRef = nil
                            completion(.failure(e))
                            return
                        }
                        performDeletion(uid: uid, user: user, authorizationCode: authCode) { res in
                            strongRef = nil
                            completion(res)
                        }
                    }
                case .failure(let e):
                    strongRef = nil
                    completion(.failure(e))
                }
            }
            _ = strongRef  // warning 抑制
        } else {
            performDeletion(uid: uid, user: user, authorizationCode: nil, completion: completion)
        }
    }

    /// 認証が済んだ後の実処理。Firestore → revokeToken → Auth.delete() → ローカルクリア の順
    /// データ削除はベストエフォート: 個別失敗は Crashlytics に記録するが、全体は止めない。
    /// （部分的にゴミデータが残っても、Firebase Auth ユーザーが消えればユーザーは戻れない）
    private static func performDeletion(
        uid: String,
        user: User,
        authorizationCode: String?,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        deleteFirestoreData(uid: uid) { _ in
            // 個別 Firestore 削除エラーは内部で Crashlytics 送信済み。続行する。

            // Apple トークン失効（Apple Sign In ユーザーのみ）
            let revokeStep: (@escaping () -> Void) -> Void = { next in
                guard let authCode = authorizationCode else { next(); return }
                Auth.auth().revokeToken(withAuthorizationCode: authCode) { error in
                    if let error = error {
                        AnalyticsService.recordNonFatal(error, context: ["step": "revokeToken"])
                    }
                    // 失効失敗は致命ではないので続行
                    next()
                }
            }

            revokeStep {
                // Firebase Auth ユーザー削除
                user.delete { authDeleteError in
                    if let e = authDeleteError {
                        AnalyticsService.recordNonFatal(e, context: ["step": "authDelete"])
                        completion(.failure(e))
                        return
                    }
                    // ローカルクリア
                    clearLocalState()
                    completion(.success(()))
                }
            }
        }
    }

    /// bubbles (userId == uid) と users/{uid}/* subcollection を一掃。
    /// 個別の削除エラーはログに残しつつ次へ進む（ベストエフォート）。
    private static func deleteFirestoreData(uid: String,
                                             completion: @escaping (Result<Void, Error>) -> Void) {
        let db = Firestore.firestore()

        func deleteBubbles(_ done: @escaping () -> Void) {
            db.collection("bubbles").whereField("userId", isEqualTo: uid).limit(to: 500)
                .getDocuments { snap, err in
                    if let err = err {
                        AnalyticsService.recordNonFatal(err, context: ["step": "deleteBubbles", "phase": "fetch"])
                        done(); return
                    }
                    guard let docs = snap?.documents, !docs.isEmpty else { done(); return }
                    let batch = db.batch()
                    docs.forEach { batch.deleteDocument($0.reference) }
                    batch.commit { err in
                        if let err = err {
                            AnalyticsService.recordNonFatal(err, context: ["step": "deleteBubbles", "phase": "commit"])
                            done()  // 続行（部分失敗を許容）
                        } else {
                            deleteBubbles(done)  // 次ページ
                        }
                    }
                }
        }

        func deleteSub(_ name: String, _ done: @escaping () -> Void) {
            let col = db.collection("users").document(uid).collection(name)
            col.limit(to: 500).getDocuments { snap, err in
                if let err = err {
                    AnalyticsService.recordNonFatal(err, context: ["step": "deleteSub:\(name)", "phase": "fetch"])
                    done(); return
                }
                guard let docs = snap?.documents, !docs.isEmpty else { done(); return }
                let batch = db.batch()
                docs.forEach { batch.deleteDocument($0.reference) }
                batch.commit { err in
                    if let err = err {
                        AnalyticsService.recordNonFatal(err, context: ["step": "deleteSub:\(name)", "phase": "commit"])
                        done()
                    } else {
                        deleteSub(name, done)
                    }
                }
            }
        }

        deleteBubbles {
            deleteSub("liked_bubbles") {
                deleteSub("private_tag_meta") {
                    deleteSub("private_tag_links") {
                        deleteSub("blocked_users") {
                            completion(.success(()))
                        }
                    }
                }
            }
        }
    }

    /// UserDefaults / Keychain / TagStore 等のローカル状態をクリアして
    /// アプリを新規ユーザー相当の状態に戻す。
    private static func clearLocalState() {
        let defaults = UserDefaults.standard
        // 自分関連のキーを消す（他の設定値は残す）
        let keysToRemove = [
            "bubble_user_id",                 // UserManager.localKey
            "user_seenBubbleIds",             // 既読
            "hidden_post_entries",            // 非表示
            "user_locallyHiddenBubbleIds",    // 権限不足で削除不可のバブル
            "private_custom_tag_library_v1",
            "private_custom_tag_mapping_v1",
            "private_custom_tag_timestamps_v1",
            "private_custom_tag_deleted_v1",
            "private_custom_tag_hidden_post_input_v1",
            DefaultsKey.background,
            "user_backgroundChangeCount",
            "terms_agreed_v1"
        ]
        for key in keysToRemove { defaults.removeObject(forKey: key) }

        // Keychain パスコードも削除（app lock が残る副作用防止）
        KeychainHelper.delete(for: "user_passcode")

        // UserManager のインスタンス状態をクリア（authUID はもう無効）
        UserManager.shared.clearAuthUID()

        // アナリティクス ID もクリアして新規ユーザー扱いに
        AnalyticsService.setUserID(nil)
        AnalyticsService.setAuthState("anonymous")
    }
}

/// 最大リトライ回数と指数バックオフの基準秒数
private let anonymousSignInMaxAttempts = 3
private let anonymousSignInInitialDelay: TimeInterval = 3.0

private func ensureAnonymousSignIn(attempt: Int = 1) {
    if let u = Auth.auth().currentUser {
        // 既にログイン済み（前回のセッションが Keychain から復元された等）
        UserManager.shared.setAuthUID(u.uid)
        AuthState.shared.refresh()
        return
    }
    Auth.auth().signInAnonymously { result, error in
        if let u = result?.user {
            UserManager.shared.setAuthUID(u.uid)
            AuthState.shared.refresh()
            return
        }
        // 失敗: ネットワーク断 or Firebase 側の一時障害
        if let error = error {
            AnalyticsService.recordNonFatal(error, context: [
                "where": "ensureAnonymousSignIn",
                "attempt": attempt,
                "maxAttempts": anonymousSignInMaxAttempts
            ])
        }
        guard attempt < anonymousSignInMaxAttempts else {
            // リトライ上限。諦めて localUUID のみの状態で継続。
            // → 投稿は Firestore ルールで弾かれるが、既存の公開バブルは閲覧可能。
            return
        }
        // 指数バックオフ: 3s → 9s → 27s
        let delay = anonymousSignInInitialDelay * pow(3.0, Double(attempt - 1))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            ensureAnonymousSignIn(attempt: attempt + 1)
        }
    }
}

enum FirestoreService {
    static let db = Firestore.firestore()

    /// 追加：必ず document() → setData() で docId を返す
    static func addBubble(_ bubble: Bubble, completion: @escaping (Result<String, Error>) -> Void) {
        let ref = db.collection("bubbles").document()
        let currentUserId = UserManager.shared.userId
        #if DEBUG
        // ★ デバッグ: 投稿時のuserIdを確認（実際にFirestoreに保存される値）
        print("💾 [FirestoreService.addBubble] userId=\(currentUserId), authUID=\(UserManager.shared.authUID ?? "nil"), firebaseUID=\(Auth.auth().currentUser?.uid ?? "nil")")
        #endif
        let data: [String: Any] = [
            "message": bubble.message,
            "x": bubble.position.x,
            "y": bubble.position.y,
            "size": bubble.size,
            "timestamp": Timestamp(date: bubble.timestamp),
            "userId": currentUserId,
            "tags": bubble.tags,
            "isPrivate": bubble.isPrivate
        ]
        ref.setData(data) { err in
            if let err = err {
                AnalyticsService.recordNonFatal(err, context: [
                    "where": "FirestoreService.addBubble",
                    "messageLen": bubble.message.count,
                    "isPrivate": bubble.isPrivate
                ])
                completion(.failure(err))
            } else {
                completion(.success(ref.documentID))
            }
        }
    }

    static func updateMessage(docId: String, newMessage: String, completion: @escaping (Result<Void, Error>) -> Void) {
        db.collection("bubbles").document(docId).updateData(["message": newMessage]) { err in
            if let err = err { completion(.failure(err)) } else { completion(.success(())) }
        }
    }

    static func updateBubble(docId: String, newMessage: String, tags: [String], isPrivate: Bool, completion: @escaping (Result<Void, Error>) -> Void) {
        // 古いバージョンで作成されたバブルは tags / isPrivate / x / y / size / timestamp が
        // 欠けている可能性があり、その状態で updateData すると rules の `validBubbleTypes`
        // で弾かれる。事前にドキュメントを取得して欠損フィールドを補填してから保存する。
        let ref = db.collection("bubbles").document(docId)
        ref.getDocument { snap, err in
            if let err = err {
                completion(.failure(err)); return
            }
            guard let snap = snap, snap.exists, let existing = snap.data() else {
                completion(.failure(NSError(
                    domain: "FirestoreService",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Document not found"]
                )))
                return
            }

            // userId が無い、もしくは現在の auth.uid と不一致のバブルは
            // 所有権ルールで update できない → 専用エラーを返す。
            let currentUid = Auth.auth().currentUser?.uid
            let bubbleUserId = existing["userId"] as? String
            if bubbleUserId == nil || bubbleUserId != currentUid {
                completion(.failure(NSError(
                    domain: "FirestoreService",
                    code: 7, // PermissionDenied 相当
                    userInfo: [
                        NSLocalizedDescriptionKey: "このバブルは現在のアカウントに紐付いていないため編集できません。",
                        "bubbleUserId": bubbleUserId ?? "(missing)",
                        "currentUserId": currentUid ?? "(missing)"
                    ]
                )))
                return
            }

            var data: [String: Any] = [
                "message": newMessage,
                "tags": tags,
                "isPrivate": isPrivate
            ]
            // validBubbleTypes が要求するフィールドを欠損していれば補填
            if existing["x"] == nil { data["x"] = 0 }
            if existing["y"] == nil { data["y"] = 0 }
            if existing["size"] == nil { data["size"] = 50 }
            if existing["timestamp"] == nil {
                data["timestamp"] = Timestamp(date: Date())
            }

            ref.updateData(data) { err in
                if let err = err { completion(.failure(err)) } else { completion(.success(())) }
            }
        }
    }

    static func updatePrivacy(docId: String, isPrivate: Bool, completion: @escaping (Result<Void, Error>) -> Void) {
        let data: [String: Any] = ["isPrivate": isPrivate]
        db.collection("bubbles").document(docId).updateData(data) { err in
            if let err = err { completion(.failure(err)) } else { completion(.success(())) }
        }
    }

    static func delete(docId: String, completion: @escaping (Result<Void, Error>) -> Void) {
        db.collection("bubbles").document(docId).delete { err in
            if let err = err { completion(.failure(err)) } else { completion(.success(())) }
        }
    }
}

import FirebaseFirestore

enum LikeService {
    static let db = Firestore.firestore()

    static func likeAndIncrement(docId: String, by uid: String, completion: ((Error?) -> Void)? = nil) {
        let likeRef = db.collection("users").document(uid).collection("liked_bubbles").document(docId)

        db.runTransaction({ txn, _ in
            let likeSnap = try? txn.getDocument(likeRef)
            if likeSnap?.exists == true { return nil }
            txn.setData(["likedAt": FieldValue.serverTimestamp()], forDocument: likeRef)
            return nil
        }, completion: { _, err in completion?(err) })
    }

    static func unlikeAndDecrement(docId: String, by uid: String, completion: ((Error?) -> Void)? = nil) {
        let likeRef = db.collection("users").document(uid).collection("liked_bubbles").document(docId)

        db.runTransaction({ txn, _ in
            let likeSnap = try? txn.getDocument(likeRef)
            if likeSnap?.exists != true { return nil }
            txn.deleteDocument(likeRef)
            return nil
        }, completion: { _, err in completion?(err) })
    }

    static func fetchLikedIds(uid: String, completion: @escaping (Set<String>) -> Void) {
        db.collection("users").document(uid)
          .collection("liked_bubbles").getDocuments { snap, _ in
            if let docs = snap?.documents {
                completion(Set(docs.map { $0.documentID }))
            } else {
                completion([])
            }
        }
    }

    static func listenLikedIds(uid: String, onChange: @escaping (Set<String>) -> Void) -> ListenerRegistration {
        db.collection("users").document(uid)
          .collection("liked_bubbles")
          .addSnapshotListener { snap, _ in
              let ids = Set(snap?.documents.map { $0.documentID } ?? [])
              onChange(ids)
          }
    }
}

// MARK: - 通報サービス（Firestore）
enum ReportService {
    static let db = Firestore.firestore()

    /// コンテンツを通報する
    static func reportContent(
        docId: String,
        reportedUserId: String,
        reporterUserId: String,
        reason: String,
        completion: ((Error?) -> Void)? = nil
    ) {
        let reportRef = db.collection("reports").document()
        let data: [String: Any] = [
            "bubbleDocId": docId,
            "reportedUserId": reportedUserId,
            "reporterUserId": reporterUserId,
            "reason": reason,
            "timestamp": FieldValue.serverTimestamp(),
            "status": "pending"
        ]
        reportRef.setData(data) { err in
            completion?(err)
        }
    }
}

// MARK: - ブロックサービス（Firestore）
enum BlockService {
    static let db = Firestore.firestore()

    /// ユーザーをブロックする
    static func blockUser(blockedUserId: String, by uid: String, completion: ((Error?) -> Void)? = nil) {
        let blockRef = db.collection("users").document(uid).collection("blocked_users").document(blockedUserId)
        blockRef.setData(["blockedAt": FieldValue.serverTimestamp()]) { err in
            completion?(err)
        }
    }

    /// ユーザーのブロックを解除する
    static func unblockUser(blockedUserId: String, by uid: String, completion: ((Error?) -> Void)? = nil) {
        let blockRef = db.collection("users").document(uid).collection("blocked_users").document(blockedUserId)
        blockRef.delete { err in
            completion?(err)
        }
    }

    /// ブロック中のユーザーIDリストを取得
    static func fetchBlockedIds(uid: String, completion: @escaping (Set<String>) -> Void) {
        db.collection("users").document(uid)
            .collection("blocked_users").getDocuments { snap, _ in
                if let docs = snap?.documents {
                    completion(Set(docs.map { $0.documentID }))
                } else {
                    completion([])
                }
            }
    }

    /// ブロック中のユーザーIDリストをリアルタイムで監視
    static func listenBlockedIds(uid: String, onChange: @escaping (Set<String>) -> Void) -> ListenerRegistration {
        db.collection("users").document(uid)
            .collection("blocked_users")
            .addSnapshotListener { snap, _ in
                let ids = Set(snap?.documents.map { $0.documentID } ?? [])
                onChange(ids)
            }
    }
}

// MARK: - 非表示サービス（ローカルで即座に非表示にする）
enum HiddenPostsManager {
    private static let key = "hidden_post_entries"
    private static let expiration: TimeInterval = 24 * 60 * 60 // 24時間

    static func hide(docId: String) {
        var entries = loadEntries()
        entries[docId] = Date().timeIntervalSince1970
        cleanup(&entries)
        save(entries)
    }

    static func unhide(docId: String) {
        var entries = loadEntries()
        entries.removeValue(forKey: docId)
        save(entries)
    }

    static func getHiddenIds() -> Set<String> {
        var entries = loadEntries()
        cleanup(&entries)
        save(entries)
        return Set(entries.keys)
    }

    static func isHidden(docId: String) -> Bool {
        guard let ts = loadEntries()[docId] else { return false }
        return Date().timeIntervalSince1970 - ts < expiration
    }

    // 期限切れを除去
    private static func cleanup(_ entries: inout [String: Double]) {
        let now = Date().timeIntervalSince1970
        entries = entries.filter { now - $0.value < expiration }
    }

    private static func loadEntries() -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
    }

    private static func save(_ entries: [String: Double]) {
        UserDefaults.standard.set(entries, forKey: key)
    }
}

// MARK: - 既読バブル管理
/// ユーザーがタップして詳細を開いた他人のバブル docId を記録する。
/// 表示候補の選出時に「未読 > 既読」で並び替えるために使う。
/// 完全に除外するのではなく「優先度を下げる」用途。
///
/// 内部のリストは「見たのが古い順」に並んでおり、末尾が「最後に見た docId」。
/// これにより候補選出時に「しばらく見てない既読」を優先して出せる（LRU 的な挙動）。
enum SeenBubblesManager {
    private static let key = "user_seenBubbleIds"
    private static let maxCount = 1000

    /// docId を既読に追加する。既に存在する場合は末尾（最新）に移す。
    /// 容量を超えたら古いものから捨てる。
    static func markSeen(docId: String) {
        var list = loadList()
        if let existing = list.firstIndex(of: docId) {
            list.remove(at: existing)
        }
        list.append(docId)
        if list.count > maxCount {
            list.removeFirst(list.count - maxCount)
        }
        save(list)
    }

    static func isSeen(docId: String) -> Bool {
        loadSet().contains(docId)
    }

    /// 既読リストを全消去。プール全件既読になったときに 2 周目を
    /// 「全部未読」扱いとして巡回させ直すために使う。
    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// 並び替え用に Set で返す（O(1) contains 用）。
    static func seenSet() -> Set<String> {
        loadSet()
    }

    /// docId → 既読リストでの位置（小さい = 古くに見た）を返す辞書。
    /// LRU 順ソートに使う。既読でない docId は含まない。
    static func seenRank() -> [String: Int] {
        let list = loadList()
        var rank: [String: Int] = [:]
        rank.reserveCapacity(list.count)
        for (i, id) in list.enumerated() { rank[id] = i }
        return rank
    }

    private static func loadList() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    private static func loadSet() -> Set<String> {
        Set(loadList())
    }

    private static func save(_ list: [String]) {
        UserDefaults.standard.set(list, forKey: key)
    }
}

// MARK: - ローカル非表示バブル管理
/// Firestore 上の所有権が他 UID にあって削除できないバブルを、
/// この端末からだけ非表示にするためのストア。docId ベースで保持する。
enum LocallyHiddenBubblesManager {
    private static let key = "user_locallyHiddenBubbleIds"

    static func hide(docId: String) {
        var list = loadList()
        if !list.contains(docId) {
            list.append(docId)
            UserDefaults.standard.set(list, forKey: key)
        }
    }

    static func unhide(docId: String) {
        var list = loadList()
        if let idx = list.firstIndex(of: docId) {
            list.remove(at: idx)
            UserDefaults.standard.set(list, forKey: key)
        }
    }

    static func isHidden(docId: String) -> Bool {
        loadSet().contains(docId)
    }

    static func loadSet() -> Set<String> {
        Set(loadList())
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    private static func loadList() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }
}

// MARK: - 利用規約同意管理
enum TermsAgreementManager {
    private static let agreedKey = "terms_agreed_v1"

    static var hasAgreed: Bool {
        UserDefaults.standard.bool(forKey: agreedKey)
    }

    static func setAgreed() {
        UserDefaults.standard.set(true, forKey: agreedKey)
    }
}

// MARK: - 利用規約同意画面
struct TermsAgreementView: View {
    let onAgree: () -> Void

    private enum Phase: Int, CaseIterable {
        case welcome, feature1, feature2, feature3, terms
    }

    @State private var phase: Phase = .welcome
    @State private var isChecked = false
    @State private var appeared = false
    @State private var dismissing = false
    @State private var bgName: String = ""
    @State private var phaseAppeared = false
    @State private var onboardingBorderSweep: Double = 0
    @State private var agreeHintPulse = false
    @State private var introActive = true
    @State private var introHasPlayed = false
    @State private var introStartedAt: Date?
    @State private var exitBlackOpacity: Double = 0
    @State private var onboardingAmbientPlayer: AVAudioPlayer?
    @Namespace private var onboardingIndicatorNamespace

    private let termsURL = "https://appricot.jp/%e5%88%a9%e7%94%a8%e8%a6%8f%e7%b4%84/"
    private let privacyURL = "https://appricot.jp/privacy-policy/"

    // ── 気泡シード（炭酸水の泡の上昇用）──
    private struct RisingBubbleSeed {
        let xSeed: CGFloat
        let riseSpeed: CGFloat
        let wobbleAmp: CGFloat
        let wobbleSpeed: CGFloat
        let wobblePhase: CGFloat
        let radius: CGFloat
        let alphaBase: CGFloat
    }

    private static func makeBubbleSeeds(count: Int) -> [RisingBubbleSeed] {
        (0..<count).map { _ in
            RisingBubbleSeed(
                xSeed: CGFloat.random(in: 0.05...0.95),
                riseSpeed: CGFloat.random(in: 12...32),
                wobbleAmp: CGFloat.random(in: 0.003...0.014),
                wobbleSpeed: CGFloat.random(in: 0.4...1.2),
                wobblePhase: CGFloat.random(in: 0...(2 * .pi)),
                radius: CGFloat.random(in: 1.2...3.8),
                alphaBase: CGFloat.random(in: 0.06...0.18)
            )
        }
    }

    @State private var bubbleSeeds: [RisingBubbleSeed] = []

    // 戻り先
    private var previousPhase: Phase? {
        switch phase {
        case .welcome:  return nil
        case .feature1: return .welcome
        case .feature2: return .feature1
        case .feature3: return .feature2
        case .terms:    return .feature3
        }
    }

    // ── 背景画像選択 ──
    private static func pickBackground() -> String {
        // オンボーディングは「夜の水平線」固定。
        // 時間帯やランダムに左右されない一貫した第一印象を作る。
        return "horizon_night"
    }

    private func analyticsStepName(_ phase: Phase) -> String {
        switch phase {
        case .welcome: return "welcome"
        case .feature1: return "read"
        case .feature2: return "write"
        case .feature3: return "memory"
        case .terms: return "terms"
        }
    }

    var body: some View {
        GeometryReader { geo in
            let isCompact = geo.size.height < 700
            let bottomPad = max(geo.safeAreaInsets.bottom, 16)

            ZStack {
                Color.black
                    .ignoresSafeArea()

                // ── 風景背景 ──
                backgroundLayer(isCompact: isCompact, geo: geo)
                    .ignoresSafeArea()
                    .opacity(dismissing ? 0 : 1)

                // ── 気泡の上昇エフェクト（全フェーズ）──
                risingBubblesLayer(geo: geo, isCompact: isCompact)

                let introContentBlur = appeared ? 0 : 22

                // ── コンテンツ ──
                VStack(spacing: 0) {
                    switch phase {
                    case .welcome:
                        welcomePhase(geo: geo, isCompact: isCompact, bottomPad: bottomPad)
                    case .feature1:
                        featurePage(
                            geo: geo, isCompact: isCompact, bottomPad: bottomPad,
                            icon: "bubble.left.and.bubble.right.fill", iconColor: Color(red: 0.55, green: 0.75, blue: 1.0),
                            title: L.featureReadTitle, desc: L.featureReadDesc,
                            step: 1
                        )
                    case .feature2:
                        featurePage(
                            geo: geo, isCompact: isCompact, bottomPad: bottomPad,
                            icon: "square.and.pencil", iconColor: Color(red: 0.85, green: 0.65, blue: 1.0),
                            title: L.featureWriteTitle, desc: L.featureWriteDesc,
                            step: 2
                        )
                    case .feature3:
                        featurePage(
                            geo: geo, isCompact: isCompact, bottomPad: bottomPad,
                            icon: "book.closed", iconColor: Color(red: 0.92, green: 0.78, blue: 0.55),
                            title: L.featureMemoryTitle, desc: L.featureMemoryDesc,
                            step: 3
                        )
                    case .terms:
                        termsPhase(geo: geo, isCompact: isCompact, bottomPad: bottomPad)
                    }
                }
                .opacity(dismissing ? 0 : 1)
                .blur(radius: CGFloat(introContentBlur))
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 40, coordinateSpace: .local)
                        .onEnded { value in
                            let horizontal = value.translation.width
                            let vertical = value.translation.height
                            // 横方向のスワイプだけ反応（縦成分が大きすぎない場合）
                            guard abs(horizontal) > abs(vertical) else { return }
                            if horizontal < -40 {
                                // ← 左スワイプ → 次へ
                                swipeForward()
                            } else if horizontal > 40 {
                                // → 右スワイプ → 戻る
                                swipeBack()
                            }
                        }
                )

                if introActive {
                    introCinematicOverlay(geo: geo)
                        .transition(.opacity)
                }

                if exitBlackOpacity > 0.001 {
                    Color.black
                        .opacity(exitBlackOpacity)
                        .ignoresSafeArea()
                        .allowsHitTesting(true)
                }
            }
            .onAppear {
                if bgName.isEmpty { bgName = Self.pickBackground() }
                if bubbleSeeds.isEmpty { bubbleSeeds = Self.makeBubbleSeeds(count: isCompact ? 30 : 45) }
                AnalyticsService.onboardingStarted()
                AnalyticsService.onboardingStepViewed(analyticsStepName(phase))
                guard !introHasPlayed else {
                    introActive = false
                    introStartedAt = nil
                    appeared = true
                    return
                }
                introHasPlayed = true
                introActive = true
                introStartedAt = Date()
                appeared = false

                Task {
                    try? await Task.sleep(for: .seconds(introContentRevealDelay))
                    await MainActor.run {
                        withAnimation(.easeOut(duration: 2.2)) { appeared = true }
                    }
                    try? await Task.sleep(for: .seconds(introOverlayDismissDelay))
                    await MainActor.run {
                        withAnimation(.easeOut(duration: 0.42)) {
                            introActive = false
                        }
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            restartOnboardingBorderSweep()
            startOnboardingAmbient()
        }
        .onChange(of: phase) { _, _ in
            restartOnboardingBorderSweep()
            AnalyticsService.onboardingStepViewed(analyticsStepName(phase))
        }
        .onDisappear {
            stopOnboardingAmbient()
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Background
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    @ViewBuilder
    private func backgroundLayer(isCompact: Bool, geo: GeometryProxy) -> some View {
        ZStack {
            if let ui = UIImage(named: bgName) {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .blur(radius: 3)
            } else {
                Color.black
            }
            LinearGradient(
                colors: [
                    Color.black.opacity(phase == .terms ? 0.50 : 0.30),
                    Color.black.opacity(phase == .terms ? 0.65 : 0.45)
                ],
                startPoint: .top, endPoint: .bottom
            )
        }
        .animation(.easeInOut(duration: 0.5), value: phase)
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Rising Bubbles (炭酸水の気泡)
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private func risingBubblesLayer(geo: GeometryProxy, isCompact: Bool) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let seeds = bubbleSeeds
                for s in seeds {
                    let x = size.width * s.xSeed
                        + sin(CGFloat(t) * s.wobbleSpeed + s.wobblePhase) * size.width * s.wobbleAmp

                    // 下から上へ上昇（ループ）
                    let travel = CGFloat(t) * s.riseSpeed
                    let totalH = size.height + 40
                    let rawY = totalH - (travel + s.xSeed * totalH).truncatingRemainder(dividingBy: totalH)
                    let y = rawY - 20

                    // 上端に近づくとフェードアウト
                    let fadeTop: CGFloat = y < 60 ? max(0, y / 60) : 1.0
                    // 下端に近づくとフェードイン
                    let fadeBottom: CGFloat = y > size.height - 40 ? max(0, (size.height - y) / 40) : 1.0
                    let alpha = Double(s.alphaBase * fadeTop * fadeBottom)

                    guard alpha > 0.01 else { continue }

                    let r = s.radius
                    let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                    let color = Color(red: 0.85, green: 0.92, blue: 1.0).opacity(alpha)
                    ctx.fill(Path(ellipseIn: rect), with: .color(color))

                    // ほんのりグロー
                    if r > 2.0 {
                        let glowRect = CGRect(x: x - r * 1.8, y: y - r * 1.8, width: r * 3.6, height: r * 3.6)
                        ctx.fill(Path(ellipseIn: glowRect), with: .color(color.opacity(alpha * 0.3)))
                    }
                }
            }
        }
        .blendMode(.screen)
        .allowsHitTesting(false)
    }

    private var introContentRevealDelay: Double { 2.9 }
    private var introOverlayDismissDelay: Double { 5.9 }

    private func introOverlayValues(at date: Date) -> (reveal: CGFloat, slitOpacity: Double, glowOpacity: Double, vignetteOpacity: Double, baseBlackOpacity: Double) {
        guard let introStartedAt else {
            return (1, 0, 0, 0, 0)
        }

        let elapsed = date.timeIntervalSince(introStartedAt)
        let blackHold = 1.0
        let peekDuration = 0.85
        let blinkBackDuration = 0.42
        let settleDuration = 0.34
        let fullOpenDuration = 4.0
        let firstPeak: CGFloat = 0.065
        let blinkBack: CGFloat = 0.032

        let reveal: CGFloat
        if elapsed <= blackHold {
            reveal = 0
        } else if elapsed <= blackHold + peekDuration {
            let t = (elapsed - blackHold) / peekDuration
            reveal = firstPeak * easeOutCubic(t)
        } else if elapsed <= blackHold + peekDuration + blinkBackDuration {
            let t = (elapsed - blackHold - peekDuration) / blinkBackDuration
            reveal = firstPeak + (blinkBack - firstPeak) * easeInOutSine(t)
        } else if elapsed <= blackHold + peekDuration + blinkBackDuration + settleDuration {
            let t = (elapsed - blackHold - peekDuration - blinkBackDuration) / settleDuration
            reveal = blinkBack + (0.09 - blinkBack) * easeInOutSine(t)
        } else if elapsed <= blackHold + peekDuration + blinkBackDuration + settleDuration + fullOpenDuration {
            let t = (elapsed - blackHold - peekDuration - blinkBackDuration - settleDuration) / fullOpenDuration
            reveal = 0.09 + (1 - 0.09) * easeOutQuart(t)
        } else {
            reveal = 1
        }

        let clampedReveal = min(max(reveal, 0), 1)
        if elapsed <= blackHold {
            return (0, 0, 0, 0, 1)
        }

        let slitOpacity = max(0.0, 1.0 - Double(clampedReveal) * 0.64)
        let glowOpacity = max(0.0, 0.78 - Double(clampedReveal) * 0.56)
        let vignetteOpacity = max(0.0, 0.68 - Double(clampedReveal) * 0.62)
        let baseBlackOpacity = max(0.0, 1.0 - Double(easeOutQuart(Double(min(clampedReveal * 1.08, 1)))))
        return (clampedReveal, slitOpacity, glowOpacity, vignetteOpacity, baseBlackOpacity)
    }

    private func introFogOpacity(for reveal: CGFloat) -> Double {
        let normalized = min(max(Double(reveal), 0), 1)
        return max(0.0, 0.92 - normalized * 0.84)
    }

    private func easeOutCubic(_ t: Double) -> CGFloat {
        let x = min(max(t, 0), 1)
        return CGFloat(1 - pow(1 - x, 3))
    }

    private func easeOutQuart(_ t: Double) -> CGFloat {
        let x = min(max(t, 0), 1)
        return CGFloat(1 - pow(1 - x, 4))
    }

    private func easeInOutSine(_ t: Double) -> CGFloat {
        let x = min(max(t, 0), 1)
        return CGFloat(-(cos(.pi * x) - 1) / 2)
    }

    @ViewBuilder
    private func introCinematicOverlay(geo: GeometryProxy) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
            let values = introOverlayValues(at: timeline.date)
            let reveal = values.reveal

            ZStack {
                if values.baseBlackOpacity > 0.995 {
                    Color.black
                        .ignoresSafeArea()
                } else {
                Color.black
                    .ignoresSafeArea()
                    .opacity(values.baseBlackOpacity)

                EyelidMaskShape(lid: .top, progress: reveal)
                    .fill(Color.black)
                    .ignoresSafeArea()

                EyelidMaskShape(lid: .bottom, progress: reveal)
                    .fill(Color.black)
                    .ignoresSafeArea()

                LinearGradient(
                    colors: [
                        Color.black.opacity(values.vignetteOpacity),
                        .clear,
                        Color.black.opacity(values.vignetteOpacity)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()
                }
            }
            .allowsHitTesting(false)
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Phase 0: Welcome
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private func welcomePhase(geo: GeometryProxy, isCompact: Bool, bottomPad: CGFloat) -> some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: isCompact ? 14 : 20) {
                appIcon
                    .opacity(appeared ? 1 : 0)
                    .scaleEffect(appeared ? 1 : 0.85)
                    .animation(.spring(response: 0.6, dampingFraction: 0.7).delay(0.5), value: appeared)

                Text(L.welcomeBubbleTitle)
                    .font(.custom("ZenKurenaido-Regular", size: isCompact ? 26 : 32))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .opacity(appeared ? 1 : 0)
                    .animation(.easeOut(duration: 0.7).delay(0.7), value: appeared)

                Text(L.welcomeBubbleSubtitle)
                    .font(.system(size: isCompact ? 13 : 15, weight: .regular))
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
                    .opacity(appeared ? 1 : 0)
                    .animation(.easeOut(duration: 0.7).delay(0.9), value: appeared)

                // 装飾ライン
                HStack(spacing: 10) {
                    lineAccent
                    Circle()
                        .fill(.white.opacity(0.4))
                        .frame(width: 5, height: 5)
                    lineAccent
                }
                .padding(.top, isCompact ? 4 : 8)
                .opacity(appeared ? 1 : 0)
                .animation(.easeOut(duration: 0.7).delay(1.0), value: appeared)
            }

            Spacer()
        }
        .overlay(alignment: .center) {
            ctaButton(label: L.beginButton) {
                goTo(.feature1)
            }
            .opacity(appeared ? 1 : 0)
            .blur(radius: appeared ? 0 : 14)
            .offset(y: onboardingCTAOffsetY(for: geo.size, isCompact: isCompact))
            .frame(width: onboardingCTAWidth(for: geo.size))
            .animation(.easeOut(duration: 1.1).delay(1.0), value: appeared)
        }
    }

    private var lineAccent: some View {
        Capsule(style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        .clear,
                        Color(red: 0.72, green: 0.84, blue: 1.0).opacity(0.45),
                        .white.opacity(0.95),
                        Color(red: 0.72, green: 0.84, blue: 1.0).opacity(0.45),
                        .clear
                    ],
                    startPoint: .leading, endPoint: .trailing
                )
            )
            .frame(width: 76, height: 2.5)
            .shadow(color: .white.opacity(0.55), radius: 10, y: 0)
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Feature Page (個別フィーチャー)
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private func featurePage(
        geo: GeometryProxy, isCompact: Bool, bottomPad: CGFloat,
        icon: String, iconColor: Color,
        title: String, desc: String,
        step: Int
    ) -> some View {
        let cardWidth = min(geo.size.width - 40, 360)
        let nextPhase: Phase? = {
            switch phase {
            case .feature1: return .feature2
            case .feature2: return .feature3
            case .feature3: return .terms
            default: return nil
            }
        }()

        return VStack(spacing: 0) {
            // ── Nav bar ──
            HStack {
                if let prev = previousPhase {
                    Button { goTo(prev) } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 36, height: 36)
                            .background(
                                Circle()
                                    .fill(.ultraThinMaterial.opacity(0.4))
                            )
                            .overlay(
                                Circle().stroke(.white.opacity(0.1), lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                stepLabel("\(step) / 4")
            }
            .padding(.horizontal, 20)
            .padding(.top, max(geo.safeAreaInsets.top, 44))

            Spacer()

            VStack(spacing: isCompact ? 12 : 16) {
                // ── Feature card ──
                VStack(spacing: isCompact ? 16 : 22) {
                    // アイコン（グラデーションリング付き）
                    ZStack {
                        Circle()
                            .fill(iconColor.opacity(0.06))
                            .frame(width: isCompact ? 80 : 96, height: isCompact ? 80 : 96)
                            .blur(radius: 8)
                        Circle()
                            .stroke(
                                AngularGradient(
                                    colors: [iconColor.opacity(0.4), iconColor.opacity(0.08), iconColor.opacity(0.4)],
                                    center: .center
                                ),
                                lineWidth: 1.5
                            )
                            .frame(width: isCompact ? 60 : 72, height: isCompact ? 60 : 72)
                        Circle()
                            .fill(iconColor.opacity(0.10))
                            .frame(width: isCompact ? 56 : 68, height: isCompact ? 56 : 68)
                        Image(systemName: icon)
                            .font(.system(size: isCompact ? 22 : 28, weight: .medium))
                            .foregroundStyle(iconColor)
                    }
                    .opacity(phaseAppeared ? 1 : 0)
                    .scaleEffect(phaseAppeared ? 1 : 0.7)
                    .animation(.spring(response: 0.5, dampingFraction: 0.7).delay(0.1), value: phaseAppeared)

                    Text(title)
                        .font(.custom("ZenKurenaido-Regular", size: isCompact ? 20 : 24))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .opacity(phaseAppeared ? 1 : 0)
                        .animation(.easeOut(duration: 0.4).delay(0.2), value: phaseAppeared)

                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [.clear, iconColor.opacity(0.82), .white.opacity(0.9), iconColor.opacity(0.82), .clear],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                        .frame(width: isCompact ? 108 : 132, height: 2)
                        .shadow(color: iconColor.opacity(0.65), radius: 10, y: 0)
                        .opacity(phaseAppeared ? 1 : 0)
                        .animation(.easeOut(duration: 0.3).delay(0.25), value: phaseAppeared)

                    Text(desc)
                        .font(.system(size: isCompact ? 13 : 14, weight: .regular))
                        .foregroundStyle(.white.opacity(0.78))
                        .multilineTextAlignment(.center)
                        .lineSpacing(isCompact ? 4 : 6)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(phaseAppeared ? 1 : 0)
                        .animation(.easeOut(duration: 0.4).delay(0.35), value: phaseAppeared)
                }
                .padding(.horizontal, isCompact ? 20 : 28)
                .padding(.vertical, isCompact ? 22 : 30)
                .frame(width: cardWidth)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(.ultraThinMaterial.opacity(0.55))
                        VStack {
                            LinearGradient(
                                colors: [iconColor.opacity(0.08), .clear],
                                startPoint: .top, endPoint: .bottom
                            )
                            .frame(height: 60)
                            .clipShape(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: 24, bottomLeadingRadius: 0,
                                    bottomTrailingRadius: 0, topTrailingRadius: 24
                                )
                            )
                            Spacer(minLength: 0)
                        }
                    }
                )
                .overlay(
                    ZStack {
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [.white.opacity(0.24), .white.opacity(0.08)],
                                    startPoint: .top, endPoint: .bottom
                                ),
                                lineWidth: 1
                            )

                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .stroke(
                                AngularGradient(
                                    gradient: Gradient(stops: [
                                        .init(color: .clear, location: 0.00),
                                        .init(color: .clear, location: 0.30),
                                        .init(color: iconColor.opacity(0.95), location: 0.48),
                                        .init(color: .white.opacity(0.95), location: 0.52),
                                        .init(color: .clear, location: 0.68),
                                        .init(color: .clear, location: 1.00)
                                    ]),
                                    center: .center,
                                    angle: .degrees(onboardingBorderSweep)
                                ),
                                lineWidth: 1.8
                            )
                            .blur(radius: 1.2)
                    }
                )
                .shadow(color: .black.opacity(0.2), radius: 20, y: 8)

                onboardingStepIndicator(step: step)
            }
            .offset(y: isCompact ? -28 : -36)

            Spacer()
        }
        .overlay(alignment: .center) {
            ctaButton(label: L.next) {
                if let next = nextPhase {
                    goTo(next)
                }
            }
            .offset(y: onboardingCTAOffsetY(for: geo.size, isCompact: isCompact))
            .frame(width: onboardingCTAWidth(for: geo.size))
        }
        .onAppear {
            phaseAppeared = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                withAnimation { phaseAppeared = true }
            }
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Phase 2: Terms
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    @State private var termsAppeared = false

    private func termsPhase(geo: GeometryProxy, isCompact: Bool, bottomPad: CGFloat) -> some View {
        let cardWidth = min(geo.size.width - 40, 360)
        let innerPad: CGFloat = isCompact ? 14 : 20

        return VStack(spacing: 0) {
            // ── Nav bar ──
            HStack {
                Button { goTo(.feature3) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 36, height: 36)
                        .background(
                            Circle()
                                .fill(.ultraThinMaterial.opacity(0.4))
                        )
                        .overlay(
                            Circle().stroke(.white.opacity(0.1), lineWidth: 0.5)
                        )
                }
                .buttonStyle(.plain)
                Spacer()
                stepLabel("4 / 4")
            }
            .padding(.horizontal, 20)
            .padding(.top, max(geo.safeAreaInsets.top, 44))

            Spacer()

            // ── Title ──
            VStack(alignment: .leading, spacing: 6) {
                Text(L.termsAgreementTitle)
                    .font(.custom("ZenKurenaido-Regular", size: isCompact ? 22 : 26))
                    .foregroundStyle(.white)
                Text(L.termsConfirmNote)
                    .font(.system(size: isCompact ? 13 : 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .frame(maxWidth: cardWidth, alignment: .leading)
            .padding(.horizontal, 28)
            .opacity(termsAppeared ? 1 : 0)
            .animation(.easeOut(duration: 0.4).delay(0.1), value: termsAppeared)
            // カードを更に上に寄せたので、タイトルもそれに合わせて上に
            // （ただし -92 だと上に詰まりすぎるので -78 で妥協）
            .offset(y: isCompact ? -78 : -62)

            Color.clear
                .frame(height: 0)

            // ── Terms card ──
            VStack(spacing: isCompact ? 10 : 14) {
                // Bullet points
                VStack(alignment: .leading, spacing: isCompact ? 6 : 8) {
                    bulletRow(L.bulletInappropriate)
                    bulletRow(L.bulletViolation)
                    bulletRow(L.bulletWidget)
                }

                // Legal links (horizontal)
                HStack(spacing: 8) {
                    Link(destination: URL(string: termsURL)!) {
                        compactLegalLink(L.readTerms, isCompact: isCompact)
                    }
                    Link(destination: URL(string: privacyURL)!) {
                        compactLegalLink(L.readPrivacy, isCompact: isCompact)
                    }
                }

                // Checkbox
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                        isChecked.toggle()
                    }
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(isChecked ? Color(red: 0.62, green: 0.78, blue: 1.0) : .white.opacity(0.12))
                                .frame(width: 28, height: 28)
                            Image(systemName: isChecked ? "checkmark" : "hand.tap.fill")
                                .font(.system(size: isChecked ? 13 : 12, weight: .bold))
                                .foregroundStyle(isChecked ? .black.opacity(0.85) : .white.opacity(0.88))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(isChecked ? L.agreed : L.tapToAgree)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(isChecked ? Color(red: 0.73, green: 0.86, blue: 1.0) : .white.opacity(0.72))
                                .opacity(isChecked ? 1 : (agreeHintPulse ? 1 : 0.28))
                            Text(L.agreeTerms)
                                .font(.system(size: isCompact ? 12 : 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.96))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, isCompact ? 12 : 14)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: isChecked
                                    ? [
                                        Color(red: 0.22, green: 0.34, blue: 0.52).opacity(0.9),
                                        Color(red: 0.15, green: 0.22, blue: 0.36).opacity(0.92)
                                    ]
                                    : [
                                        Color.white.opacity(0.12),
                                        Color.white.opacity(0.05)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(.white.opacity(isChecked ? 0.55 : (agreeHintPulse ? 0.7 : 0.16)), lineWidth: isChecked ? 1.4 : (agreeHintPulse ? 1.5 : 0.9))
                    )
                    .opacity(isChecked ? 1.0 : (agreeHintPulse ? 1.0 : 0.62))
                    .shadow(color: isChecked ? Color(red: 0.62, green: 0.78, blue: 1.0).opacity(0.28) : .clear, radius: 12, y: 4)
                    .shadow(color: !isChecked ? Color(red: 0.70, green: 0.84, blue: 1.0).opacity(agreeHintPulse ? 0.42 : 0.04) : .clear, radius: agreeHintPulse ? 24 : 6, y: 0)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, innerPad)
            .padding(.vertical, innerPad)
            .frame(width: cardWidth)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.ultraThinMaterial.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [.white.opacity(0.18), .white.opacity(0.06)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        lineWidth: 0.8
                    )
            )
            .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
            .opacity(termsAppeared ? 1 : 0)
            // SE3 ではカードが大きく CTA と被りがちなため、コンパクト時は
            // もう少し上に寄せて CTA との余白を確保する
            .offset(y: termsAppeared ? (isCompact ? -56 : -30) : 25)
            .animation(.easeOut(duration: 0.45).delay(0.15), value: termsAppeared)

            Spacer()
        }
        .overlay(alignment: .center) {
            Button {
                AnalyticsService.onboardingCompleted()
                withAnimation(.easeInOut(duration: 0.85)) {
                    dismissing = true
                    exitBlackOpacity = 1
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.92) {
                    TermsAgreementManager.setAgreed()
                    DailyReminderNotifications.configureDaily8PMReminder()
                    onAgree()
                }
            } label: {
                Text(L.agreeAndStart)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, isCompact ? 14 : 16)
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(
                                    isChecked
                                    ? LinearGradient(
                                        colors: [
                                            Color(red: 0.92, green: 0.96, blue: 1.0),
                                            Color.white,
                                            Color(red: 0.94, green: 0.95, blue: 1.0)
                                        ],
                                        startPoint: .topLeading, endPoint: .bottomTrailing
                                    )
                                    : LinearGradient(
                                        colors: [Color.white.opacity(0.15), Color.white.opacity(0.15)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing
                                    )
                                )
                        }
                    )
                    .foregroundColor(isChecked ? .black.opacity(0.85) : .white.opacity(0.35))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(.white.opacity(isChecked ? 0.6 : 0.08), lineWidth: isChecked ? 1 : 0.5)
                    )
                    .shadow(color: isChecked ? Color(red: 0.6, green: 0.75, blue: 1.0).opacity(0.35) : .clear, radius: 16, y: 4)
            }
            .disabled(!isChecked)
            .frame(width: onboardingCTAWidth(for: geo.size))
            .animation(.easeInOut(duration: 0.25), value: isChecked)
            .opacity(termsAppeared ? 1 : 0)
            .offset(y: onboardingCTAOffsetY(for: geo.size, isCompact: isCompact))
            .animation(.easeOut(duration: 0.4).delay(0.5), value: termsAppeared)
        }
        .onAppear {
            withAnimation { termsAppeared = true }
            exitBlackOpacity = 0
            agreeHintPulse = false
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                agreeHintPulse = true
            }
        }
    }

    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    // MARK: - Helpers
    // ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
    private func goTo(_ next: Phase) {
        phaseAppeared = false
        withAnimation(.easeInOut(duration: 0.4)) {
            phase = next
        }
    }

    // スワイプナビゲーション
    private static let phaseOrder: [Phase] = [.welcome, .feature1, .feature2, .feature3, .terms]

    private func swipeForward() {
        guard let idx = Self.phaseOrder.firstIndex(of: phase),
              idx + 1 < Self.phaseOrder.count else { return }
        goTo(Self.phaseOrder[idx + 1])
    }

    private func swipeBack() {
        guard let idx = Self.phaseOrder.firstIndex(of: phase),
              idx > 0 else { return }
        goTo(Self.phaseOrder[idx - 1])
    }

    private func ctaButton(label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.black.opacity(0.85))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.92, green: 0.96, blue: 1.0),
                                        Color.white,
                                        Color(red: 0.94, green: 0.95, blue: 1.0)
                                    ],
                                    startPoint: .topLeading, endPoint: .bottomTrailing
                                )
                            )
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(.white.opacity(0.6), lineWidth: 1)
                )
                .shadow(color: Color(red: 0.6, green: 0.75, blue: 1.0).opacity(0.35), radius: 16, y: 4)
                .shadow(color: .white.opacity(0.15), radius: 8, y: -2)
        }
    }

    private func stepLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.0)
            .foregroundStyle(.white.opacity(0.55))
    }

    @ViewBuilder
    private func bulletRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(0.50))
                .padding(.top, 3)
            Text(text)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func restartOnboardingBorderSweep() {
        onboardingBorderSweep = 0
        withAnimation(.linear(duration: 3.2).repeatForever(autoreverses: false)) {
            onboardingBorderSweep = 360
        }
    }

    private func startOnboardingAmbient() {
        guard onboardingAmbientPlayer == nil else {
            onboardingAmbientPlayer?.play()
            return
        }
        guard let url = Bundle.main.url(forResource: "泡の音", withExtension: "mp3") else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.volume = 0.05
            player.prepareToPlay()
            player.play()
            onboardingAmbientPlayer = player
        } catch {
            print("Onboarding ambient load error:", error)
        }
    }

    private func stopOnboardingAmbient() {
        onboardingAmbientPlayer?.stop()
        onboardingAmbientPlayer = nil
    }

    @ViewBuilder
    private func onboardingStepIndicator(step: Int) -> some View {
        HStack(spacing: 10) {
            ForEach(1...3, id: \.self) { index in
                ZStack {
                    Capsule()
                        .fill(.white.opacity(0.18))
                        .frame(width: 20, height: 6)

                    if index == step {
                        Capsule()
                            .fill(.white.opacity(0.9))
                            .frame(width: 20, height: 6)
                            .matchedGeometryEffect(id: "onboarding-step", in: onboardingIndicatorNamespace)
                    }
                }
                .frame(width: 20, height: 6)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: step)
    }

    private func onboardingCTAOffsetY(for size: CGSize, isCompact: Bool) -> CGFloat {
        // コンパクト画面（SE3 など height 667pt）ではパネル下のステップ
        // インジケーター（●●●●）と CTA が重なるため、大画面より少し下に寄せる
        let ratio: CGFloat = isCompact ? 0.32 : 0.245
        return size.height * ratio
    }

    private func onboardingCTAWidth(for size: CGSize) -> CGFloat {
        min(size.width - 56, 360)
    }


    private func compactLegalLink(_ text: String, isCompact: Bool) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: isCompact ? 11 : 11.5, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
            Image(systemName: "arrow.up.right")
                .font(.system(size: 8, weight: .bold))
        }
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: isCompact ? 44 : 48)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(0.08), lineWidth: 1)
        )
    }

    private var appIcon: some View {
        Group {
            if let image = appIconImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(0.14), .white.opacity(0.05)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
        }
        .frame(width: 72, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .white.opacity(0.08), radius: 16, y: 6)
    }

    private var appIconImage: UIImage? {
        let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let iconNames = primary?["CFBundleIconFiles"] as? [String]
        for name in (iconNames ?? []).reversed() {
            if let image = UIImage(named: name) { return image }
        }
        return nil
    }
}

// MARK: - 通報理由選択シート
struct ReportReasonSheet: View {
    let bubble: Bubble
    let onReport: (String) -> Void
    let onCancel: () -> Void

    private var reasons: [String] { L.reportReasons }

    var body: some View {
        NavigationView {
            List {
                Section {
                    ForEach(reasons, id: \.self) { reason in
                        Button {
                            onReport(reason)
                        } label: {
                            HStack {
                                Text(reason)
                                    .foregroundColor(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                } header: {
                    Text(L.selectReportReason)
                } footer: {
                    Text(L.reportFooter)
                        .font(.caption)
                }
            }
            .navigationTitle(L.reportTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.cancel) {
                        onCancel()
                    }
                }
            }
        }
    }
}

// MARK: - シンプルPaywallラッパー（サブスク情報付き）
struct PaywallViewWithTerms: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var premiumStatus: PremiumStatus

    private let privacyURL = URL(string: "https://appricot.jp/privacy-policy/")!
    private let termsURL = URL(string: "https://appricot.jp/%e5%88%a9%e7%94%a8%e8%a6%8f%e7%b4%84/")!

    @State private var packages: [Package] = []
    @State private var selectedPackageId: String?
    @State private var isLoading = true
    @State private var isPurchasing = false
    @State private var isRestoring = false
    @State private var errorMessage: String?

    private var selectedPackage: Package? {
        if let selectedPackageId {
            return packages.first(where: { $0.identifier == selectedPackageId })
        }
        return packages.first
    }

    private var heroTitle: String { L.paywallHeroTitle }
    private var restoreLabel: String { L.restorePurchases }
    private var loadingLabel: String { L.loadingPlans }
    private var noPlanLabel: String { L.noPlansAvailable }
    private var agreementNote: String { L.paywallAgreementNote }
    private var purchaseFailedLabel: String { L.purchaseFailed }
    private var restoreFailedLabel: String { L.restoreFailed }
    private var notSubscribedLabel: String { L.noActiveSubscription }

    private var featureRows: [(icon: String, title: String, subtitle: String)] {
        return [
            ("nosign", L.paywallFeatureAdFreeTitle, L.paywallFeatureAdFreeSubtitle),
            ("dial.low", L.paywallFeatureBubbleCountTitle, L.paywallFeatureBubbleCountSubtitle),
            ("photo.on.rectangle.angled", L.paywallFeatureBackgroundTitle, L.paywallFeatureBackgroundSubtitle),
            ("eye.slash", L.paywallFeatureFilterTitle, L.paywallFeatureFilterSubtitle),
            ("pencil.and.scribble", L.paywallFeatureEditTitle, L.paywallFeatureEditSubtitle)
        ]
    }

    @State private var heroAppear = false
    @State private var cardsAppear = false
    @State private var buttonsAppear = false

    var body: some View {
        GeometryReader { geo in
            let metrics = paywallMetrics(for: geo.size, safeAreaInsets: geo.safeAreaInsets)
            ZStack {
                paywallBackground
                    .ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: metrics.sectionSpacing) {
                        HStack {
                            Spacer()
                            Button {
                                SFXManager.shared.playMenuClose()
                                dismiss()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.7))
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.top, metrics.topPadding)

                        VStack(spacing: 2 * metrics.scale) {
                            Image(systemName: "crown.fill")
                                .font(.system(size: 20 * metrics.scale, weight: .light))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.55, green: 0.75, blue: 1.0),
                                            Color(red: 0.40, green: 0.55, blue: 0.95)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .shadow(color: Color(red: 0.45, green: 0.65, blue: 1.0).opacity(0.6), radius: 12, y: 2)

                            Text(heroTitle)
                                .font(paywallHeroFont(metrics.heroTitleSize))
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .lineSpacing(2 * metrics.scale)
                                .minimumScaleFactor(0.8)

                            Text(L.unlockFullExperience)
                                .font(paywallRegularFont(metrics.subtitleSize))
                                .foregroundStyle(.white.opacity(0.86))
                        }
                        .frame(maxWidth: .infinity)
                        .opacity(heroAppear ? 1 : 0)
                        .offset(y: heroAppear ? 0 : 15)

                        Group {
                            if metrics.useWideLayout {
                                HStack(alignment: .top, spacing: metrics.columnSpacing) {
                                    featureCard(metrics: metrics)
                                        .frame(maxWidth: .infinity, alignment: .topLeading)
                                        .opacity(cardsAppear ? 1 : 0)
                                        .offset(y: cardsAppear ? 0 : 20)

                                    packageSection(metrics: metrics)
                                        .frame(maxWidth: .infinity, alignment: .topLeading)
                                        .opacity(buttonsAppear ? 1 : 0)
                                        .offset(y: buttonsAppear ? 0 : 20)
                                }
                            } else {
                                VStack(spacing: metrics.sectionSpacing) {
                                    featureCard(metrics: metrics)
                                        .opacity(cardsAppear ? 1 : 0)
                                        .offset(y: cardsAppear ? 0 : 20)

                                    packageSection(metrics: metrics)
                                        .opacity(buttonsAppear ? 1 : 0)
                                        .offset(y: buttonsAppear ? 0 : 20)
                                }
                            }
                        }

                        purchaseButton(metrics: metrics)
                            .opacity(buttonsAppear ? 1 : 0)

                        Button {
                            restorePurchases()
                        } label: {
                            HStack(spacing: 6 * metrics.scale) {
                                if isRestoring { ProgressView().tint(.white) }
                                Text(restoreLabel)
                                    .font(paywallRegularFont(metrics.restoreSize))
                                    .foregroundStyle(.white.opacity(0.86))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4 * metrics.scale)
                        }
                        .buttonStyle(.plain)
                        .disabled(isPurchasing || isRestoring)
                        .opacity((isPurchasing || isRestoring) ? 0.4 : 1)

                        VStack(spacing: 3 * metrics.scale) {
                            Text(agreementNote)
                            Text(L.subscriptionAutoRenew)
                            Text(L.manageSubscription)
                        }
                        .font(paywallRegularFont(metrics.legalSize))
                        .foregroundColor(.white.opacity(0.82))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: metrics.contentWidth * 0.92)

                        HStack(spacing: 8 * metrics.scale) {
                            Link(L.privacyPolicy, destination: privacyURL)
                            Text("·").foregroundColor(.white.opacity(0.36))
                            Link(L.termsOfUse, destination: termsURL)
                        }
                        .font(paywallRegularFont(metrics.legalLinkSize))
                        .foregroundColor(.white.opacity(0.86))

                        if let errorMessage, !errorMessage.isEmpty {
                            Text(errorMessage)
                                .font(paywallRegularFont(metrics.restoreSize))
                                .foregroundStyle(.red.opacity(0.9))
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                    .frame(maxWidth: metrics.contentWidth)
                    .padding(.horizontal, metrics.outerHorizontalPadding)
                    .padding(.bottom, max(12, geo.safeAreaInsets.bottom + 8))
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .task { loadOfferings() }
        .onAppear {
            withAnimation(.easeOut(duration: 0.5).delay(0.1)) { heroAppear = true }
            withAnimation(.easeOut(duration: 0.5).delay(0.25)) { cardsAppear = true }
            withAnimation(.easeOut(duration: 0.5).delay(0.4)) { buttonsAppear = true }
            AnalyticsService.screenView("paywall")
        }
    }

    @ViewBuilder
    private var paywallBackground: some View {
        PremiumPaywallBackdrop()
    }

    @State private var featureShimmerAngle: Double = 0

    private func featureCard(metrics: PaywallMetrics) -> some View {
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: 14 * metrics.scale, alignment: .top),
            count: metrics.featureColumnCount
        )

        return LazyVGrid(columns: columns, alignment: .leading, spacing: 10 * metrics.scale) {
            ForEach(Array(featureRows.enumerated()), id: \.offset) { idx, row in
                HStack(alignment: .center, spacing: 14 * metrics.scale) {
                    Image(systemName: row.icon)
                        .font(.system(size: 15 * metrics.scale, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 28 * metrics.scale)
                    VStack(alignment: .leading, spacing: 1.5 * metrics.scale) {
                        Text(row.title)
                            .font(paywallBoldFont(metrics.featureTitleSize))
                            .foregroundStyle(.white)
                            .minimumScaleFactor(0.86)
                        Text(row.subtitle)
                            .font(paywallRegularFont(metrics.featureSubtitleSize))
                            .foregroundStyle(.white.opacity(0.88))
                            .minimumScaleFactor(0.82)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4 * metrics.scale)

                if metrics.featureColumnCount == 1, idx < featureRows.count - 1 {
                    Divider()
                        .overlay(.white.opacity(0.12))
                        .padding(.leading, 42 * metrics.scale)
                }
            }
        }
        .padding(.horizontal, 16 * metrics.scale)
        .padding(.vertical, 14 * metrics.scale)
        .background(
            RoundedRectangle(cornerRadius: 14 * metrics.scale, style: .continuous)
                .fill(.white.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14 * metrics.scale, style: .continuous)
                .stroke(.white.opacity(0.35), lineWidth: 0.8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14 * metrics.scale, style: .continuous)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .clear, location: 0.3),
                            .init(color: .white.opacity(0.9), location: 0.5),
                            .init(color: .clear, location: 0.7),
                            .init(color: .clear, location: 1.0),
                        ]),
                        center: .center,
                        angle: .degrees(featureShimmerAngle)
                    ),
                    lineWidth: 1.5
                )
                .blur(radius: 1)
        )
        .onAppear {
            withAnimation(.linear(duration: 3.0).repeatForever(autoreverses: false)) {
                featureShimmerAngle = 360
            }
        }
    }

    private let accentBlue = Color(red: 0.45, green: 0.65, blue: 1.0)

    private func packageSection(metrics: PaywallMetrics) -> some View {
        VStack(spacing: 8 * metrics.scale) {
            if isLoading {
                ProgressView(loadingLabel)
                    .tint(.white)
                    .font(paywallRegularFont(metrics.packageSubtitleSize))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10 * metrics.scale)
            } else if packages.isEmpty {
                Text(noPlanLabel)
                    .font(paywallRegularFont(metrics.packageSubtitleSize))
                    .foregroundStyle(.white.opacity(0.86))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10 * metrics.scale)
            } else {
                ForEach(packages, id: \.identifier) { pkg in
                    packageRow(pkg, metrics: metrics)
                }
            }
        }
    }

    private func packageRow(_ pkg: Package, metrics: PaywallMetrics) -> some View {
        let isSelected = pkg.identifier == selectedPackage?.identifier
        let isRecommended = pkg.packageType == .annual
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) {
                selectedPackageId = pkg.identifier
                errorMessage = nil
            }
        } label: {
            HStack(spacing: 12 * metrics.scale) {
                ZStack {
                    Circle()
                        .stroke(isSelected ? accentBlue : Color.white.opacity(0.25), lineWidth: 1.5)
                        .frame(width: 22 * metrics.scale, height: 22 * metrics.scale)
                    if isSelected {
                        Circle()
                            .fill(accentBlue)
                            .frame(width: 14 * metrics.scale, height: 14 * metrics.scale)
                    }
                }

                VStack(alignment: .leading, spacing: 2 * metrics.scale) {
                    HStack(spacing: 6 * metrics.scale) {
                        Text(packageTitle(for: pkg))
                            .font(paywallBoldFont(metrics.packageTitleSize))
                            .foregroundStyle(.white)
                            .minimumScaleFactor(0.82)
                        if isRecommended {
                            Text(L.best)
                                .font(.system(size: 9 * metrics.scale, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6 * metrics.scale)
                                .padding(.vertical, 2 * metrics.scale)
                                .background(
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [accentBlue, Color(red: 0.35, green: 0.50, blue: 0.95)],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                )
                        }
                    }
                    Text(packageSubtitle(for: pkg))
                        .font(paywallRegularFont(metrics.packageSubtitleSize))
                        .foregroundStyle(.white.opacity(0.84))
                        .minimumScaleFactor(0.8)
                }

                Spacer()

                Text(priceText(for: pkg))
                    .font(paywallBoldFont(metrics.packageTitleSize))
                    .foregroundStyle(isSelected ? accentBlue : .white.opacity(0.8))
                    .minimumScaleFactor(0.82)
            }
            .padding(.horizontal, 14 * metrics.scale)
            .padding(.vertical, 10 * metrics.scale)
            .background(
                RoundedRectangle(cornerRadius: 14 * metrics.scale, style: .continuous)
                    .fill(isSelected ? accentBlue.opacity(0.08) : .white.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14 * metrics.scale, style: .continuous)
                    .stroke(
                        isSelected ? accentBlue.opacity(0.6) : Color.white.opacity(0.1),
                        lineWidth: isSelected ? 1.2 : 0.8
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func purchaseButton(metrics: PaywallMetrics) -> some View {
        Button {
            purchaseSelectedPackage()
        } label: {
            HStack(spacing: 8 * metrics.scale) {
                if isPurchasing {
                    ProgressView().tint(.white)
                }
                Text(L.continueLabel)
                    .font(paywallBoldFont(metrics.purchaseButtonSize))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15 * metrics.scale)
            .background(
                RoundedRectangle(cornerRadius: 14 * metrics.scale, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.45, green: 0.65, blue: 1.0),
                                Color(red: 0.35, green: 0.50, blue: 0.90)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .shadow(color: Color(red: 0.45, green: 0.65, blue: 1.0).opacity(0.4), radius: 16, y: 4)
            )
        }
        .buttonStyle(.plain)
        .disabled(selectedPackage == nil || isLoading || isPurchasing || isRestoring)
        .opacity((selectedPackage == nil || isLoading || isPurchasing || isRestoring) ? 0.5 : 1)
    }

    private func paywallMetrics(for size: CGSize, safeAreaInsets: EdgeInsets) -> PaywallMetrics {
        let width = size.width
        let height = size.height

        let heightScale: CGFloat
        if height < 700 {
            heightScale = 0.76
        } else if height < 760 {
            heightScale = 0.84
        } else if height < 850 {
            heightScale = 0.92
        } else {
            heightScale = 1.0
        }

        let widthScale: CGFloat
        if width < 350 {
            widthScale = 0.9
        } else if width < 390 {
            widthScale = 0.96
        } else if width < 430 {
            widthScale = 1.0
        } else if width < 520 {
            widthScale = 1.06
        } else {
            widthScale = 1.12
        }

        let scale = min(heightScale, widthScale)
        let useWideLayout = width >= 520

        return PaywallMetrics(
            scale: scale,
            useWideLayout: useWideLayout,
            contentWidth: min(width - 32, useWideLayout ? 860 : 520),
            outerHorizontalPadding: useWideLayout ? 24 : 16,
            topPadding: max(2, safeAreaInsets.top),
            sectionSpacing: useWideLayout ? 14 * scale : 9 * scale,
            columnSpacing: 18 * scale,
            featureColumnCount: width >= 430 ? 2 : 1,
            heroTitleSize: (useWideLayout ? 22 : 19) * scale,
            subtitleSize: 11 * scale,
            featureTitleSize: (useWideLayout ? 14.5 : 14) * scale,
            featureSubtitleSize: 11 * scale,
            packageTitleSize: (useWideLayout ? 15.5 : 15) * scale,
            packageSubtitleSize: 11 * scale,
            purchaseButtonSize: 16 * scale,
            restoreSize: 11 * scale,
            legalSize: 8.7 * scale,
            legalLinkSize: 9 * scale
        )
    }

    private struct PaywallMetrics {
        let scale: CGFloat
        let useWideLayout: Bool
        let contentWidth: CGFloat
        let outerHorizontalPadding: CGFloat
        let topPadding: CGFloat
        let sectionSpacing: CGFloat
        let columnSpacing: CGFloat
        let featureColumnCount: Int
        let heroTitleSize: CGFloat
        let subtitleSize: CGFloat
        let featureTitleSize: CGFloat
        let featureSubtitleSize: CGFloat
        let packageTitleSize: CGFloat
        let packageSubtitleSize: CGFloat
        let purchaseButtonSize: CGFloat
        let restoreSize: CGFloat
        let legalSize: CGFloat
        let legalLinkSize: CGFloat
    }

    private func paywallHeroFont(_ size: CGFloat) -> Font {
        if L.prefersLatinTypography { return .custom("AvenirNext-DemiBold", size: size) }
        return .custom("ZenKurenaido-Regular", size: size)
    }

    private func paywallBoldFont(_ size: CGFloat) -> Font {
        if L.prefersLatinTypography { return .custom("AvenirNext-DemiBold", size: size) }
        return .custom("ZenMaruGothic-Medium", size: size)
    }

    private func paywallRegularFont(_ size: CGFloat) -> Font {
        if L.prefersLatinTypography { return .custom("AvenirNext-Regular", size: size) }
        return .custom("ZenKurenaido-Regular", size: size)
    }

    private func packageTitle(for package: Package) -> String {
        switch package.packageType {
        case .annual: return L.yearlyPlan
        case .monthly: return L.monthlyPlan
        case .weekly: return L.weeklyPlan
        case .lifetime: return L.lifetimePlan
        default: return package.storeProduct.localizedTitle
        }
    }

    private func packageSubtitle(for package: Package) -> String {
        switch package.packageType {
        case .annual: return L.yearlyPlanSubtitle
        case .monthly: return L.monthlyPlanSubtitle
        case .weekly: return L.weeklyPlanSubtitle
        case .lifetime: return L.lifetimePlanSubtitle
        default: return package.storeProduct.localizedDescription
        }
    }

    private func priceText(for package: Package) -> String {
        let unit: String
        if L.lang == .ja {
            switch package.packageType {
            case .annual: unit = "/年"
            case .monthly: unit = "/月"
            case .weekly: unit = "/週"
            default: unit = ""
            }
        } else {
            switch package.packageType {
            case .annual: unit = "/yr"
            case .monthly: unit = "/mo"
            case .weekly: unit = "/wk"
            default: unit = ""
            }
        }
        #if targetEnvironment(simulator)
        if L.lang == .ja, let simulatedJPY = simulatorJapanesePriceText(for: package) {
            return simulatedJPY + unit
        }
        #endif
        return package.storeProduct.localizedPriceString + unit
    }

    #if targetEnvironment(simulator)
    private func simulatorJapanesePriceText(for package: Package) -> String? {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.currencyCode = "JPY"
        formatter.maximumFractionDigits = 0
        formatter.minimumFractionDigits = 0

        let amount: NSNumber
        switch package.packageType {
        case .annual:
            amount = 3000
        case .monthly:
            amount = 300
        default:
            let price = package.storeProduct.price as NSDecimalNumber
            amount = price
        }
        return formatter.string(from: amount)
    }
    #endif

    private func loadOfferings() {
        isLoading = true
        errorMessage = nil
        Purchases.shared.getOfferings { offerings, error in
            DispatchQueue.main.async {
                isLoading = false
                if let error {
                    errorMessage = error.localizedDescription
                    return
                }
                guard let current = offerings?.current else {
                    packages = []
                    selectedPackageId = nil
                    return
                }

                let available = current.availablePackages
                packages = available
                if let annual = available.first(where: { $0.packageType == .annual }) {
                    selectedPackageId = annual.identifier
                } else {
                    selectedPackageId = available.first?.identifier
                }
            }
        }
    }

    private func purchaseSelectedPackage() {
        guard let pkg = selectedPackage else { return }
        isPurchasing = true
        errorMessage = nil

        Purchases.shared.purchase(package: pkg) { _, customerInfo, error, userCancelled in
            DispatchQueue.main.async {
                isPurchasing = false
                if userCancelled { return }
                if let error {
                    errorMessage = error.localizedDescription.isEmpty ? purchaseFailedLabel : error.localizedDescription
                    return
                }

                let isActive = customerInfo?.entitlements.all["premium"]?.isActive == true
                premiumStatus.refresh()
                if isActive {
                    dismiss()
                } else {
                    errorMessage = purchaseFailedLabel
                }
            }
        }
    }

    private func restorePurchases() {
        isRestoring = true
        errorMessage = nil

        Purchases.shared.restorePurchases { customerInfo, error in
            DispatchQueue.main.async {
                isRestoring = false
                if let error {
                    errorMessage = error.localizedDescription.isEmpty ? restoreFailedLabel : error.localizedDescription
                    return
                }

                let isActive = customerInfo?.entitlements.all["premium"]?.isActive == true
                premiumStatus.refresh()
                if isActive {
                    dismiss()
                } else {
                    errorMessage = notSubscribedLabel
                }
            }
        }
    }
}

// MARK: - 保存関数（Firestore）
private func saveBubbleToFirestore(_ bubble: Bubble, completion: ((String) -> Void)? = nil) {
    let db = Firestore.firestore()
    let ref = db.collection("bubbles").document()
    let currentUserId = UserManager.shared.userId
    #if DEBUG
    // ★ デバッグ: 投稿時のuserIdを確認
    print("💾 [投稿保存] userId=\(currentUserId), authUID=\(UserManager.shared.authUID ?? "nil"), firebaseUID=\(Auth.auth().currentUser?.uid ?? "nil")")
    #endif
    let doc: [String: Any] = [
        "message": bubble.message,
        "x": bubble.position.x,
        "y": bubble.position.y,
        "size": bubble.size,
        "timestamp": Timestamp(date: bubble.timestamp),
        "userId": currentUserId
    ]
    ref.setData(doc) { err in
        if let err = err { print("save error:", err) }
        completion?(ref.documentID)
    }
}

private func updateBubbleMessageInFirestore(docId: String, newMessage: String, completion: (() -> Void)? = nil) {
    Firestore.firestore().collection("bubbles").document(docId).updateData([
        "message": newMessage
    ]) { err in
        if let err = err { print("update error:", err) }
        completion?()
    }
}

private func deleteBubbleFromFirestore(docId: String, completion: (() -> Void)? = nil) {
    Firestore.firestore().collection("bubbles").document(docId).delete { err in
        if let err = err { print("delete error:", err) }
        completion?()
    }
}

// どこか App 起動時（AppDelegate.application(_:didFinishLaunching:) か @main App の init）で
final class GlobalWarmup {
    static func run() {
        let hosting = UIHostingController(rootView:
            VStack(spacing: 0) {
                TextEditor(text: .constant("A"))
                    .textInputAutocapitalization(.sentences)
                    .autocorrectionDisabled(false)
                    .frame(width: 1, height: 1)
                    .opacity(0.01)

                Text("Warmup").font(.system(size: 17, weight: .regular))
                Text("Warmup Bold").font(.system(size: 17, weight: .bold))

                SymbolWarmupView()
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
            }
        )
        hosting.view.isHidden = true
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?
            .rootViewController?
            .view.addSubview(hosting.view)

        UIImpactFeedbackGenerator(style: .light).prepare()
        SFXManager.shared.prime()

        DispatchQueue.main.async {
            hosting.view.removeFromSuperview()
        }
    }
}

struct SymbolWarmupView: View {
    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "xmark")
            Image(systemName: "keyboard.chevron.compact.down")
            Image(systemName: "bubble.middle.bottom.fill")
        }
        .opacity(0.01)
    }
}
import RevenueCat
// PaywallView を使うなら
import RevenueCatUI
// MARK: - エントリーポイント
@main
struct BubbleSNSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var premiumStatus = PremiumStatus()
    @AppStorage(DefaultsKey.appLanguage) private var appLanguage: String = AppLanguage.defaultLanguage.rawValue
    init() {
            Purchases.configure(withAPIKey: "appl_VTjvzwwnTQKjPunhuJKMLpxzCge")
        }
    var body: some Scene {
        WindowGroup {
            BubbleSNSView()
                .environment(
                    \.locale,
                    Locale(identifier: (AppLanguage.fromStored(appLanguage) ?? AppLanguage.defaultLanguage).localeIdentifier)
                )
                .onAppear {
                    AppAudioBootstrap.apply()
                    ensureAnonymousSignIn()
                    for family in UIFont.familyNames {
                        print("Family: \(family)")
                        for name in UIFont.fontNames(forFamilyName: family) {
                            print("  \(name)")
                        }
                    }
                }
                .onOpenURL { url in
#if DEBUG
                    // 検証用: water://setbg?type=horizon などで背景を切り替える
                    // （rawValue 直指定 or camelCase 短縮名を許容）
                    if url.host == "setbg",
                       let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                       let typeValue = comps.queryItems?.first(where: { $0.name == "type" })?.value {
                        // camelCase → snake_case rawValue への簡易マップ（打ちやすさのため）
                        let camelToRaw: [String: String] = [
                            "lonepath":     "lone_path",
                            "sunlitleaves": "sunlit_leaves",
                            "windmillhill": "windmill_hill",
                            "cherrymirror": "cherry_mirror",
                            "snowlamp":     "snow_lamp"
                        ]
                        let raw = camelToRaw[typeValue.lowercased()] ?? typeValue
                        NotificationCenter.default.post(name: .widgetSetBackground, object: nil, userInfo: ["raw": raw])
                        return
                    }
#endif
                    // ウィジェットタップ: water://widget?msg=... → アプリを開くだけ
                    print("[Widget] Opened from widget: \(url)")
                }
                .environmentObject(premiumStatus)
        }
    }
}

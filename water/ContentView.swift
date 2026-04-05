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
import FirebaseFirestore
import AVFoundation
import FirebaseAuth
import GoogleMobileAds
import WidgetKit
import NaturalLanguage
import Translation

private enum OverlayStyle {
    static let modalScrimOpacity: Double = 0.55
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
        Analytics.setUserID(UserManager.shared.userId)
        setAuthState(Auth.auth().currentUser == nil ? "anonymous" : "signed_in")
#if DEBUG
        debugLog("[Analytics] configure userId=\(UserManager.shared.userId)")
#endif
    }

    static func setUserID(_ id: String?) {
        Analytics.setUserID(id)
#if DEBUG
        debugLog("[Analytics] setUserID=\(id ?? "nil")")
#endif
    }

    static func setAuthState(_ state: String) {
        Analytics.setUserProperty(state, forName: "auth_state")
#if DEBUG
        debugLog("[Analytics] setAuthState=\(state)")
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
        content.title = "つぶやきバブル"
        content.body = "今日の気持ちを、そっと流してみませんか。"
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
            completion?(.failure(NSError(domain: "AppleAuth", code: -1, userInfo: [NSLocalizedDescriptionKey:"認証情報の取得に失敗しました。再度お試しください。"])))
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
                    userInfo: [NSLocalizedDescriptionKey: "サインインに失敗しました。ネットワーク接続を確認して再度お試しください。"]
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
            completion?(.failure(NSError(domain: "AppleAuth", code: -999, userInfo: [NSLocalizedDescriptionKey: "キャンセルされました"])))
            return
        }

        print("❌ [AppleAuth] 認証エラー: \(error.localizedDescription)")
        let userFriendlyError = NSError(
            domain: "AppleAuth",
            code: nsError.code,
            userInfo: [NSLocalizedDescriptionKey: "Apple IDでのサインインに失敗しました。再度お試しください。"]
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
                        userInfo: [NSLocalizedDescriptionKey: "Apple IDでのサインインに失敗しました。ネットワーク接続を確認して再度お試しください。"]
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
            onDone?(.failure(NSError(domain: "AppleAuth", code: -1, userInfo: [NSLocalizedDescriptionKey: "認証情報の取得に失敗しました。再度お試しください。"])))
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
                    userInfo: [NSLocalizedDescriptionKey: "サインインに失敗しました。ネットワーク接続を確認して再度お試しください。"]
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
            current.link(with: credential, completion: complete)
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
    @State private var hint: String = "新しいパスコード（4桁）"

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
    }

    private func onNext() {
        switch step {
        case .enter:
            step = .confirm(input)
            input = ""
            hint = "確認のためもう一度入力"
        case .confirm(let first):
            guard input == first else {
                input = ""
                hint = "一致しません。最初からやり直してください"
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
}

// MARK: - 言語設定
enum AppLanguage: String, CaseIterable, Identifiable {
    case ja = "ja"
    case en = "en"
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .ja: return "日本語"
        case .en: return "English"
        }
    }
    static var current: AppLanguage {
        if UserDefaults.standard.bool(forKey: DefaultsKey.appLanguageManuallySet),
           let saved = UserDefaults.standard.string(forKey: DefaultsKey.appLanguage) {
            return fromStored(saved) ?? .ja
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
        default:
            return AppLanguage(rawValue: normalized)
        }
    }

    static var deviceLanguage: AppLanguage {
        let preferred = Locale.preferredLanguages.first ?? "en"
        if preferred.hasPrefix("ja") { return .ja }
        return .en
    }
    static var defaultLanguage: AppLanguage {
        deviceLanguage
    }
}

// MARK: - ローカライズ文字列
enum L {
    static var lang: AppLanguage { AppLanguage.current }
    static var isEn: Bool { lang == .en }

    // ── 共通ボタン ──
    static var next: String { isEn ? "Next" : "次へ" }
    static var cancel: String { isEn ? "Cancel" : "キャンセル" }
    static var save: String { isEn ? "Save" : "保存" }
    static var delete: String { isEn ? "Delete" : "削除" }
    static var close: String { isEn ? "Close" : "閉じる" }
    static var ok: String { "OK" }
    static var remove: String { isEn ? "Remove" : "解除" }
    static var retry: String { isEn ? "Retry" : "再試行" }
    static var search: String { isEn ? "Search" : "検索" }
    static var edit: String { isEn ? "Edit" : "編集" }
    static var block: String { isEn ? "Block" : "ブロック" }

    // ── ロック画面 ──
    static var enterPasscode: String { isEn ? "Enter Passcode" : "パスコードを入力" }

    // ── 投稿画面 ──
    static var postPlaceholder: String { isEn ? "Write what's on your mind..." : "いま考えていることを書いてみよう…" }
    static var postButton: String { isEn ? "Whisper" : "つぶやく" }
    static var hideKeyboard: String { isEn ? "Hide keyboard" : "キーボードをしまう" }

    // ── 設定メニュー ──
    static var settingsTitle: String { isEn ? "Settings" : "設定 / SETUP" }
    static var appFeatures: String { isEn ? "App Features" : "アプリの機能" }
    static var language: String { isEn ? "Language" : "言語" }
    static var languageSubtitle: String { isEn ? "Switch display language" : "表示言語の切り替え" }
    static var languageDescription: String { isEn ? "Changes the display language of the app." : "アプリの表示言語を変更します。" }
    static var sound: String { isEn ? "Sound" : "サウンド" }
    static var soundSubtitle: String { isEn ? "BGM / SFX volume & mute" : "BGM / 効果音の音量・ミュート" }
    static var bgmVolume: String { isEn ? "BGM Volume" : "BGM 音量" }
    static var sfxVolume: String { isEn ? "SFX Volume" : "効果音 音量" }
    static var message: String { isEn ? "Message" : "メッセージ" }
    static var messageSubtitle: String { isEn ? "Speed & type sound" : "速度とタイプ音の高さ" }
    static var messageSpeed: String { isEn ? "Message Speed" : "メッセージ速度" }
    static var messageSpeedInstantNote: String { isEn ? "\"Instant\" displays full text at once without SFX." : "「即時」は効果音なしで全文を一瞬で表示します。" }
    static var typeSoundPitch: String { isEn ? "Type Sound Pitch" : "タイプ音の高さ" }
    static var typeSoundPitchNote: String { isEn ? "Choose your preferred click feel." : "低／高から好みのクリック感を選べます。" }
    static var displaySettings: String { isEn ? "Display" : "表示設定" }
    static var displaySettingsSubtitle: String { isEn ? "Adjust bubbles on screen" : "画面上のバブル数を調整" }
    static var maxBubbleCount: String { isEn ? "Max Bubble Count" : "バブル最大表示数" }
    static var maxBubbleCountFree: String { isEn ? "You can freely change the number of bubbles" : "バブルの個数を自由に変更できます" }
    static var maxBubbleCountPremium: String { isEn ? "A premium plan is required to change the bubble count." : "バブルの表示数を変更するには、プレミアムプランへの登録が必要です。" }
    static var bubblePeek: String { isEn ? "Bubble Peek (10 chars)" : "バブルチラ見え（10文字）" }
    static var bubblePeekNote: String { isEn ? "Show the first 10 characters inside bubbles." : "バブル内に冒頭10文字を表示します。" }
    static var profanityFilterEnable: String { isEn ? "Enable profanity filter" : "暴言・汚言フィルターを有効にする" }
    static var profanityFilterNote: String { isEn ? "When ON, posts with offensive language are hidden." : "ONにすると、不快な言葉を含む投稿が非表示になります" }
    static var profanityFilterPremium: String { isEn ? "A premium plan is required to enable the profanity filter." : "暴言・汚言フィルターを有効にするには、プレミアムプランへの登録が必要です。" }

    // ── セキュリティ ──
    static var security: String { isEn ? "Security" : "セキュリティ" }
    static var appLock: String { isEn ? "App Lock" : "アプリロック" }
    static var appLockSubtitle: String { isEn ? "Protect with passcode" : "パスコードで保護" }
    static var enableAppLock: String { isEn ? "Enable App Lock" : "アプリロックを有効化" }
    static var changePassword: String { isEn ? "Change Passcode" : "パスワードを変更" }

    // ── データ ──
    static var data: String { isEn ? "Data" : "データ" }
    static var dataManagement: String { isEn ? "Data Management" : "データ管理" }
    static var dataManagementSubtitle: String { isEn ? "Delete all memory & favorites" : "記憶・お気に入りの全削除" }
    static var resetDiary: String { isEn ? "Reset All Memory" : "記憶をオールリセット" }
    static var resetDiaryNote: String { isEn ? "Deletes all your posts and favorites. This cannot be undone." : "自分の投稿と「お気に入り」をすべて削除します。復元はできません。" }
    static var accountTransfer: String { isEn ? "Account & Data Transfer" : "アカウント・データ引き継ぎ" }
    static var accountTransferSubtitle: String { isEn ? "Linking status & device migration" : "連携状況と旧→新端末の移行" }

    // ── アプリについて ──
    static var aboutApp: String { isEn ? "About App" : "アプリについて" }
    static var appInfo: String { isEn ? "App Info" : "アプリ情報" }
    static var appName: String { isEn ? "App Name" : "アプリ名" }
    static var version: String { isEn ? "Version" : "バージョン" }
    static var supportLinks: String { isEn ? "Support & Links" : "サポート & リンク" }
    static var supportLinksSubtitle: String { isEn ? "Policy / Terms / Review / Contact" : "ポリシー / 規約 / レビュー / 連絡" }
    static var privacyPolicy: String { isEn ? "Privacy Policy" : "プライバシーポリシー" }
    static var termsOfUse: String { isEn ? "Terms of Use" : "利用規約" }
    static var writeReview: String { isEn ? "Write a Review" : "レビューを書く" }
    static var contactDeveloper: String { isEn ? "Contact Developer" : "開発者に連絡" }
    static var reportInappropriate: String { isEn ? "Report Inappropriate Content" : "不適切なコンテンツを報告" }
    static var developerContact: String { isEn ? "Developer Contact" : "開発者連絡先" }
    static var emailContact: String { "メール: contact@appricot.jp" }
    static var inappropriateContentNote: String { isEn ? "Inappropriate content will be handled within 24 hours." : "不適切なコンテンツは24時間以内に対応いたします" }

    // ── プレミアム ──
    static var premiumFeature: String { isEn ? "Premium Feature" : "プレミアム機能" }
    static var premiumPlan: String { isEn ? "Premium Plan" : "プレミアムプラン" }
    static var premiumDescription: String { isEn ? "No ads, all backgrounds, custom tags, and extras" : "この居場所に、静かな彩りと、自分だけのタグを" }
    static var viewPlan: String { isEn ? "View Plan" : "プランを見る" }
    static var subscribe: String { isEn ? "Subscribe" : "登録する" }
    static var premiumBgNote: String { isEn ? "A premium plan is required to use this background." : "こちらの背景に変更するには、プレミアムプランへの登録が必要です。" }
    static var editPremiumNote: String { isEn ? "Subscribe to a premium plan to use the edit feature." : "編集機能を使うにはプレミアムプランに登録してください。" }

    // ── アラート / 確認 ──
    static var confirm: String { isEn ? "Confirm" : "確認" }
    static var cannotUndo: String { isEn ? "This action cannot be undone." : "この操作は元に戻せません。" }
    static var removeLike: String { isEn ? "This will be removed from your favorites." : "お気に入りから外れます。" }
    static var deleteConfirm: String { isEn ? "Are you sure you want to delete everything?" : "本当にすべて削除しますか？" }
    static var deleteConfirmMessage: String { isEn ? "All your posts and favorites will be deleted. This cannot be undone." : "自分の投稿と、お気に入りの全件が削除されます。取り消しはできません。" }
    static var deleteFailed: String { isEn ? "Deletion Failed" : "削除に失敗しました" }
    static var notice: String { isEn ? "Notice" : "お知らせ" }

    // ── 通報 ──
    static var reportAccepted: String { isEn ? "Report Accepted" : "通報を受け付けました" }
    static var reportAcceptedMessage: String { isEn ? "Thank you for your report. We will review the content within 24 hours and take appropriate action. The post has been hidden from your view." : "ご報告ありがとうございます。24時間以内に内容を確認し、適切に対応いたします。該当の投稿はあなたの画面から非表示になりました。" }
    static var blockConfirm: String { isEn ? "Block this user?" : "ユーザーをブロックしますか？" }
    static var blockConfirmMessage: String { isEn ? "All posts from this user will be hidden. You can unblock from settings." : "このユーザーの投稿はすべて非表示になります。ブロックは設定画面から解除できます。" }
    static var reportTitle: String { isEn ? "Report" : "通報" }
    static var selectReportReason: String { isEn ? "Select a reason for reporting" : "通報理由を選択してください" }
    static var reportFooter: String { isEn ? "Reports will be reviewed within 24 hours. If a violation is confirmed, the content will be removed and the user may be suspended." : "通報内容は24時間以内に確認し、違反が確認された場合はコンテンツの削除およびユーザーの利用停止などの対応を行います。" }

    // ── 通報理由 ──
    static var reportReasons: [String] {
        isEn ? ["Spam / Advertising", "Abusive / Harassment", "Inappropriate Content", "Impersonation", "Other"]
              : ["スパム・広告", "暴言・誹謗中傷", "不適切なコンテンツ", "なりすまし", "その他"]
    }

    // ── バブルメニュー ──
    static var me: String { isEn ? "Me" : "自分" }
    static var unlike: String { isEn ? "Remove Favorite" : "お気に入り解除" }
    static var report: String { isEn ? "Report" : "通報する" }
    static var blockUser: String { isEn ? "Block this user" : "このユーザーをブロック" }
    static var hideThisPost: String { isEn ? "Hide this whisper" : "この投稿を非表示" }

    // ── 日記フィルター ──
    static var filterAll: String { isEn ? "All" : "すべて" }
    static var filterLiked: String { isEn ? "Favorites" : "お気に入り" }
    static var filterMine: String { isEn ? "Mine" : "自分" }
    static var filterMorning: String { isEn ? "Morning" : "朝" }
    static var filterDaytime: String { isEn ? "Day" : "昼" }
    static var filterEvening: String { isEn ? "Evening" : "夕方" }
    static var filterNight: String { isEn ? "Night" : "夜" }
    static var filterStatus: String { isEn ? "Trace" : "軌跡" }
    static var filterVillager: String { isEn ? "Villager" : "村人" }
    static var myPosts: String { isEn ? "My Whispers" : "自分の投稿" }
    static var givenLikes: String { isEn ? "Favorites" : "お気に入り数" }

    // ── 日記 / 村人 ──
    static var villagerWords: String { isEn ? "Villager's Words" : "村人からの一言" }
    static var noPostToday: String { isEn ? "You haven't posted anything today. If you have a thought, put it in a bubble and let it flow." : "今日はまだつぶやいていないようだね。何か思ったことがあったら、泡に乗せて流してごらん。" }
    static var failedToLoad: String { isEn ? "Failed to load" : "読み込めませんでした" }

    // ── アカウント ──
    static var appleLinked: String { isEn ? "Apple Linked" : "Apple連携済み" }
    static var notLinked: String { isEn ? "Not Linked" : "未連携" }
    static var transferNote: String { isEn ? "Sign in with the same Apple ID on another device to transfer your data." : "別の端末でも同じApple IDでサインインすると、データが引き継がれます" }
    static var signOut: String { isEn ? "Sign Out" : "サインアウト" }
    static var signedOut: String { isEn ? "Signed out successfully" : "サインアウトしました" }
    static var appleSignInNote: String { isEn ? "Sign in with Apple to transfer data when changing devices." : "Appleでサインインすると、機種変更時にデータを引き継げます" }
    static func appleLinkComplete(count: Int) -> String {
        isEn ? "Apple link complete!\n\(count) items transferred." : "Apple連携完了！\n\(count)件のデータを引き継ぎました"
    }

    // ── 利用規約画面 ──
    static var tapBubbleTitle: String { isEn ? "Bubbles drifting here\nare someone's whisper" : "漂うバブルは\n誰かのつぶやき" }
    static var tapBubbleSubtitle: String { isEn ? "Tap a bubble to peek at someone else's whisper." : "気になる泡をタップして他人のつぶやきを覗くこともできます。" }
    static var writeThoughtsTitle: String { isEn ? "Share what came to mind" : "自分の思ったことを\nつぶやく" }
    static var writeThoughtsSubtitle: String { isEn ? "Even a short line is enough." : "一言でも大丈夫です" }
    static var welcomeBubbleTitle: String { isEn ? "Welcome to\nWhisper Bubble" : "ようこそ、\nつぶやきバブルへ" }
    static var welcomeBubbleSubtitle: String { isEn ? "A place where fleeting thoughts drift softly." : "ふと思ったことを、やわらかく流せる場所です" }
    static var welcomeBubbleNote: String { isEn ? "No replies, no pressure, just small words floating by." : "返信も会話もありません。\nただ、小さな言葉が静かに漂います" }
    static var welcomeFeatureRead: String { isEn ? "Read drifting whispers" : "流れてくる言葉を読む" }
    static var welcomeFeatureWrite: String { isEn ? "Drop your own thought" : "自分の気持ちもそっと流す" }
    static var welcomeFeatureCalm: String { isEn ? "Stay in a calm space" : "静かな空気のまま過ごせる" }
    static var termsAgreementTitle: String { isEn ? "Terms of Use Agreement" : "利用規約への同意" }
    static var termsConfirmNote: String { isEn ? "Please confirm the following before use" : "ご利用前に以下をご確認ください" }
    static var bulletInappropriate: String { isEn ? "Inappropriate content and abusive language are prohibited" : "不適切なコンテンツや暴言は禁止です" }
    static var bulletViolation: String { isEn ? "Violating content may be removed" : "違反コンテンツは削除される場合があります" }
    static var bulletWidget: String { isEn ? "Widget is available: add it from Home Screen customization." : "ウィジェット対応です。ホーム画面のカスタマイズから追加できます。" }
    static var readTerms: String { isEn ? "Terms of Use" : "利用規約" }
    static var readPrivacy: String { isEn ? "Privacy Policy" : "プライバシーポリシー" }
    static var agreeTerms: String { isEn ? "I agree to the Terms of Use and Privacy Policy" : "利用規約とプライバシーポリシーに同意します" }
    static var agreeAndStart: String { isEn ? "Agree and Start" : "同意して始める" }
    static var beginButton: String { isEn ? "Begin" : "はじめる" }
    static var noReplyNote: String { isEn ? "No replies or conversations — just quiet whispers." : "返信も会話もない、静かな場所" }

    // ── Onboarding Feature Details ──
    static var featureReadTitle: String { isEn ? "Read drifting whispers" : "流れてくる言葉を読む" }
    static var featureReadDesc: String { isEn ? "Anonymous thoughts drift across the screen like bubbles in water. You can simply watch them float by, or pop one to save it." : "匿名のつぶやきが泡のように画面を漂います。\nただ眺めるだけでも、気になる泡をタップして\n記憶に残すこともできます。" }
    static var featureWriteTitle: String { isEn ? "Drop your own thought" : "自分の気持ちもそっと流す" }
    static var featureWriteDesc: String { isEn ? "Write whatever is on your mind and let it flow. No followers, no likes — just your quiet whisper joining the stream." : "今の気持ちを書いて、そっと流す。\nフォロワーも「いいね」もない。\nあなたの言葉がただ静かに漂うだけ。" }
    static var featureMemoryTitle: String { isEn ? "Your bubbles live on" : "あなたの泡は記憶に残る" }
    static var featureMemoryDesc: String { isEn ? "Every bubble you post or favorite from others is kept in your Memory page. Look back anytime — like flipping through a quiet diary only you can read." : "流した泡や、お気に入りの泡は\n「記憶」にそっと残ります。\nいつでも読み返せる、自分だけの静かな日記。" }

    // ── Paywall ──
    static var subscriptionAutoRenew: String { isEn ? "Subscriptions auto-renew unless cancelled at least 24 hours before the end of the period. Payment is charged to your Apple ID." : "サブスクリプションは期間終了の24時間前までに解約しない限り自動更新されます。お支払いはApple IDに請求されます。" }
    static var manageSubscription: String { isEn ? "Manage/Cancel: Settings → [Your Name] → Subscriptions" : "管理・解約: 設定 → [自分の名前] → サブスクリプション" }

    // ── パスコード設定 ──
    static var passcodeSetup: String { isEn ? "Passcode Setup" : "パスコード設定" }
    static var editPost: String { isEn ? "Edit Whisper" : "投稿を編集" }

    // ── 統計 ──
    static var postTimeDistribution: String { isEn ? "Whisper Time Distribution" : "つぶやいた時間の分布" }
    static var postDays: String { isEn ? "Days Whispered" : "つぶやいた日数" }

    // ── ウィンドウタイトル ──
    static var memoryTitle: String { isEn ? "Memory" : "記憶 / Memory" }
    static var designTitle: String { isEn ? "Design" : "デザイン / Design" }
    static var postWindowTitle: String { isEn ? "Whisper" : "つぶやき/Whisper" }

    // ── 自分の投稿ラベル ──
    static var myPost: String { isEn ? "Your whisper" : "自分の投稿" }

    // ── 空状態 ──
    static var noPosts: String { isEn ? "No whispers yet" : "まだつぶやきがありません" }
    static var noPostsSubtitle: String { isEn ? "Try sharing your first whisper" : "最初のつぶやきを投稿してみましょう" }

    // ── アクセシビリティ ──
    static var accessClose: String { isEn ? "Close" : "閉じる" }
    static var accessBubble: String { isEn ? "Whisper bubble" : "つぶやきバブル" }

    // ── Chrome ラベル ──
    static var chromePost: String { isEn ? "Whisper" : "つぶやく" }
    static var chromeDiary: String { isEn ? "Memory" : "記憶" }
    static var chromeDesign: String { isEn ? "Design" : "デザイン" }
    static var chromeSettings: String { isEn ? "Settings" : "設定" }

    // ── カスタマイズメニュー ──
    static var bubbleShape: String { isEn ? "Bubble Shape" : "バブルの形" }
    static var themeColor: String { isEn ? "Theme Color" : "テーマカラー" }
    static var bubbleColor: String { isEn ? "Bubble Color" : "バブルの色" }
    static var backgroundDesign: String { isEn ? "Background Design" : "背景デザイン" }

    // ── 背景プレビュー ──
    static var previewNote: String { isEn ? "Preview (background changes with time of day)" : "プレビュー（現実時間に合わせて背景が変化します）" }
    static var phaseMorning: String { isEn ? "AM" : "朝" }
    static var phaseDay: String { isEn ? "PM" : "昼" }
    static var phaseEvening: String { isEn ? "Eve" : "夕" }
    static var phaseNight: String { isEn ? "Night" : "夜" }
    static var binMorning: String { isEn ? "Morning(5-10)" : "朝(5-10)" }
    static var binDay: String { isEn ? "Day(10-16)" : "昼(10-16)" }
    static var binEvening: String { isEn ? "Eve(16-19)" : "夕(16-19)" }
    static var binNight: String { isEn ? "Night(19-5)" : "夜(19-5)" }

    // ── MessageSpeed labels ──
    static var speedSlow: String { isEn ? "Slow" : "遅い" }
    static var speedNormal: String { isEn ? "Normal" : "普通" }
    static var speedFast: String { isEn ? "Fast" : "速い" }
    static var speedInstant: String { isEn ? "Instant" : "即時" }

    // ── MessageTone labels ──
    static var toneLow: String { isEn ? "Low" : "低" }
    static var toneHigh: String { isEn ? "High" : "高" }

    // ── 時間帯フレーズ ──
    static var phrasesByPhase: [String: [String]] {
        if isEn {
            return [
                "morning": [
                    "May the morning\nlight be kind",
                    "A soft beginning\nfor your heart",
                    "May this hour feel\nclear and calm",
                    "Gentle light,\ngentle thoughts",
                    "May your pace\nstay your own",
                    "A quiet start,\nlike still water",
                    "May small hope\nfind you",
                    "Let this morning\nopen softly"
                ],
                "daytime": [
                    "May this time\nflow gently",
                    "One quiet step\nat a time",
                    "May your thoughts\nstay clear",
                    "A little calm in the\nmiddle of today",
                    "May your heart\nfeel unhurried",
                    "Soft light,\nsteady breath",
                    "May this moment\nbe kind",
                    "A peaceful rhythm\nfor now"
                ],
                "evening": [
                    "May this light turn\nwarm and soft",
                    "A gentle color\nfor this hour",
                    "May your mind\nsettle lightly",
                    "Let this time\nbecome quiet",
                    "May calm gather\naround you",
                    "A soft pause in the\nfading light",
                    "May this moment\nfeel warm",
                    "Quiet comfort\nfor now"
                ],
                "night": [
                    "May the night\nhold you gently",
                    "A quiet sky for\nquiet thoughts",
                    "May this hour\nfeel peaceful",
                    "Soft darkness,\ngentle calm",
                    "May your heart rest\nin stillness",
                    "A little silence,\na little ease",
                    "May this night\nstay kind",
                    "Quiet and gentle,\njust for now"
                ]
            ]
        } else {
            return [
                "morning": [
                    "朝の光がやさしく\n届きますように",
                    "やわらかな始まりに\nなりますように",
                    "心がすっと\n整いますように",
                    "静かな希望がそばに\nありますように",
                    "あなたのリズムで\n大丈夫",
                    "今日がそっと\n開きますように",
                    "澄んだ空気に\n包まれますように",
                    "小さな安心で\n始まりますように"
                ],
                "daytime": [
                    "この時間がやさしく\n流れますように",
                    "ひとつずつ、穏やかに\n進めますように",
                    "心に静かな余白が\nありますように",
                    "いまこの瞬間が軽やかで\nありますように",
                    "気持ちがふっと\nほどけますように",
                    "ひとつずつ\n進んでいこう",
                    "やわらかな呼吸で\nいられますように",
                    "小さな安らぎが\n見つかりますように"
                ],
                "evening": [
                    "このひとときが温かく\nありますように",
                    "心が静かに\n整っていきますように",
                    "やわらかな余韻に\n包まれますように",
                    "気持ちが少し軽く\nなりますように",
                    "そっと安らぐ時間に\nなりますように",
                    "穏やかな色合いで\nありますように",
                    "いまに、\nやさしい静けさを"
                ],
                "night": [
                    "夜の静けさがやさしく\n寄り添いますように",
                    "穏やかな空気に\n包まれますように",
                    "心に静かな灯りが\nありますように",
                    "やわらかな余白が\n生まれますように",
                    "この時間に安らぎが\nありますように",
                    "気持ちがそっと\nほどけますように",
                    "静かな安心が\n続きますように",
                    "今夜も穏やかで\nありますように"
                ]
            ]
        }
    }

    // ── 初期メッセージ ──
    static var initialMessages: [String] {
        if isEn {
            return [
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
        } else {
            return [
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
            ]
        }
    }

    // ── フィルター設定 ──
    static var filterSettingsTitle: String { isEn ? "Filter" : "フィルター設定" }
    static var filterSettingsSubtitle: String { isEn ? "Control display of offensive words" : "暴言・汚言の表示を制御" }

    // ── 日付フォーマット ──
    static var dateLocaleId: String { isEn ? "en_US" : "ja_JP" }
    static var dateFormat: String { isEn ? "MMM d, yyyy (E) HH:mm" : "yyyy年M月d日(E) HH:mm" }
    static var timeFormat: String { isEn ? "h:mm a" : "HH:mm" }
    static var dayTitleFormat: String { isEn ? "MMMM d, yyyy (E)" : "yyyy年 M月 d日(E)" }
}

enum AudioPrefs {
    private static let ud = UserDefaults.standard

    static var bgmVolume: Float {
        get { ud.object(forKey: DefaultsKey.bgmVolume) as? Float ?? 0.2 }
        set { ud.set(newValue, forKey: DefaultsKey.bgmVolume) }
    }
    static var sfxVolume: Float {
        get { ud.object(forKey: DefaultsKey.sfxVolume) as? Float ?? 0.2 }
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
                DefaultsKey.bgmVolume: 0.2,
                DefaultsKey.sfxVolume: 0.2,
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

enum BubbleTag: String, CaseIterable, Codable, Hashable, Identifiable {
    case happy
    case sad
    case anger
    case fun
    case tired
    case hazy
    case wish

    var id: String { rawValue }

    var label: String {
        if L.isEn {
            switch self {
            case .happy: return "Joy"
            case .sad: return "Sad"
            case .anger: return "Anger"
            case .fun: return "Fun"
            case .tired: return "Tired"
            case .hazy: return "Hazy"
            case .wish: return "Wish"
            }
        } else {
            switch self {
            case .happy: return "うれしい"
            case .sad: return "かなしい"
            case .anger: return "いかり"
            case .fun: return "たのしい"
            case .tired: return "つかれた"
            case .hazy: return "もやもや"
            case .wish: return "ねがい"
            }
        }
    }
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
    var tags: [BubbleTag] = []
    var privateTags: [String] = []
}
// 安定キーを追加
extension Bubble {
    var stableKey: String { docId ?? id.uuidString }
}

final class PrivateTagStore: ObservableObject {
    static let shared = PrivateTagStore()

    @Published private(set) var library: [String] = []
    @Published private(set) var bubbleTagsByDocId: [String: [String]] = [:]

    private let libraryKey = "private_custom_tag_library_v1"
    private let mappingKey = "private_custom_tag_mapping_v1"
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
        if !library.contains(normalized) {
            library.append(normalized)
            persist()
            syncLibraryToCloudIfPossible()
        }
        return normalized
    }

    func removeFromLibrary(_ tag: String) {
        library.removeAll { $0 == tag }
        for key in bubbleTagsByDocId.keys {
            let filtered = (bubbleTagsByDocId[key] ?? []).filter { $0 != tag }
            if filtered.isEmpty {
                bubbleTagsByDocId.removeValue(forKey: key)
            } else {
                bubbleTagsByDocId[key] = filtered
            }
        }
        persist()
        syncLibraryToCloudIfPossible()
        for docId in bubbleTagsByDocId.keys {
            syncTagsToCloudIfPossible(docId: docId)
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
        if cleaned.isEmpty {
            bubbleTagsByDocId.removeValue(forKey: docId)
        } else {
            bubbleTagsByDocId[docId] = cleaned
            for tag in cleaned where !library.contains(tag) {
                library.append(tag)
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
    }

    private func persist() {
        let defaults = UserDefaults.standard
        defaults.set(library, forKey: libraryKey)
        defaults.set(bubbleTagsByDocId, forKey: mappingKey)
    }

    private func currentUID() -> String? {
        let uid = UserManager.shared.authUID
        return uid?.isEmpty == false ? uid : nil
    }

    private func syncWithCloudIfPossible() {
        guard let uid = currentUID() else { return }
        let db = Firestore.firestore()
        let libraryRef = db.collection("users").document(uid).collection("private_tag_meta").document("library")
        libraryRef.getDocument { [weak self] snap, _ in
            guard let self else { return }
            let remoteLibrary = (snap?.data()?["tags"] as? [String]) ?? []
            let mergedLibrary = self.dedupe(self.library + remoteLibrary)
            if mergedLibrary != self.library {
                DispatchQueue.main.async {
                    self.library = mergedLibrary
                    self.persist()
                }
            }
            self.syncLibraryToCloudIfPossible()
        }

        db.collection("users").document(uid).collection("private_tag_links").getDocuments { [weak self] snap, _ in
            guard let self, let documents = snap?.documents else { return }
            var mergedMap = self.bubbleTagsByDocId
            for doc in documents {
                let remoteTags = self.dedupe(((doc.data()["tags"] as? [String]) ?? []).compactMap(self.normalize))
                if remoteTags.isEmpty { continue }
                let localTags = mergedMap[doc.documentID] ?? []
                mergedMap[doc.documentID] = self.dedupe(localTags + remoteTags)
            }
            DispatchQueue.main.async {
                self.bubbleTagsByDocId = mergedMap
                self.persist()
            }
            for docId in self.bubbleTagsByDocId.keys {
                self.syncTagsToCloudIfPossible(docId: docId)
            }
        }
    }

    private func syncLibraryToCloudIfPossible() {
        guard let uid = currentUID() else { return }
        let db = Firestore.firestore()
        let ref = db.collection("users").document(uid).collection("private_tag_meta").document("library")
        ref.setData(["tags": library], merge: true)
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
    let isEn = L.isEn

    // 1時間以内
    if minutes < 1       { return isEn ? "Just now"      : "たった今" }
    if minutes < 10      { return isEn ? "A few min ago"  : "数分前" }
    if minutes < 30      { return isEn ? "10 min ago"     : "10分前" }
    if minutes < 60      { return isEn ? "30 min ago"     : "30分前" }

    // 当日
    if hours < 2         { return isEn ? "1 hour ago"     : "1時間前" }
    if hours < 4         { return isEn ? "2 hours ago"    : "2時間前" }
    if hours < 8         { return isEn ? "4 hours ago"    : "4時間前" }
    if hours < 24        { return isEn ? "Today"          : "今日" }

    // 過去
    let calendar = Calendar.current
    let dayDiff = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
    if dayDiff <= 1      { return isEn ? "Yesterday"      : "昨日" }
    if dayDiff <= 6      { return isEn ? "\(dayDiff) days ago" : "\(dayDiff)日前" }
    if dayDiff <= 9      { return isEn ? "1 week ago"     : "1週間前" }
    return isEn ? "Over a week ago" : "1週間以上前"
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
    case sunset = "海岸"
    case forest = "森"
    case stars = "大空"
    case desert = "砂漠"
    case city = "町"
    case seafloor = "海底"
    case sakura = "桜"
    case snowycity = "雪の町"
    case beach = "浜辺"         // 🌊 追加
    case urban = "都会"         // 🏙️ 追加

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sunset:    return L.isEn ? "Coast"      : "海岸"
        case .forest:    return L.isEn ? "Forest"     : "森"
        case .stars:     return L.isEn ? "Sky"        : "大空"
        case .desert:    return L.isEn ? "Desert"     : "砂漠"
        case .city:      return L.isEn ? "Town"       : "町"
        case .seafloor:  return L.isEn ? "Seafloor"   : "海底"
        case .sakura:    return L.isEn ? "Sakura"     : "桜"
        case .snowycity: return L.isEn ? "Snowy Town" : "雪の町"
        case .beach:     return L.isEn ? "Beach"      : "浜辺"
        case .urban:     return L.isEn ? "Urban"      : "都会"
        }
    }

    var icon: String {
        switch self {
        case .forest:     return "leaf"
        case .sakura:     return "tree.fill"
        case .seafloor:   return "water.waves"
        case .desert:     return "sun.max"
        case .sunset:     return "sunset"
        case .snowycity:  return "snow"
        case .stars:      return "star"
        case .city:       return "house"
        case .beach:      return "sunset"           // 🆕 浜辺のアイコン
        case .urban:      return "building.2.fill"    // 🆕 都会のアイコン
        }
    }
}

extension BackgroundType {
    var bgmFileName: String? {
        switch self {
        case .forest:     return "bgm_forest"
        case .sakura:     return "bgm_cave"
        case .seafloor:   return "bgm_seafloor"
        case .desert:     return "bgm_desert"
        case .sunset:     return "bgm_sunset"
        case .stars:      return "bgm_stars"
        case .snowycity:  return "bgm_snowycity"
        case .city:       return "bgm_city"
        case .beach:      return "bgm_beach"       // 🆕
        case .urban:      return "bgm_urban"       // 🆕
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
    private let outputCeiling: Float = 0.25
    private let volumeCurveExponent: Float = 1.85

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
    private let outputCeiling: Float = 0.25
    private let volumeCurveExponent: Float = 1.85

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
    var volume: Float = 0.2 {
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
        switch self {
        case .glossyBubble: return L.isEn ? "Bubble"    : "バブル"
        case .simpleBubble: return L.isEn ? "Round"     : "丸型"
        case .speechBubble: return L.isEn ? "Speech"    : "吹き出し"
        case .heart:        return L.isEn ? "Heart"     : "ハート"
        case .star:         return L.isEn ? "Star"      : "星型"
        case .snowflake:    return L.isEn ? "Snowflake" : "雪の結晶"
        }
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
        switch self {
        case .pastelBlue:   return L.isEn ? "Sky Blue"  : "スカイブルー"
        case .pastelPink:   return L.isEn ? "Pink"      : "ピンク"
        case .pastelPurple: return L.isEn ? "Lavender"  : "ラベンダー"
        case .pastelGreen:  return L.isEn ? "Mint"      : "ミント"
        case .pastelOrange: return L.isEn ? "Peach"     : "ピーチ"
        case .pastelYellow: return L.isEn ? "Lemon"     : "レモン"
        case .pastelRed:    return L.isEn ? "Cherry"    : "チェリー"
        case .pastelMint:   return L.isEn ? "Turquoise" : "ターコイズ"
        case .pastelTeal:   return L.isEn ? "Emerald"   : "エメラルド"
        case .pastelGray:   return L.isEn ? "Gray"      : "グレー"
        case .pastelBeige:  return L.isEn ? "Beige"     : "ベージュ"
        case .pastelNavy:   return L.isEn ? "Navy"      : "ネイビー"
        case .pastelCoral:  return L.isEn ? "Coral"     : "コーラル"
        case .pastelOlive:  return L.isEn ? "Olive"     : "オリーブ"
        case .black:        return L.isEn ? "Black"     : "ブラック"
        case .white:        return L.isEn ? "White"     : "ホワイト"
        }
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
    var onCancel: () -> Void
    var onSave: () -> Void

    private let maxChars = 280

    var body: some View {
        NavigationView {
            VStack(spacing: 12) {
                TextEditor(text: $text)
                    .frame(minHeight: 180)
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 16).fill(Color(.systemBackground))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16).strokeBorder(.separator, lineWidth: 1)
                    )
                    .onChange(of: text) { _, new in
                        if new.count > maxChars { text = String(new.prefix(maxChars)) }
                    }
                    .padding(.horizontal)

                HStack {
                    Text("\(text.count)/\(maxChars)")
                        .font(.footnote)
                        .foregroundStyle(text.count >= maxChars ? .red : .secondary)
                    Spacer()
                }
                .padding(.horizontal)

                Spacer()
            }
            .navigationTitle(L.editPost)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.cancel, action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.save, action: onSave).bold()
                }
            }
        }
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
            print("🐛 [Dash] onAppear  uid=\(UserManager.shared.userId)  myPostCount=\(my)  givenLikesCount=\(liked)  total=\(bubbles.count)")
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
    var onEdited: ((Bubble, String) -> Void)? = nil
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
    @State private var selectedTagFilters: Set<BubbleTag> = []
    @State private var selectedPrivateTagFilters: Set<String> = []
    @State private var draggedDiaryPrivateTag: String?
    private let diaryPageSize: Int = 120
    var hasMoreRemoteRows: Bool = false
    var isLoadingRemoteRows: Bool = false
    var onLoadMoreRemote: (() -> Void)? = nil
    @StateObject private var privateTagStore = PrivateTagStore.shared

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
        onEdited: ((Bubble, String) -> Void)? = nil,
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
            guard !selectedTagFilters.isEmpty || !selectedPrivateTagFilters.isEmpty else { return textFiltered }
            return textFiltered.filter { bubble in
                let hasPublic = !selectedTagFilters.isEmpty && !Set(bubble.tags).isDisjoint(with: selectedTagFilters)
                let hasPrivate = !selectedPrivateTagFilters.isEmpty && !Set(bubble.privateTags).isDisjoint(with: selectedPrivateTagFilters)
                return hasPublic || hasPrivate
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
                } else {
                    showSubscribeAlert = true
                }
            } : nil,
            onDelete: isMine ? {
                confirmAction = .delete(b)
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
            RPGBackdrop()
                .brightness(0.06)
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
                        diaryDaytimeSunbeam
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

    var body: some View {
        AnyView(diaryReactiveLayer)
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
        .sheet(item: $editTarget) { target in
            EditBubbleSheet(
                text: $editText,
                onCancel: { editTarget = nil },
                onSave: {
                    guard let id = target.docId else { editTarget = nil; return }
                    let newText = editText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !newText.isEmpty else { editTarget = nil; return }

                    FirestoreService.updateMessage(docId: id, newMessage: newText) { result in
                        switch result {
                        case .success:
                            onEdited?(target, newText)
                            editTarget = nil
                        case .failure(let err):
                            print("update error:", err)
                            editTarget = nil
                        }
                    }
                }
            )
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
            .onChange(of: bubbles) { _, _ in refreshGroupedCache() }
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
            .onChange(of: selectedPrivateTagFilters) { _, _ in
                resetDiaryPaging()
                refreshGroupedCache()
            }
            .onChange(of: privateTagStore.bubbleTagsByDocId) { _, _ in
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
                // ビネット（四隅を暗く）
                RadialGradient(
                    colors: [.clear, Color.black.opacity(0.32)],
                    center: .init(x: 0.5, y: 0.30),
                    startRadius: 80,
                    endRadius: 500
                )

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
                Color.black.opacity(0.23)
                LinearGradient(
                    colors: [
                        Color(red: 0.06, green: 0.09, blue: 0.17).opacity(0.26),
                        Color(red: 0.03, green: 0.04, blue: 0.10).opacity(0.20),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
                // 電灯の光（上からぼんやり）
                RadialGradient(
                    colors: [
                        Color(red: 0.95, green: 0.80, blue: 0.55).opacity(0.18),
                        Color(red: 0.82, green: 0.66, blue: 0.42).opacity(0.07),
                        .clear
                    ],
                    center: .init(x: 0.5, y: 0.0),
                    startRadius: 10,
                    endRadius: 480
                )
                // ビネット
                RadialGradient(
                    colors: [.clear, Color.black.opacity(0.24)],
                    center: .init(x: 0.5, y: 0.22),
                    startRadius: 120,
                    endRadius: 600
                )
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
            EmptyView()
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

                // 光の領域（sunbeam と同じパラメータから算出）
                let halfBeam: CGFloat = 0.15
                let botCenter = beamSeedX - beamSeedTilt
                let topL  = max(0, beamSeedX - halfBeam)
                let topR  = min(1, beamSeedX + halfBeam)
                let botL  = max(0, botCenter - halfBeam * 1.3)
                let botR  = min(1, botCenter + halfBeam * 1.3)

                let count = 50
                for i in 0..<count {
                    let seed = Double(i) / Double(count)
                    let speed = 0.04 + seed.truncatingRemainder(dividingBy: 0.13)
                    let pSize: CGFloat = CGFloat(1.0 + sin(seed * 47) * 1.4 + 0.8)

                    // 上から下へゆっくり落下（各粒子ごとに速度差）
                    let rawY = (seed + t * speed * 0.10).truncatingRemainder(dividingBy: 1.0)
                    let yPos = rawY * h * 1.2 - h * 0.1

                    // 光の台形内のX範囲を補間
                    let progress = rawY
                    let leftEdge  = topL + (botL - topL) * progress
                    let rightEdge = topR + (botR - topR) * progress
                    // シード値で光の幅内に分布
                    let xRatio = (sin(seed * 73.0 + 0.5) * 0.5 + 0.5)
                    let sway = sin(t * speed * 1.8 + seed * 50) * w * 0.025
                    let xPos = (leftEdge + (rightEdge - leftEdge) * xRatio) * w + sway

                    // 明滅（ゆっくりしたsin波で自然に）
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
            return (1.0, [])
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
                let topGlowAlpha = 0.08 + beat * 0.07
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
                    let alpha = 0.035 + 0.11 * localPulse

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
        .opacity(0.86 + pulseBrightness * 0.12)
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
        .opacity(0.88)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // 夜専用: 記憶に潜るような上明るめ・下暗めグラデーション
    private var diaryNightDiveGradient: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.18, green: 0.24, blue: 0.48).opacity(0.46),
                    Color(red: 0.04, green: 0.06, blue: 0.18).opacity(0.74),
                    Color(red: 0.01, green: 0.02, blue: 0.08).opacity(0.90),
                    Color(red: 0.00, green: 0.00, blue: 0.02).opacity(0.98),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            // 上部の丸い光だまり（より極端に）
            RadialGradient(
                colors: [
                    Color(red: 0.90, green: 0.95, blue: 1.0).opacity(0.66 + (0.22 * phaseTopGlowBreath)),
                    Color(red: 0.62, green: 0.74, blue: 1.0).opacity(0.30 + (0.16 * phaseTopGlowBreath)),
                    .clear
                ],
                center: .init(x: 0.5, y: 0.02),
                startRadius: 6,
                endRadius: 380 + (40 * phaseTopGlowBreath)
            )
        }
        .blendMode(.normal)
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
                            moon.opacity(0.12 + beat * 0.05),
                            moon.opacity(0.05),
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
        .opacity(0.82 + pulseBrightness * 0.10)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: - Content

    @ViewBuilder
    private func content(isCompact: Bool, isSE3: Bool, maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            searchBar
            diaryTagFilterBar
            HStack(spacing: 0) {
                filterColumn(isCompact: isCompact)
                    .frame(width: isCompact ? 120 : 140)
                    .padding(.top, listTopInset)
                    .overlay(
                        GeometryReader { geo in
                            let h = geo.size.height
                            VStack(spacing: 0) {
                                Rectangle()
                                    .fill(diaryInk.opacity(0.85))
                                    .frame(width: 1, height: h)

                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        },
                        alignment: .trailing
                    )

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
                                        Text(L.isEn ? "Loading..." : "読み込み中...")
                                            .font(.roundedUI(12))
                                            .foregroundStyle(diaryInk.opacity(0.9))
                                    } else {
                                        Text(L.isEn ? "Load more" : "さらに表示")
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
            .frame(maxHeight: maxHeight)
            .simultaneousGesture(
                TapGesture().onEnded {
                    if isSearchFocused { dismissKeyboard() }
                }
            )
        }
    }

    private var diaryTagFilterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.isEn ? "Tags:" : "タグ：")
                .font(.roundedUI(11))
                .foregroundStyle(diaryInkSoft)
                .padding(.leading, 10)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 74), spacing: 8, alignment: .leading)],
                alignment: .leading,
                spacing: 8
            ) {
                diaryFilterChip(
                    title: L.isEn ? "All tags" : "すべて",
                    selected: selectedTagFilters.isEmpty && selectedPrivateTagFilters.isEmpty
                ) {
                    selectedTagFilters.removeAll()
                    selectedPrivateTagFilters.removeAll()
                }

                ForEach(availableDiaryTags) { tag in
                    let selected = selectedTagFilters.contains(tag)
                    diaryFilterChip(title: tag.label, selected: selected) {
                        if selected {
                            selectedTagFilters.remove(tag)
                        } else {
                            selectedTagFilters.insert(tag)
                        }
                    }
                }

                ForEach(availableDiaryPrivateTags, id: \.self) { tag in
                    let selected = selectedPrivateTagFilters.contains(tag)
                    diaryFilterChip(title: tag, selected: selected, isPrivate: true, onDelete: {
                        selectedPrivateTagFilters.remove(tag)
                        privateTagStore.removeFromLibrary(tag)
                    }) {
                        if selected {
                            selectedPrivateTagFilters.remove(tag)
                        } else {
                            selectedPrivateTagFilters.insert(tag)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 2)

            Rectangle()
                .fill(diaryInk.opacity(0.82))
                .frame(height: 1.1)
        }
        .padding(.top, 6)
    }

    @ViewBuilder
    private func diaryFilterChip(title: String, selected: Bool, isPrivate: Bool = false, onDelete: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.roundedUI(11))
                .fontWeight(selected ? .bold : .regular)
                .foregroundStyle(selected ? diaryInk : diaryInkSoft)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Capsule(style: .continuous)
                        .fill(selected ? Color.white.opacity(isPrivate ? 0.15 : 0.18) : Color.white.opacity(isPrivate ? 0.035 : 0.05))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(diaryInk.opacity(selected ? 0.38 : (isPrivate ? 0.10 : 0.12)), lineWidth: selected ? 1.05 : 0.8)
                )
                .shadow(color: .white.opacity(selected ? 0.05 : 0.0), radius: 8, y: 0)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Label(L.isEn ? "Delete tag" : "タグを削除", systemImage: "trash")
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
                .fill(.ultraThinMaterial)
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

    private var availableDiaryTags: [BubbleTag] {
        let hiddenIds = HiddenPostsManager.getHiddenIds()
        let visible = bubbles
            .filter { bubble in
                guard let userId = bubble.userId else { return true }
                return !blockedUserIds.contains(userId)
            }
            .filter { bubble in
                guard let docId = bubble.docId else { return true }
                return !hiddenIds.contains(docId)
            }

        let present = Set(visible.flatMap(\.tags))
        return BubbleTag.allCases.filter { present.contains($0) }
    }

    private var availableDiaryPrivateTags: [String] {
        let hiddenIds = HiddenPostsManager.getHiddenIds()
        let visible = bubbles
            .filter { bubble in
                bubble.isMine
            }
            .filter { bubble in
                guard let docId = bubble.docId else { return true }
                return !hiddenIds.contains(docId)
            }

        let present = Set(visible.flatMap { bubble in
            var tags = bubble.privateTags
            if let docId = bubble.docId {
                tags.append(contentsOf: privateTagStore.tags(for: docId))
            }
            return tags
        })
        return privateTagStore.library.filter { present.contains($0) }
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
                                .frame(width: 24, height: 16, alignment: .leading)
                        }

                        Image(systemName: f.icon)
                            .imageScale(.medium)
                            .foregroundStyle(filter == f ? diaryInk : diaryInkSoft)
                            .frame(width: 18, alignment: .center)

                        Text(f.displayName)
                            .font(.roundedUI(filterFontSize))
                            .foregroundStyle(filter == f ? diaryInk : diaryInkSoft)
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                            .truncationMode(.tail)
                            .layoutPriority(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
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

                    // メタ情報（最初の頃の版）
                    if !bubble.tags.isEmpty || !bubble.privateTags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(bubble.tags, id: \.self) { tag in
                                    Text(tag.label)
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

                                ForEach(bubble.privateTags, id: \.self) { tag in
                                    Text(tag)
                                        .font(.roundedUI(9))
                                        .foregroundStyle(.white.opacity(0.72))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(Color.white.opacity(0.04))
                                        )
                                        .overlay(
                                            Capsule(style: .continuous)
                                                .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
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

                        Spacer(minLength: 0)

                        // 右端の「…」メニュー
                        Menu {
                            if bubble.isMine {
                                if let onEdit {
                                    Button(L.edit, systemImage: "pencil") { onEdit(bubble) }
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
            Color.black.opacity(OverlayStyle.modalScrimOpacity)
                .ignoresSafeArea()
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
                                            // ランダムボタン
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
                                                Text(L.isEn ? "Random" : "ランダム")
                                                    .font(AppFont.body)
                                                    .foregroundColor(.white.opacity(0.9))
                                                    .lineLimit(1)
                                                    .minimumScaleFactor(0.8)
                                            }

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
                                        }
                                        .id("shape-grid-\(expandedSection == .backgrounds)-\(expandedSection == .shapes)")
                                        .padding(.top, 6)
                                    }


                                    // ===== 色 =====
                                    CollapsibleSection(icon: "paintbrush.fill",
                                                       title: L.bubbleColor,
                                                       isExpanded: sectionBinding(.colors)) {
                                        // ★ 複数選択ヒントテキスト
                                        Text(L.isEn ? "Tap multiple colors for random mix!" : "複数タップでランダムミックス！")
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
                                            // ランダムボタン（プレミアム限定）
                                            VStack(spacing: 6) {
                                                SelectableTile(isSelected: isRandomBackground, action: {
                                                    if !isPremium {
                                                        showSubscribeAlert = true
                                                    } else {
                                                        clickSpring {
                                                            isRandomBackground = true
                                                            let random = BackgroundType.allCases.randomElement() ?? .sunset
                                                            backgroundType = random
                                                        }
                                                    }
                                                }) {
                                                    Image(systemName: isPremium ? "dice.fill" : "lock.fill")
                                                        .font(.system(size: 18))
                                                        .foregroundColor(isPremium ? (isRandomBackground ? .white : .white.opacity(0.7)) : .white.opacity(0.4))
                                                }
                                                Text(L.isEn ? "Random" : "ランダム")
                                                    .font(AppFont.body)
                                                    .foregroundColor(.white.opacity(0.9))
                                                    .lineLimit(1)
                                                    .minimumScaleFactor(0.8)
                                            }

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
                                                        isRandomBackground = false
                                                        if !premiumStatus.isPremium {
                                                            rewardedAdManager.showAd { didEarnReward in
                                                                if didEarnReward {
                                                                    clickSpring { backgroundType = bg }
                                                                }
                                                            }
                                                        } else {
                                                            clickSpring { backgroundType = bg }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                        .padding(.top, 6)
                                        
                                        // ★プレビューラベル追加
                                        // ★プレビューラベル追加（左寄せ）
                                        HStack {
                                            Text(L.previewNote)
                                                .font(AppFont.body)
                                                .foregroundStyle(.white.opacity(0.9))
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
    private func baseBackgroundName(for bg: BackgroundType) -> String {
        switch bg {
        case .sunset:     return "海岸"
        case .forest:     return "森"
        case .sakura:     return "桜"
        case .seafloor:   return "海底"
        case .desert:     return "砂漠"
        case .stars:      return "大空"
        case .city:       return "町"
        case .snowycity:  return "雪の町"
        case .beach:      return "浜辺"     // 🆕 追加
        case .urban:      return "都会"     // 🆕 追加
        }
    }

    private func phaseSuffix(_ p: BubbleSNSView.DayPhase) -> String {
        switch p {
        case .morning: return "morning"
        case .daytime: return "day"
        case .evening: return "evening"
        case .night:   return "night"
        }
    }

    private func phaseImageName(for bg: BackgroundType, phase: BubbleSNSView.DayPhase) -> String {
        "\(baseBackgroundName(for: bg))_\(phaseSuffix(phase))"
    }

    /// 指定の背景テーマ×時間帯の画像。無ければベースにフォールバック
    private func imageFor(bg: BackgroundType, phase: BubbleSNSView.DayPhase) -> Image {
        let name = phaseImageName(for: bg, phase: phase)
        let legacyName = (bg == .sunset) ? "海_\(phaseSuffix(phase))" : nil
        if let ui = UIImage(named: name) {
            return Image(uiImage: ui)
        } else if let legacyName, let ui = UIImage(named: legacyName) {
            return Image(uiImage: ui)
        } else if let ui = UIImage(named: baseBackgroundName(for: bg)) {
            return Image(uiImage: ui)
        } else if bg == .sunset, let ui = UIImage(named: "海") {
            return Image(uiImage: ui)
        } else {
            return Image(systemName: "photo")
        }
    }
}
extension BackgroundType {
    var isPremiumOnly: Bool {
        switch self {
        case .seafloor, .sakura, .snowycity, .beach:
            return true
        default:
            return false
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
    @State private var showPurgeConfirm = false
    @State private var isPurging = false
    @State private var purgeError: String? = nil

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
                AppLanguage.fromStored(appLanguage) ?? .ja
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
                                        Picker("", selection: languageBinding) {
                                            ForEach(AppLanguage.allCases) { lang in
                                                Text(lang.displayName).tag(lang)
                                            }
                                        }
                                        .pickerStyle(.segmented)
                                        .controlSize(.small)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(SolidSegmentBackground().allowsHitTesting(false))
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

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

                                // データ管理（全リセット）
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
                                            showPurgeConfirm = true
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: "repeat")
                                                Text(L.resetDiary)
                                            }
                                            .padding(.vertical, 10)
                                            .padding(.horizontal, 20)
                                            .background(Color.white)
                                            .foregroundColor(.black)
                                            .cornerRadius(12)
                                        }
                                        .buttonStyle(.plain)
                                        Spacer()
                                    }

                                    Text(L.resetDiaryNote)
                                        .font(AppFont.note)
                                        .foregroundStyle(.white.opacity(0.8))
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
            print("🐛 [Settings] onAppear  uid=\(UserManager.shared.userId)  myPostCount=\(my)  givenLikesCount=\(liked)  total=\(bubbles.count)")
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
        }
        
        // パスコード設定
        .sheet(isPresented: $showPasscodeSetup) { PasscodeSetupView() }
        // 全削除アラート
        .alert(L.deleteConfirm, isPresented: $showPurgeConfirm) {
            Button(L.cancel, role: .cancel) { }
            Button(L.delete, role: .destructive) { purgeAll() }
        } message: {
            Text(L.deleteConfirmMessage)
        }
        .alert(L.deleteFailed,
               isPresented: Binding(get: { purgeError != nil }, set: { _ in purgeError = nil })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(purgeError ?? "")
        }
        .compositingGroup()
        .transition(.opacity)
    }
    
    // MARK: - Actions
    private func purgeAll() {
        guard !isPurging else { return }
        isPurging = true
        purgeError = nil
        let uid = UserManager.shared.userId

        DataPurgeService.purgeAll(for: uid) { result in
            DispatchQueue.main.async {
                isPurging = false
                switch result {
                case .success:
                    NotificationCenter.default.post(name: Notification.Name("diaryPurged"), object: nil)
                    SFXManager.shared.playMenuClose()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        showSettings = false
                    }
                case .failure(let err):
                    purgeError = err.localizedDescription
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

            // その他のエラー
            DispatchQueue.main.async {
                AuthState.shared.suppressAuthReady = false
                self.isProcessing = false
                self.resultMessage = "Appleサインインに失敗しました\n\n\(err.localizedDescription)"
                self.showResultAlert = true
            }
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
                    data["tags"] = bubble.tags.map(\.rawValue)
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
        case .noCurrentUser: return "現在のユーザーが見つかりません。もう一度お試しください。"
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
    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    @State private var shimmerAngle: Double = 0

    private var shimmerOverlay: some View {
        shape.stroke(
            AngularGradient(
                gradient: Gradient(stops: [
                    .init(color: .clear,               location: 0.00),
                    .init(color: .clear,               location: 0.35),
                    .init(color: .white.opacity(0.85), location: 0.50),
                    .init(color: .clear,               location: 0.65),
                    .init(color: .clear,               location: 1.00),
                ]),
                center: .center,
                angle: .degrees(shimmerAngle)
            ),
            lineWidth: 1.2
        )
        .blur(radius: 1.0)
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color.black.opacity(0.28),
                            Color.black.opacity(0.18)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

                // ベース枠線
                shape.strokeBorder(.white.opacity(0.24), lineWidth: 1.0)

                // シマー枠線（枠線に沿って周回）
                shimmerOverlay

                HStack(alignment: .center, spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.white.opacity(0.08))
                            .frame(width: 48, height: 48)
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(.white.opacity(0.18), lineWidth: 0.8)
                            .frame(width: 48, height: 48)
                        Image(systemName: "sparkles")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                            .shadow(color: .white.opacity(0.3), radius: 5)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("PREMIUM")
                            .font(.custom("ZenKurenaido-Regular", size: 11))
                            .kerning(1.6)
                            .foregroundStyle(.white.opacity(0.72))

                        Text(L.premiumPlan)
                            .font(.custom("ZenKurenaido-Regular", size: L.isEn ? 16 : 17))
                            .foregroundStyle(.white)
                        Text(L.premiumDescription)
                            .font(.custom(L.isEn ? "AvenirNext-Regular" : "HiraginoSans-W3", size: 10.5))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .allowsTightening(true)
                    }

                    Spacer()

                    ZStack {
                        Circle()
                            .fill(.white.opacity(0.10))
                            .frame(width: 28, height: 28)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.84))
                    }
                }
                .padding(.vertical, 16)
                .padding(.horizontal, 16)
            }
        }
        .buttonStyle(.plain)
        .onAppear {
            withAnimation(.linear(duration: 3.2).repeatForever(autoreverses: false)) {
                shimmerAngle = 360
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
                .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 0.6))
        }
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
                        Color.white.opacity(0.26),
                        color.opacity(0.22),
                        color.opacity(0.12),
                        color.opacity(0.06)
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
                        color.opacity(0.18),
                        color.opacity(0.30)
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
    @Binding var selectedTags: Set<BubbleTag>
    @Binding var selectedPrivateTags: Set<String>
    var onSubmit: (String, [BubbleTag], [String]) -> Void

    @FocusState private var isFocused: Bool
    @StateObject private var keyboard = KeyboardObserver()
    @StateObject private var privateTagStore = PrivateTagStore.shared
    @EnvironmentObject private var premiumStatus: PremiumStatus
    @State private var customTagDraft = ""
    @State private var isAddingPrivateTag = false
    @State private var draggedPrivateTag: String?
    @State private var editorWidth: CGFloat = 0
    @State private var committedEditorText: String = ""
    @FocusState private var isCustomTagFocused: Bool
    private let maxChars = 280
    private let maxPrivateTagChars = 20

    var body: some View {
        ZStack {
            // 背景：タップ/下スワイプでキーボード閉じる or シート閉じる
            Color.black.opacity(OverlayStyle.modalScrimOpacity)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    if keyboard.height > 0 { dismissKeyboard() } else { closeSheet() }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 16)
                        .onEnded { v in if v.translation.height > 40 { dismissKeyboard() } }
                )

            GeometryReader { geo in
                // 画面サイズ・端末判定
                let screenH = geo.size.height
                let isSE3 = max(geo.size.width, geo.size.height) <= 667   // iPhone SE(3rd) 目安
                let keyboardUp = keyboard.height > 0

                let fullHeight = geo.size.height
                let keyboardInset = max(0, keyboard.height)
                let available = fullHeight - keyboardInset

                let panelWidth  = min(680, geo.size.width - 32)
                let expandedEditorMin: CGFloat = isSE3 ? 112 : 148
                // Non-premium users don't see the private-tag row, so we can
                // return that vertical space to the editor area.
                let reservedPanelHeight: CGFloat = {
                    if premiumStatus.isPremium {
                        return isSE3 ? 272 : 332
                    } else {
                        return isSE3 ? 214 : 270
                    }
                }()
                let effectiveEditorMinHeight = expandedEditorMin
                let effectiveEditorMaxHeight = max(
                    effectiveEditorMinHeight,
                    available - reservedPanelHeight
                )
                let editorTextForHeight = isFocused ? committedEditorText : text
                let dynamicEditorHeight = isFocused
                    ? effectiveEditorMinHeight
                    : editorHeight(
                        text: editorTextForHeight,
                        width: editorWidth,
                        isSE3: isSE3,
                        minHeight: effectiveEditorMinHeight,
                        maxHeight: effectiveEditorMaxHeight
                    )

                VStack(spacing: 14) {
                    RPGWindow(
                        title: L.postWindowTitle,
                        contentScrimOpacity: 0.0,
                        trailing: {
                            CloseButton(action: requestCloseSheet)
                        },
                        content: {
                            VStack(spacing: 10) {
                                    // 編集エリア
                                    ZStack(alignment: .topLeading) {
                                        TextEditor(text: $text)
                                            .font(.custom("ZenMaruGothic-Regular", size: 16))
                                            .focused($isFocused)
                                            .tint(.white)
                                            .frame(height: dynamicEditorHeight)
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
                                                .onAppear {
                                                    editorWidth = proxy.size.width
                                                }
        
                                                .onChange(of: proxy.size.width) { _, newWidth in
                                                    editorWidth = newWidth
                                                }
                                        }
                                    )
                                    .postInputAreaSurface()

                                    VStack(alignment: .leading, spacing: 6) {
                                    Text(L.isEn ? "Tags:" : "タグ：")
                                        .font(.custom("ZenMaruGothic-Regular", size: 11))
                                        .foregroundStyle(.white.opacity(0.56))

                                        ScrollView(.horizontal, showsIndicators: false) {
                                            HStack(spacing: 6) {
                                                ForEach(BubbleTag.allCases) { tag in
                                                    let selected = selectedTags.contains(tag)
                                                    Button {
                                                        if selected {
                                                            selectedTags.remove(tag)
                                                        } else {
                                                            selectedTags.insert(tag)
                                                        }
                                                    } label: {
                                                        Text(tag.label)
                                                            .font(.custom("ZenMaruGothic-Regular", size: 12))
                                                            .fontWeight(selected ? .bold : .regular)
                                                            .foregroundStyle(.white.opacity(selected ? 0.98 : 0.78))
                                                            .padding(.horizontal, 12)
                                                            .padding(.vertical, 6)
                                                            .background(
                                                                Capsule(style: .continuous)
                                                                    .fill(selected ? Color.white.opacity(0.26) : Color.white.opacity(0.08))
                                                            )
                                                            .overlay(
                                                                Capsule(style: .continuous)
                                                                    .stroke(Color.white.opacity(selected ? 0.52 : 0.14), lineWidth: selected ? 1.15 : 0.8)
                                                            )
                                                            .shadow(color: .white.opacity(selected ? 0.08 : 0.0), radius: 10, y: 0)
                                                    }
                                                    .buttonStyle(.plain)
                                                }
                                            }
                                            .padding(.horizontal, 2)
                                        }
                                    }
                                    .padding(.top, 1)

                                    if premiumStatus.isPremium {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(L.isEn ? "Private tags:" : "オリジナルタグ：")
                                                .font(.custom("ZenMaruGothic-Regular", size: 11))
                                                .foregroundStyle(.white.opacity(0.56))

                                            ScrollView(.horizontal, showsIndicators: false) {
                                                HStack(spacing: 6) {
                                                    Button {
                                                        isAddingPrivateTag = true
                                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                                            isCustomTagFocused = true
                                                        }
                                                    } label: {
                                                        HStack(spacing: 4) {
                                                            Image(systemName: "plus")
                                                                .font(.system(size: 10, weight: .semibold))
                                                            Text(L.isEn ? "Add" : "追加")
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
                                                    .frame(minWidth: 68)
                                                    .layoutPriority(1)
                                                    .contentShape(Rectangle())

                                                    if isAddingPrivateTag {
                                                        HStack(spacing: 6) {
                                                            TextField(L.isEn ? "Your tag" : "タグ名", text: $customTagDraft)
                                                                .font(.custom("ZenMaruGothic-Regular", size: 12))
                                                                .foregroundStyle(.white.opacity(0.92))
                                                                .textInputAutocapitalization(.never)
                                                                .autocorrectionDisabled(true)
                                                                .submitLabel(.done)
                                                                .focused($isCustomTagFocused)
                                                                .frame(minWidth: 64)
                                                                .onChange(of: customTagDraft) { _, newValue in
                                                                    if newValue.count > maxPrivateTagChars {
                                                                        customTagDraft = String(newValue.prefix(maxPrivateTagChars))
                                                                    }
                                                                }
                                                                .onSubmit { addPrivateTag() }

                                                            Button(action: addPrivateTag) {
                                                                Image(systemName: "arrow.up.circle.fill")
                                                                    .font(.system(size: 14, weight: .medium))
                                                                    .foregroundStyle(.white.opacity(0.92))
                                                            }
                                                            .buttonStyle(.plain)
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

                                                    ForEach(privateTagStore.library, id: \.self) { tag in
                                                        let selected = selectedPrivateTags.contains(tag)
                                                        Button {
                                                            if selected {
                                                                selectedPrivateTags.remove(tag)
                                                            } else {
                                                                selectedPrivateTags.insert(tag)
                                                            }
                                                        } label: {
                                                            Text(tag)
                                                                .font(.custom("ZenMaruGothic-Regular", size: 12))
                                                                .fontWeight(selected ? .bold : .regular)
                                                                .foregroundStyle(.white.opacity(selected ? 0.98 : 0.72))
                                                                .padding(.horizontal, 12)
                                                                .padding(.vertical, 6)
                                                                .background(
                                                                    Capsule(style: .continuous)
                                                                        .fill(selected ? Color.white.opacity(0.18) : Color.white.opacity(0.05))
                                                                )
                                                                .overlay(
                                                                    Capsule(style: .continuous)
                                                                        .stroke(Color.white.opacity(selected ? 0.42 : 0.12), lineWidth: selected ? 1.0 : 0.8)
                                                                )
                                                        }
                                                        .buttonStyle(.plain)
                                                        .onDrag {
                                                            draggedPrivateTag = tag
                                                            return NSItemProvider(object: NSString(string: tag))
                                                        }
                                                        .onDrop(
                                                            of: ["public.text"],
                                                            delegate: PrivateTagDropDelegate(
                                                                target: tag,
                                                                draggedTag: $draggedPrivateTag,
                                                                store: privateTagStore
                                                            )
                                                        )
                                                        .contextMenu {
                                                            Button(role: .destructive) {
                                                                removePrivateTag(tag)
                                                            } label: {
                                                                Label(L.isEn ? "Delete tag" : "タグを削除", systemImage: "trash")
                                                            }
                                                        }
                                                    }
                                                }
                                                .padding(.horizontal, 2)
                                            }
                                        }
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
                                                .foregroundStyle(text.count >= maxChars ? .red : .white.opacity(0.8))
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
                                            onSubmit(trimmed, Array(selectedTags), Array(selectedPrivateTags))
                                            text = ""
                                            selectedTags.removeAll()
                                            selectedPrivateTags.removeAll()
                                            customTagDraft = ""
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
                                .frame(maxWidth: panelWidth, maxHeight: .infinity, alignment: .top)
                                .frame(maxWidth: panelWidth)
                        }
                    )
                    Spacer(minLength: keyboardUp ? 4 : 24)
                }
                .padding(.horizontal, 12)
                .padding(.top, 70)
                .padding(.bottom, keyboardUp ? keyboardInset : 0)
                .animation(.easeInOut(duration: 0.25), value: keyboardUp)
            }

            // プレウォーマー（初回フレームで消える）
            TextEditorPrewarmer()
        }
        // 自動キーボード回避は無効化（自前で制御）
        .ignoresSafeArea(.keyboard)
        .transition(.opacity)
        .compositingGroup()
        .onAppear {
            guard show else { return }
            committedEditorText = text
            isFocused = true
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
        forceEndEditing()
        SFXManager.shared.playMenuClose()
        withTransaction(Transaction(animation: .spring(response: 0.28, dampingFraction: 0.9))) {
            show = false
        }
    }

    private func addPrivateTag() {
        guard let created = privateTagStore.addToLibrary(customTagDraft) else { return }
        selectedPrivateTags.insert(created)
        customTagDraft = ""
        isAddingPrivateTag = false
        isCustomTagFocused = false
    }

    private func removePrivateTag(_ tag: String) {
        selectedPrivateTags.remove(tag)
        privateTagStore.removeFromLibrary(tag)
        if customTagDraft == tag {
            customTagDraft = ""
        }
        if privateTagStore.library.isEmpty {
            isAddingPrivateTag = false
            isCustomTagFocused = false
        }
    }

    private func requestCloseSheet() {
        guard show else { return }
        forceEndEditing()
        SFXManager.shared.playMenuClose()
        withTransaction(Transaction(animation: .spring(response: 0.28, dampingFraction: 0.9))) {
            show = false
        }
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

private struct PrivateTagDropDelegate: DropDelegate {
    let target: String
    @Binding var draggedTag: String?
    let store: PrivateTagStore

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
    func makeUIView(context: Context) -> BannerView {
        let banner = BannerView(adSize: AdSizeBanner)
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
    @State private var bubblesReady = false             // 全バブル配置完了まで非表示
    @State private var appOpacity: Double = 0           // 起動時はバブルをフェードイン表示
    @AppStorage(DefaultsKey.maxBubbleCount) private var maxBubbleCount: Int = 7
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
        switch maxBubbleCount {
        case 10...: return 40...64
        case 9:     return 44...70
        case 8:     return 48...78
        default:    return 52...86
        }
    }

    private var effectiveOverlapGap: CGFloat {
        switch maxBubbleCount {
        case 10...: return 26
        case 9:     return 30
        case 8:     return 36
        default:    return UIConst.overlapGap + 8
        }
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
                    Text("前回の投稿：")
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
                    Text("前回の投稿：")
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
    @State private var newMessageTags: Set<BubbleTag> = []
    @State private var newMessagePrivateTags: Set<String> = []
    @State private var showOverlay = false
    @State private var viewSize: CGSize = .zero
    @State private var explodingBubbleIDs: Set<UUID> = []
    @State private var fadingInBubbleIDs: Set<UUID> = []
    @State private var tappedBubbleScale: CGFloat = 1.0
    @State private var pressingBubbleID: UUID? = nil
    @State private var shapeType: ShapeType = .glossyBubble
    @State private var backgroundType: BackgroundType = .sunset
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
    @State private var bgmVolume: Float = 0.2
    @State private var sfxVolume: Float = 0.2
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
    @StateObject private var privateTagStore = PrivateTagStore.shared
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

        withAnimation(.easeOut(duration: 3.0).delay(4.15)) {
            launchSplashContentOpacity = 1
            launchSplashContentBlur = 0
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 6.2) {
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

    private func launchSplashValues(at date: Date) -> (reveal: CGFloat, baseBlackOpacity: Double, fogOpacity: Double, titleOpacity: Double, logoOpacity: Double) {
        guard let launchSplashStartedAt else { return (1, 0, 0, 0, 0) }

        let elapsed = date.timeIntervalSince(launchSplashStartedAt)
        let initialBlackHold = 0.9
        let titleFadeIn = 0.9
        let titleHold = 0.95
        let titleFadeOut = 0.85
        let secondBlackHold = 0.7
        let openStart = initialBlackHold + titleFadeIn + titleHold + titleFadeOut + secondBlackHold
        let peekDuration = 0.32
        let blinkBackDuration = 0.16
        let settleDuration = 0.10
        let fullOpenDuration = 2.2
        let firstPeak: CGFloat = 0.08
        let blinkBack: CGFloat = 0.05

        let reveal: CGFloat
        if elapsed <= openStart {
            reveal = 0
        } else if elapsed <= openStart + peekDuration {
            let t = (elapsed - openStart) / peekDuration
            reveal = firstPeak * CGFloat(1 - pow(1 - min(max(t, 0), 1), 3))
        } else if elapsed <= openStart + peekDuration + blinkBackDuration {
            let t = (elapsed - openStart - peekDuration) / blinkBackDuration
            reveal = firstPeak + (blinkBack - firstPeak) * CGFloat(-(cos(.pi * min(max(t, 0), 1)) - 1) / 2)
        } else if elapsed <= openStart + peekDuration + blinkBackDuration + settleDuration {
            let t = (elapsed - openStart - peekDuration - blinkBackDuration) / settleDuration
            reveal = blinkBack + (0.07 - blinkBack) * CGFloat(-(cos(.pi * min(max(t, 0), 1)) - 1) / 2)
        } else if elapsed <= openStart + peekDuration + blinkBackDuration + settleDuration + fullOpenDuration {
            let t = (elapsed - openStart - peekDuration - blinkBackDuration - settleDuration) / fullOpenDuration
            reveal = 0.07 + (1 - 0.07) * CGFloat(1 - pow(1 - min(max(t, 0), 1), 4))
        } else {
            reveal = 1
        }

        let clampedReveal = min(max(reveal, 0), 1)
        let titleOpacity: Double
        if elapsed <= initialBlackHold {
            titleOpacity = 0
        } else if elapsed <= initialBlackHold + titleFadeIn {
            let t = (elapsed - initialBlackHold) / titleFadeIn
            titleOpacity = easeOutDouble(t)
        } else if elapsed <= initialBlackHold + titleFadeIn + titleHold {
            titleOpacity = 1
        } else if elapsed <= initialBlackHold + titleFadeIn + titleHold + titleFadeOut {
            let t = (elapsed - initialBlackHold - titleFadeIn - titleHold) / titleFadeOut
            titleOpacity = 1 - easeInOutDouble(t)
        } else {
            titleOpacity = 0
        }
        let logoOpacity = titleOpacity

        if elapsed <= openStart {
            return (0, 1, 0, titleOpacity, logoOpacity)
        }
        let baseBlackOpacity = max(0, 1 - Double(clampedReveal) * 1.02)
        let fogOpacity = 0.0
        return (clampedReveal, baseBlackOpacity, fogOpacity, 0, 0)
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
            return "いい日になりますように"
        case .daytime:
            return "ひと息つける時間になりますように"
        case .evening:
            return "今日の余韻がやさしく残りますように"
        case .night:
            return "今夜が静かでやさしい時間になりますように"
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

                VStack(spacing: 10) {
                    launchSplashLogo
                        .opacity(values.logoOpacity)
                        .blur(radius: (1 - values.logoOpacity) * 9)
                    Text("つぶやきバブル")
                        .font(.custom("ZenKurenaido-Regular", size: 28))
                        .foregroundStyle(.white.opacity(0.92))
                    Text(launchSplashSubtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .opacity(values.titleOpacity)
                .blur(radius: (1 - values.titleOpacity) * 7)
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .allowsHitTesting(true)
        }
    }
    /// 選択テーマの「現在の時間帯」の画像名（無ければベースにフォールバック）
    private func backgroundImage(for type: BackgroundType, phase: DayPhase) -> Image {
        let base = baseBackgroundName(for: type)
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
            let newBg = BackgroundType.allCases.randomElement() ?? .sunset
            backgroundType = newBg
        }
    }

    private func clampYToTopTwoThirds(_ y: CGFloat, size: CGFloat) -> CGFloat {
        let verticalLimit = viewSize.height * 0.62
        let maxY = max(UIConst.topPadding, verticalLimit - size/2)
        return min(max(y, UIConst.topPadding), maxY)
    }

    private func randomVelocity(speedRange: ClosedRange<CGFloat> = UIConst.velSpeedRange) -> CGVector {
        let angle = CGFloat.random(in: 0...(2 * .pi))
        let speed = CGFloat.random(in: speedRange)
        return CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed)
    }

    private func makePosition(size: CGFloat) -> CGPoint {
        let radius = size / 2
        let verticalLimit = viewSize.height * 0.62
        let yUpper = max(UIConst.topPadding, verticalLimit - radius)
        let xLower = UIConst.sidePadding + radius
        let xUpper = viewSize.width - UIConst.sidePadding - radius
        let safeXUpper = max(xLower, xUpper)
        let x = CGFloat.random(in: xLower...safeXUpper)
        let y = CGFloat.random(in: UIConst.topPadding...yUpper)
        return CGPoint(x: x, y: clampYToTopTwoThirds(y, size: size))
    }

    private func overlaps(_ candidate: Bubble, against current: [Bubble]) -> Bool {
        current.contains { other in
            let d = hypot(candidate.basePosition.x - other.basePosition.x,
                          candidate.basePosition.y - other.basePosition.y)
            return d < ((other.size + candidate.size) / 2 + effectiveOverlapGap)
        }
    }

    /// 既存バブルと絶対に重ならない配置を探す。見つからない場合は nil。
    private func placeWithoutOverlap(_ bubble: Bubble, against current: [Bubble]) -> Bubble? {
        if !overlaps(bubble, against: current) { return bubble }

        // まずはスパイラル探索
        if let nudged = nudgeIfOverlapping(bubble, against: current), !overlaps(nudged, against: current) {
            return nudged
        }

        // それでもダメなら、少しずつ縮小しながらランダム再配置
        let scales: [CGFloat] = [0.95, 0.90, 0.85, 0.80]
        for scale in scales {
            var cand = bubble
            cand.size = max(bubble.size * scale, 48)
            for _ in 0..<160 {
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
            col.whereField(FieldPath.documentID(), in: chunk).getDocuments { snap, err in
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

    private func createBubble(position: CGPoint, size: CGFloat, message: String, isMine: Bool, tags: [BubbleTag] = []) -> Bubble {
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
            b.tags = tagStrings.compactMap(BubbleTag.init(rawValue:))
        } else if let tagString = data["tag"] as? String, let tag = BubbleTag(rawValue: tagString) {
            b.tags = [tag]
        }

        // ★ 追加：userId を反映（通報・ブロック機能用）
        b.userId = data["userId"] as? String

        // ★ オリジナルタグをローカルストアから復元
        b.privateTags = PrivateTagStore.shared.tags(for: doc.documentID)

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
                                    .fill(bubble.bubbleColorType.color.opacity(0.76))
                                    .rotationEffect(bubble.rotation)
                            } else {
                                switch shapeType {
                                case .glossyBubble:
                                    glossyBubble(color: bubble.bubbleColorType.color, size: bubble.size)
                                case .simpleBubble:
                                    Circle().fill(bubble.bubbleColorType.color.opacity(0.66))
                                case .speechBubble:
                                    SpeechBubbleShape(tailLeft: bubble.tailLeft)
                                        .fill(bubble.bubbleColorType.color.opacity(0.72))
                                case .heart:
                                    HeartShape()
                                        .fill(bubble.bubbleColorType.color.opacity(0.69))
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
                            fadingInBubbleIDs.contains(bubble.id) ? 0 : 1)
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
                                explodeBubble(bubble)
                            }
                    )
                    .accessibilityLabel(L.accessBubble)
                    .accessibilityHint(bubble.isMine ? "タップしてメッセージを切替" : "タップして内容を読む")
                    .accessibilityAddTraits(.isButton)
                }
                .opacity((bubblesReady ? 1 : 0) * appOpacity)

                // Overlay (selected bubble)
                if showOverlay, let bubble = selectedBubble { overlay(for: bubble) }

                // ★ 前回の自分カード
                lastPostCardOverlay

                if showInput {
                    PostInputSheet(show: $showInput, text: $newMessage, selectedTags: $newMessageTags, selectedPrivateTags: $newMessagePrivateTags) { message, tags, privateTags in
                        withAnimation { addBubble(with: message, tags: tags, privateTags: privateTags) }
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

                // バナー広告（画面下部・中央）
                if !showSettings && !showInput && !showMenu && !showOverlay && !showDiaryOverlay && !premiumStatus.isPremium {
                    VStack {
                        Spacer()
                        //AdBannerView()
                            .frame(width: 320, height: 50)
                            .clipped()
                    }
                    .padding(.bottom, 16)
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
                            overlayTranslationConfiguration = nil
                            if showOverlay, let bubble = selectedBubble {
                                restartOverlayTextPresentation(for: bubble)
                            }
                        }
                    }
                } catch {
                    await MainActor.run {
                        var transaction = Transaction()
                        transaction.animation = nil
                        withTransaction(transaction) {
                            overlayIsTranslating = false
                            overlayTranslationConfiguration = nil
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
                        launchSplashStartedAt = nil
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
                backgroundType = ud.enumValue(forKey: DefaultsKey.background, default: .sunset)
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
                updateWidgetData()
            }
            .onReceive(NotificationCenter.default.publisher(for: .widgetSetBackground)) { note in
                guard let raw = note.userInfo?["raw"] as? String,
                      let newBg = BackgroundType(rawValue: raw) else { return }
                backgroundType = newBg
                UserDefaults.standard.setEnum(newBg, forKey: DefaultsKey.background)
                updateWidgetData(forcedBackground: newBg)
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
        .ignoresSafeArea()
    }
    // ベース名（テーマ固定）を返す
    private func baseBackgroundName(for type: BackgroundType) -> String {
        switch type {
        case .sunset:     return "海岸"
        case .forest:     return "森"
        case .sakura:     return "桜"
        case .seafloor:   return "海底"
        case .desert:     return "砂漠"
        case .stars:      return "大空"
        case .city:       return "町"
        case .snowycity:  return "雪の町"
        case .beach:      return "浜辺"     // 🆕 追加
        case .urban:      return "都会"     // 🆕 追加
        }
    }

    // Widget側で言語非依存に識別するための安定キー
    private func widgetBackgroundCaseName(for type: BackgroundType) -> String {
        switch type {
        case .sunset:    return "sunset"
        case .forest:    return "forest"
        case .sakura:    return "sakura"
        case .seafloor:  return "seafloor"
        case .desert:    return "desert"
        case .stars:     return "stars"
        case .city:      return "city"
        case .snowycity: return "snowycity"
        case .beach:     return "beach"
        case .urban:     return "urban"
        }
    }

    // 時間帯（DayPhase）に応じた実画像名を返す：<ベース名>_<suffix>
    private func backgroundImageName(for type: BackgroundType, phase: DayPhase) -> String {
        let base = baseBackgroundName(for: type)
        return "\(base)_\(phase.assetSuffix)"
    }
    
    // 自分の投稿 + お気に入りした投稿（重複排除）
    private var combinedDiaryBubbles: [Bubble] {
        let all = myBubbles + likedPosts
        let merged = Dictionary(grouping: all, by: { $0.docId ?? $0.id.uuidString })
            .compactMap { _, group -> Bubble? in
                guard var first = group.first else { return nil }
                let mergedTags = Set(group.flatMap(\.tags))
                first.tags = BubbleTag.allCases.filter { mergedTags.contains($0) }
                var mergedPrivateTags = Set(group.flatMap(\.privateTags))
                if let docId = first.docId {
                    mergedPrivateTags.formUnion(privateTagStore.tags(for: docId))
                }
                first.privateTags = mergedPrivateTags.sorted()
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
            onEdited: { target, newText in
                applyDiaryEdit(target: target, newText: newText)
            },
            onBlock: { blockedUserId in
                blockedUserIds.insert(blockedUserId)
            },
            onHidePost: { _ in
                // 非表示にした投稿はローカルで管理
            },
            phase: phase
        )
        .opacity(0.8)
    }

    private func applyDiaryEdit(target: Bubble, newText: String) {
        if let id = target.docId, let idx = myBubbles.firstIndex(where: { $0.docId == id }) {
            myBubbles[idx].message = newText
        }

        // 画面上の自分バブルにも即反映
        if let id = target.docId {
            if let idx = bubbles.firstIndex(where: { $0.docId == id }) {
                bubbles[idx].message = newText
                if bubbles[idx].isMine { persistentMyBubble = bubbles[idx] }
            } else if let mineIdx = bubbles.firstIndex(where: \.isMine) {
                bubbles[mineIdx].message = newText
                persistentMyBubble = bubbles[mineIdx]
            }
        } else if let mineIdx = bubbles.firstIndex(where: \.isMine) {
            bubbles[mineIdx].message = newText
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
        let isBlackTheme = (ThemeAccent.current == .black)
        let labelCutoutWidth: CGFloat = overlayLabelSize.width
        let labelCutoutHeight: CGFloat = overlayLabelSize.height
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
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(overlayShowOriginalText ? "翻訳を表示する" : "原文を表示する")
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
            .overlay {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(
                            Color.white.opacity(0.82),
                            style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round)
                        )

                    // ラベル領域の切り欠き（ラベル枠とぴったり合わせる）
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .frame(width: labelCutoutWidth, height: labelCutoutHeight)
                        .offset(x: 14, y: -12)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
            }
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    Text(L.isEn ? "whisper" : "つぶやき/Whisper")
                        .font(.rpgTitle(11))
                        .rpgKerningTitle()
                        .foregroundColor(isBlackTheme ? .white : .black)
                    TodayBubbles()
                        .scaleEffect(0.88)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.white.opacity(0.80), lineWidth: 1.2)
                )
                .background(GeometryReader { g in
                    Color.clear.onAppear { overlayLabelSize = g.size }
                })
                .offset(x: 14, y: -12)
            }
            
            .shadow(color: .black.opacity(0.35), radius: 18, x: 0, y: 10)
            .padding(.horizontal, 12)
            .offset(y: -80)
            .opacity(overlayPanelOpacity)
            .scaleEffect(overlayPanelScale)
            .allowsHitTesting(overlayIsInteractive)
        }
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
            return "翻訳文"
        }
        if let code = overlayTranslationSourceLanguageCode {
            return "原文 \(displayLanguageName(forLanguageCode: code))"
        }
        return "原文"
    }

    private var overlayTranslateActionLabel: String {
        if overlayIsTranslating {
            return "翻訳中…"
        }
        if let code = overlayTranslationSourceLanguageCode {
            return "翻訳する（\(displayLanguageName(forLanguageCode: code))）"
        }
        return "翻訳する"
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

        // ② 閉じた直後：バブルは既にタップ時に弾けているので、新バブルをフェードイン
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
        let preferred = Locale.preferredLanguages.first ?? "ja"
        return String(preferred.split(separator: "-").first ?? "ja")
    }

    private var overlayTranslationStatusText: String {
        guard let code = overlayTranslationSourceLanguageCode else {
            return "翻訳済み"
        }
        return "翻訳済み（\(displayLanguageName(forLanguageCode: code))）"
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
        && overlayTranslatedText == nil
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
        overlayTranslationConfiguration = nil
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

        let normalizedSource = normalizedLanguageCode(rawLanguage)
        let normalizedTarget = normalizedLanguageCode(preferredTranslationLanguageCode)
        guard normalizedSource != normalizedTarget else { return }

        overlayTranslationSourceText = sourceText
        overlayTranslationSourceLanguageCode = rawLanguage
        overlayTranslationBubbleKey = bubbleKey
    }

    private func startOverlayTranslationIfNeeded() {
        guard overlayIsTranslating == false else { return }
        guard overlayTranslatedText == nil else { return }
        guard let rawLanguage = overlayTranslationSourceLanguageCode else { return }
        let normalizedSource = normalizedLanguageCode(rawLanguage)
        let normalizedTarget = normalizedLanguageCode(preferredTranslationLanguageCode)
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
        overlayTranslationConfiguration = TranslationSession.Configuration(
            source: Locale.Language(identifier: rawLanguage),
            target: Locale.Language(identifier: normalizedTarget)
        )
    }

    private func normalizedLanguageCode(_ code: String) -> String {
        String(code.split(separator: "-").first ?? Substring(code))
    }

    private func displayLanguageName(forLanguageCode code: String) -> String {
        let normalized = normalizedLanguageCode(code)
        let locale = Locale(identifier: Locale.preferredLanguages.first ?? "ja")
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
    private var cutoffDate: Date {
        Calendar.current.date(byAdding: .day, value: -3, to: Date())!
    }

    private func recentOtherPostsQuery() -> Query {
        let db = Firestore.firestore()
        return db.collection("bubbles")
            .whereField("timestamp", isGreaterThan: Timestamp(date: cutoffDate))
            .order(by: "timestamp", descending: true)
            .limit(to: 100)
    }

    // バックフィル用：3日より「前」の投稿
    private func olderOtherPostsQuery() -> Query {
        let db = Firestore.firestore()
        return db.collection("bubbles")
            .whereField("timestamp", isLessThan: Timestamp(date: cutoffDate))
            .order(by: "timestamp", descending: true)
            .limit(to: 100)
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
        return makeDisplayBubble(from: doc, excluding: current)
    }

    private func prioritizedDocsByPreferredLanguage(_ docs: [QueryDocumentSnapshot]) -> [QueryDocumentSnapshot] {
        let shuffled = docs.shuffled()
        var preferred: [QueryDocumentSnapshot] = []
        var others: [QueryDocumentSnapshot] = []

        for doc in shuffled {
            if documentMatchesPreferredLanguage(doc) {
                preferred.append(doc)
            } else {
                others.append(doc)
            }
        }

        return preferred + others
    }

    private func documentMatchesPreferredLanguage(_ doc: QueryDocumentSnapshot) -> Bool {
        guard let message = doc.data()["message"] as? String else { return false }
        let sourceText = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sourceText.isEmpty == false else { return false }

        guard let rawLanguage = reliableDetectedLanguageCode(for: sourceText) else { return false }

        return normalizedLanguageCode(rawLanguage) == normalizedLanguageCode(preferredTranslationLanguageCode)
    }
    private func fetchMyBubbles() {
        myDiaryCursor = nil
        hasMoreMyDiary = true
        myBubbles = []
        fetchNextMyBubblesPage()
    }

    private func fetchNextMyBubblesPage(completion: (() -> Void)? = nil) {
        guard !isLoadingMyDiaryPage else { completion?(); return }
        guard hasMoreMyDiary else { completion?(); return }

        isLoadingMyDiaryPage = true
        let db = Firestore.firestore()
        var query = db.collection("bubbles")
            .whereField("userId", isEqualTo: UserManager.shared.userId)
            .order(by: "timestamp", descending: true)
            .limit(to: diaryRemotePageSize)

        if let cursor = myDiaryCursor {
            query = query.start(afterDocument: cursor)
        }

        query.getDocuments { snapshot, error in
            defer { isLoadingMyDiaryPage = false; completion?() }
            if let error = error {
                print("fetchNextMyBubblesPage error:", error)
                // フォールバック: インデックス未整備などでページングqueryが失敗した場合は旧方式で取得
                fetchMyBubblesFallbackAll()
                return
            }
            guard let docs = snapshot?.documents else {
                hasMoreMyDiary = false
                return
            }

            var page: [Bubble] = []
            page.reserveCapacity(docs.count)
            for doc in docs {
                if let b = mapDocToBubble(doc, isMine: true) { page.append(b) }
            }

            let merged = (myBubbles + page)
            let unique = Dictionary(grouping: merged, by: { $0.docId ?? $0.id.uuidString })
                .compactMap { $0.value.first }
                .sorted { $0.timestamp > $1.timestamp }
            myBubbles = unique

            myDiaryCursor = docs.last
            hasMoreMyDiary = docs.count == diaryRemotePageSize

            // ★ 自分バブルをタイムラインに配置（bubbles 配列に統合）
            let recent = unique.prefix(3).map { (message: $0.message, timestamp: $0.timestamp) }
            myRecentMessages = Array(recent)
            myMessageRotationIndex = 0

            if unique.first != nil {
                self.addMyBubbleToArray()
            }
            if self.initialBubblesLoaded && !self.bubblesReady { self.bubblesReady = true }
            self.updateWidgetData()
        }
    }

    private func fetchMyBubblesFallbackAll() {
        let db = Firestore.firestore()
        db.collection("bubbles")
            .whereField("userId", isEqualTo: UserManager.shared.userId)
            .getDocuments { snapshot, error in
                if let error = error {
                    print("fetchMyBubblesFallbackAll error:", error)
                    return
                }
                guard let docs = snapshot?.documents else { return }
                var list: [Bubble] = []
                list.reserveCapacity(docs.count)
                for doc in docs {
                    if let b = mapDocToBubble(doc, isMine: true) { list.append(b) }
                }
                list.sort { $0.timestamp > $1.timestamp }
                myBubbles = list
                myDiaryCursor = nil
                hasMoreMyDiary = false

                let recent = list.prefix(3).map { (message: $0.message, timestamp: $0.timestamp) }
                myRecentMessages = Array(recent)
                myMessageRotationIndex = 0

                if list.first != nil {
                    addMyBubbleToArray()
                }
                if initialBubblesLoaded && !bubblesReady { bubblesReady = true }
                updateWidgetData()
            }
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

    private func listenForNewBubbles(forceRebuild: Bool = false) {
        // 初回ロード済みなら上書きせず、不足分だけ fillOneFromRecentOthers で補充
        if initialBubblesLoaded && !forceRebuild {
            refillChained(remaining: max(0, maxBubbleCount - bubbles.count))
            return
        }

        var fetched: [Bubble] = []
        var excluding = Set(bubbles.compactMap { $0.docId })
        if let last = lastPoppedDocId {
            excluding.insert(last)
        }

        // 他人バブルは常に maxBubbleCount まで取得しておく。
        // 実際の表示数は visibleBubbles 側で maxBubbleCount に厳密制御する。
        let targetCount = maxBubbleCount

        recentOtherPostsQuery().getDocuments { snapshot, error in
            if let error = error {
                print("recent query error:", error)
                return
            }

            let docs = prioritizedDocsByPreferredLanguage(snapshot?.documents ?? [])
            for doc in docs {
                if let b = candidateBubble(from: doc, current: fetched, excluding: excluding) {
                    if profanityFilterEnabled && containsBannedWord(in: b.message) {
                        continue
                    }

                    excluding.insert(doc.documentID)
                    fetched.append(b)
                    if fetched.count >= targetCount {
                        break
                    }
                }
            }

            // 足りなければバックフィル
            if fetched.count < targetCount {
                olderOtherPostsQuery().getDocuments { snap2, err2 in
                    if let err2 = err2 {
                        print("older query error:", err2)
                    }
                    let docs2 = prioritizedDocsByPreferredLanguage(snap2?.documents ?? [])
                    for doc in docs2 {
                        if let b = candidateBubble(from: doc, current: fetched, excluding: excluding) {
                            if profanityFilterEnabled && containsBannedWord(in: b.message) {
                                continue
                            }

                            excluding.insert(doc.documentID)
                            fetched.append(b)
                            if fetched.count >= targetCount {
                                break
                            }
                        }
                    }

                    DispatchQueue.main.async {
                        self.mergeOtherBubbles(fetched)
                    }
                }
            } else {
                DispatchQueue.main.async {
                    self.mergeOtherBubbles(fetched)
                }
            }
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
            .order(by: "timestamp", descending: true)
            .limit(to: 200)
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

        // 複数の query を順に試す構成
        attemptFetch(from: recentOtherPostsQuery()) {
            if fetched.count < UIConst.targetTimelineCount {
                attemptFetch(from: olderOtherPostsQuery()) {
                    self.bubbles = fetched
                }
            } else {
                self.bubbles = fetched
            }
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
            "tags": bubble.tags.map(\.rawValue)
        ]
        db.collection("bubbles").addDocument(data: data) { error in
            if let error = error { print("saveBubbleToFirestore error:", error); completion(nil); return }
            completion(nil)
        }
    }

    private func deleteBubbleFromFirestore(docId: String, completion: @escaping () -> Void) {
        Firestore.firestore().collection("bubbles").document(docId).delete { _ in completion() }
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
        let bgBaseName = baseBackgroundName(for: effectiveBg)
        defaults?.set(bgBaseName, forKey: "widget_backgroundType")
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
            backgroundTheme: bgBaseName,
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
        let base = baseBackgroundName(for: effectiveBg)
        let raw = effectiveBg.rawValue
        let legacyBase = (effectiveBg == .sunset) ? "海" : raw
        let candidates = [
            "\(base)_\(phaseSuffix(phase))",
            "\(legacyBase)_\(phaseSuffix(phase))",
            "\(raw)_\(phaseSuffix(phase))",
            base,
            legacyBase,
            raw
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
        // 海岸
        case (.sunset, .morning): colors = [UIColor(red: 0.60, green: 0.75, blue: 0.90, alpha: 1), UIColor(red: 0.85, green: 0.70, blue: 0.50, alpha: 1)]
        case (.sunset, .daytime): colors = [UIColor(red: 0.30, green: 0.60, blue: 0.85, alpha: 1), UIColor(red: 0.15, green: 0.40, blue: 0.70, alpha: 1)]
        case (.sunset, .evening): colors = [UIColor(red: 0.85, green: 0.40, blue: 0.30, alpha: 1), UIColor(red: 0.20, green: 0.15, blue: 0.35, alpha: 1)]
        case (.sunset, .night):   colors = [UIColor(red: 0.05, green: 0.08, blue: 0.20, alpha: 1), UIColor(red: 0.10, green: 0.15, blue: 0.35, alpha: 1)]
        // 大空
        case (.stars, .night):    colors = [UIColor(red: 0.02, green: 0.02, blue: 0.10, alpha: 1), UIColor(red: 0.08, green: 0.06, blue: 0.20, alpha: 1)]
        case (.stars, _):         colors = [UIColor(red: 0.40, green: 0.60, blue: 0.90, alpha: 1), UIColor(red: 0.20, green: 0.35, blue: 0.70, alpha: 1)]
        // 海底
        case (.seafloor, _):      colors = [UIColor(red: 0.02, green: 0.12, blue: 0.25, alpha: 1), UIColor(red: 0.05, green: 0.20, blue: 0.35, alpha: 1)]
        // 森
        case (.forest, _):        colors = [UIColor(red: 0.10, green: 0.30, blue: 0.15, alpha: 1), UIColor(red: 0.05, green: 0.15, blue: 0.10, alpha: 1)]
        // 桜
        case (.sakura, _):        colors = [UIColor(red: 0.90, green: 0.70, blue: 0.75, alpha: 1), UIColor(red: 0.60, green: 0.35, blue: 0.50, alpha: 1)]
        // 砂漠
        case (.desert, _):        colors = [UIColor(red: 0.85, green: 0.70, blue: 0.45, alpha: 1), UIColor(red: 0.50, green: 0.30, blue: 0.15, alpha: 1)]
        // 町
        case (.city, .night):     colors = [UIColor(red: 0.08, green: 0.08, blue: 0.15, alpha: 1), UIColor(red: 0.15, green: 0.12, blue: 0.25, alpha: 1)]
        case (.city, _):          colors = [UIColor(red: 0.50, green: 0.55, blue: 0.65, alpha: 1), UIColor(red: 0.30, green: 0.32, blue: 0.40, alpha: 1)]
        // 雪の町
        case (.snowycity, _):     colors = [UIColor(red: 0.75, green: 0.82, blue: 0.90, alpha: 1), UIColor(red: 0.40, green: 0.50, blue: 0.65, alpha: 1)]
        // 浜辺
        case (.beach, _):         colors = [UIColor(red: 0.55, green: 0.75, blue: 0.85, alpha: 1), UIColor(red: 0.30, green: 0.50, blue: 0.65, alpha: 1)]
        // 都会
        case (.urban, .night):    colors = [UIColor(red: 0.05, green: 0.05, blue: 0.12, alpha: 1), UIColor(red: 0.12, green: 0.10, blue: 0.22, alpha: 1)]
        case (.urban, _):         colors = [UIColor(red: 0.40, green: 0.42, blue: 0.50, alpha: 1), UIColor(red: 0.20, green: 0.22, blue: 0.30, alpha: 1)]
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

    private func addBubble(with message: String, tags: [BubbleTag] = [], privateTags: [String] = []) {
        // 投稿時のHapticフィードバック
        HapticManager.medium()

        let size: CGFloat = .random(in: effectiveBubbleSizeRange)
        let pos = makePosition(size: size)

        var pending = createBubble(position: pos, size: size, message: message, isMine: true, tags: tags)
        pending.privateTags = privateTags
        myBubbles.insert(pending, at: 0) // 先にUIへ反映

        FirestoreService.addBubble(pending) { result in
            switch result {
            case .success(let docId):
                // 成功時のHapticフィードバック
                HapticManager.success()
                AnalyticsService.postSubmitted(length: message.count)
                if let idx = myBubbles.firstIndex(where: { $0.id == pending.id }) {
                    myBubbles[idx].docId = docId
                    myBubbles[idx].privateTags = privateTags
                }
                PrivateTagStore.shared.setTags(privateTags, for: docId)

                myRecentMessages.insert((message: message, timestamp: Date()), at: 0)
                if myRecentMessages.count > 3 { myRecentMessages = Array(myRecentMessages.prefix(3)) }
                myMessageRotationIndex = 0

                // ★ タイムライン上の自分バブルを更新（bubbles 配列内で管理）
                self.addMyBubbleToArray()
                // ★ 反映順を統一: 画面内バブル更新後にウィジェットへ同期
                self.updateWidgetData()

                // つぶやきカウンターをインクリメント
                postCount += 1

                // 3回のつぶやきごとにインタースティシャル広告を表示
                if !premiumStatus.isPremium, postCount % 3 == 0 {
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
                if let idx = myBubbles.firstIndex(where: { $0.id == pending.id }) {
                    withAnimation { myBubbles.remove(at: idx) }
                }
            }
        }
    }

    private func deleteMyBubble(_ bubble: Bubble) {
        if let id = bubble.docId {
            FirestoreService.delete(docId: id) { result in
                switch result {
                case .success:
                    withAnimation { myBubbles.removeAll { $0.docId == id } }
                    refreshMyTimelineBubble()
                case .failure(let err):
                    print("delete error:", err)
                }
            }
        } else {
            withAnimation { myBubbles.removeAll { $0.id == bubble.id } }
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
            b.wobblePhase += 0.066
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
        softTapHaptic()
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

    private func explodeBubble(_ bubble: Bubble) {
        guard !bubbleTapLock else { return }
        bubbleTapLock = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if !showOverlay {
                bubbleTapLock = false
            }
        }
        // タップした瞬間にバブルを弾けさせる（メッセージ表示前）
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

        if bubble.isMine {
            explodeMyBubble(bubble)
            return
        }

        AnalyticsService.bubbleOpened(isMine: false)

        if let id = bubble.docId { lastPoppedDocId = id }
        selectedBubble = bubble

        // 弾けた後に少し間を置いてメッセージ表示
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            showOverlay = true
        }
        LocalAnalyticsCounters.incrementBubblePop()
    }

    /// 自分のバブルタップ：弾けた後にオーバーレイ表示
    private func explodeMyBubble(_ bubble: Bubble) {
        AnalyticsService.bubbleOpened(isMine: true)
        selectedBubble = bubble
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            showOverlay = true
        }
    }

    /// 自分バブルを「他バブルと重ならず、かつ見た目が必ず変わる」ように再配置
    private func relocateMyBubble(_ bubble: Bubble, message: String, docId: String?, timestamp: Date) -> Bubble {
        let others = bubbles.filter { $0.id != bubble.id }
        let minMove = max(44, bubble.size * 0.75)
        let minSizeDiff: CGFloat = 8

        func differentSize(from old: CGFloat) -> CGFloat {
            for _ in 0..<20 {
                let s = CGFloat.random(in: effectiveBubbleSizeRange)
                if abs(s - old) >= minSizeDiff { return s }
            }
            let range = effectiveBubbleSizeRange
            let expanded = min(range.upperBound, old + minSizeDiff)
            if abs(expanded - old) >= 1 { return expanded }
            return max(range.lowerBound, old - minSizeDiff)
        }

        // まずは「位置・サイズの両方が変わる」候補を厳しめに探索
        for _ in 0..<140 {
            let size = differentSize(from: bubble.size)
            let pos = makePosition(size: size)
            if hypot(pos.x - bubble.basePosition.x, pos.y - bubble.basePosition.y) < minMove { continue }

            var candidate = createBubble(position: pos, size: size, message: message, isMine: true)
            candidate.docId = docId
            candidate.timestamp = timestamp
            candidate.tailLeft = Bool.random()
            guard let placed = placeWithoutOverlap(candidate, against: others) else { continue }

            let moved = hypot(placed.basePosition.x - bubble.basePosition.x,
                              placed.basePosition.y - bubble.basePosition.y)
            let sizeDiff = abs(placed.size - bubble.size)
            if moved >= minMove && sizeDiff >= minSizeDiff {
                return placed
            }
        }

        // 最低保証: 重なり判定が厳しくても見た目は必ず変える
        var fallback = bubble
        fallback.message = message
        fallback.docId = docId
        fallback.timestamp = timestamp
        fallback.isMine = true
        fallback.size = differentSize(from: bubble.size)
        fallback.bubbleColorType = BubbleColor.randomFrom(selectedBubbleColors)
        fallback.tailLeft.toggle()
        let pos = makePosition(size: fallback.size)
        fallback.basePosition = pos
        fallback.position = pos
        return fallback
    }

    /// ★ 他人バブルをマージし、自分バブルとの重なりを解消
    private func mergeOtherBubbles(_ fetched: [Bubble]) {
        // 自分バブルを保持
        let myBub = bubbles.filter(\.isMine)
        if let mine = myBub.first { persistentMyBubble = mine }

        // 自分バブルを基準に、他人バブルの重なりをチェック→必要なら nudge
        var merged = myBub
        if merged.isEmpty, let fallbackMine = persistentMyBubble {
            merged.append(fallbackMine)
        }
        for b in fetched {
            guard let placed = placeWithoutOverlap(b, against: merged) else { continue }
            merged.append(placed)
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

        // 消失防止フォールバック（位置は最後の有効状態を再利用）
        if var fallback = persistentMyBubble {
            fallback.message = message
            fallback.docId = docId
            fallback.timestamp = timestamp
            fallback.isMine = true
            bubbles.append(fallback)
            persistentMyBubble = fallback
            return
        }

        // 最後の保険：最低限表示だけ維持
        let size: CGFloat = .random(in: effectiveBubbleSizeRange)
        let pos = makePosition(size: size)
        var b = createBubble(position: pos, size: size, message: message, isMine: true)
        b.docId = docId
        b.timestamp = timestamp
        bubbles.append(b)
        persistentMyBubble = b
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
        for _ in 0..<tryCount {
            let size = CGFloat.random(in: effectiveBubbleSizeRange)
            let pos  = makePosition(size: size)

            var b = createBubble(position: pos, size: size, message: message, isMine: false)
            b.timestamp = ts.dateValue()
            b.docId = doc.documentID
            guard let placed = placeWithoutOverlap(b, against: current) else { continue }
            b = placed

            if let last = lastLayoutByDocId[b.docId ?? ""] {
                let dist = hypot(last.pos.x - b.basePosition.x, last.pos.y - b.basePosition.y)
                let sizeDiff = abs(last.size - b.size)
                let minDist: CGFloat = max(24, b.size * 0.35)
                let minSize: CGFloat = 10
                if dist < minDist || sizeDiff < minSize {
                    continue
                }
            }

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

        // NGワードをフィルタリングしつつ1件補充
        func tryPick(from query: Query, then: @escaping (Bool) -> Void) {
            query.getDocuments { snapshot, error in
                if let error = error {
                    print("refill error:", error)
                    onAdded?(nil)
                    then(false)
                    return
                }

                let docs = prioritizedDocsByPreferredLanguage(snapshot?.documents ?? [])

                for doc in docs {
                    guard let b = candidateBubble(from: doc, current: bubbles, excluding: excluding) else { continue }

                    // NGワードチェック
                    if profanityFilterEnabled && containsBannedWord(in: b.message) {
                        continue
                    }

                    excluding.insert(doc.documentID)
                    DispatchQueue.main.async {
                        // 常にフェードインで出現させる
                        self.startBubbleFadeIn(for: b.id)
                        self.bubbles.append(b)
                        onAdded?(b)
                        then(true)
                    }
                    return
                }

                // 条件に合うものが見つからなかった
                then(false)
            }
        }

        // recent → older を試す
        tryPick(from: recentOtherPostsQuery()) { ok in
            if !ok {
                tryPick(from: olderOtherPostsQuery()) { okOlder in
                    if !okOlder {
                        onAdded?(nil)
                    }
                }
            }
        }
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
    }
    func clearAuthUID() {
        self.authUID = nil
        AnalyticsService.setUserID(userId)
        AnalyticsService.setAuthState("anonymous")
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

        migratePosts { res1 in
            switch res1 {
            case .failure(let e): completion(.failure(e))
            case .success:
                migrateLikes { res2 in
                    switch res2 {
                    case .failure(let e): completion(.failure(e))
                    case .success: completion(.success(()))
                    }
                }
            }
        }
    }
}

import FirebaseAuth

private func ensureAnonymousSignIn() {
    if Auth.auth().currentUser == nil {
        Auth.auth().signInAnonymously { result, error in
            if let u = result?.user {
                UserManager.shared.setAuthUID(u.uid)
                AuthState.shared.refresh()
            }
        }
    } else if let u = Auth.auth().currentUser {
        UserManager.shared.setAuthUID(u.uid)
        AuthState.shared.refresh()
    }
}

enum FirestoreService {
    static let db = Firestore.firestore()

    /// 追加：必ず document() → setData() で docId を返す
    static func addBubble(_ bubble: Bubble, completion: @escaping (Result<String, Error>) -> Void) {
        let ref = db.collection("bubbles").document()
        let currentUserId = UserManager.shared.userId
        // ★ デバッグ: 投稿時のuserIdを確認（実際にFirestoreに保存される値）
        print("💾 [FirestoreService.addBubble] userId=\(currentUserId), authUID=\(UserManager.shared.authUID ?? "nil"), firebaseUID=\(Auth.auth().currentUser?.uid ?? "nil")")
        let data: [String: Any] = [
            "message": bubble.message,
            "x": bubble.position.x,
            "y": bubble.position.y,
            "size": bubble.size,
            "timestamp": Timestamp(date: bubble.timestamp),
            "userId": currentUserId,
            "tags": bubble.tags.map(\.rawValue)
        ]
        ref.setData(data) { err in
            if let err = err { completion(.failure(err)) }
            else { completion(.success(ref.documentID)) }
        }
    }

    static func updateMessage(docId: String, newMessage: String, completion: @escaping (Result<Void, Error>) -> Void) {
        db.collection("bubbles").document(docId).updateData(["message": newMessage]) { err in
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

enum DataPurgeService {
    static func purgeAll(for uid: String, completion: @escaping (Result<Void, Error>) -> Void) {
        let db = Firestore.firestore()
        let bubblesCol = db.collection("bubbles")
        let likesCol   = db.collection("users").document(uid).collection("liked_bubbles")

        func batchDelete(query: Query, done: @escaping (Result<Void, Error>) -> Void) {
            query.limit(to: 500).getDocuments { snap, err in
                if let err = err { done(.failure(err)); return }
                guard let docs = snap?.documents, !docs.isEmpty else {
                    done(.success(()))
                    return
                }
                let batch = db.batch()
                docs.forEach { batch.deleteDocument($0.reference) }
                batch.commit { err in
                    if let err = err { done(.failure(err)) }
                    else { batchDelete(query: query, done: done) }
                }
            }
        }

        let myPostsQ = bubblesCol.whereField("userId", isEqualTo: uid)
        let myLikesQ = likesCol

        batchDelete(query: myPostsQ) { res1 in
            switch res1 {
            case .failure(let e): completion(.failure(e))
            case .success():
                batchDelete(query: myLikesQ) { res2 in
                    switch res2 {
                    case .failure(let e): completion(.failure(e))
                    case .success(): completion(.success(()))
                    }
                }
            }
        }
    }
}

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
        let dayPhase = BubbleSNSView.DayPhase.from()
        let suffix: String = {
            switch dayPhase {
            case .morning: return "_morning"
            case .daytime: return "_day"
            case .evening: return "_evening"
            case .night:   return "_night"
            }
        }()
        let bases = ["桜", "大空", "海岸", "都会"]
        let base = bases[Int.random(in: 0..<bases.count)]
        return base + suffix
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
            .padding(.top, max(geo.safeAreaInsets.top, 12))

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
            .padding(.top, max(geo.safeAreaInsets.top, 12))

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
            .offset(y: isCompact ? -46 : -62)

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
                            Text(isChecked ? (L.isEn ? "Agreed" : "同意済み") : (L.isEn ? "Tap to agree" : "タップして同意"))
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
            .offset(y: termsAppeared ? (isCompact ? -22 : -30) : 25)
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
        let ratio: CGFloat = isCompact ? 0.235 : 0.245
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

    private var heroTitle: String { L.isEn ? "Whisper more freely" : "つぶやきを\nもっと自由に" }
    private var restoreLabel: String { L.isEn ? "Restore Purchases" : "購入を復元" }
    private var loadingLabel: String { L.isEn ? "Loading plans..." : "プランを読み込み中..." }
    private var noPlanLabel: String { L.isEn ? "No plans available right now." : "現在利用可能なプランがありません。" }
    private var agreementNote: String {
        L.isEn
        ? "By subscribing, you agree to the Terms of Use and Privacy Policy."
        : "登録を行うことで、利用規約とプライバシーポリシーに同意したものとみなされます。"
    }
    private var purchaseFailedLabel: String { L.isEn ? "Purchase failed. Please try again." : "購入に失敗しました。再度お試しください。" }
    private var restoreFailedLabel: String { L.isEn ? "Restore failed. Please try again." : "復元に失敗しました。再度お試しください。" }
    private var notSubscribedLabel: String { L.isEn ? "No active subscription was found." : "有効なサブスクリプションが見つかりませんでした。" }

    private var featureRows: [(icon: String, title: String, subtitle: String)] {
        if L.isEn {
            return [
                ("nosign", "Ad-free", "Seamless experience"),
                ("dial.low", "Bubble count (0-10)", "More or less, as you like"),
                ("photo.on.rectangle.angled", "Premium backgrounds", "Another scene beyond the bubbles"),
                ("tag", "Custom tags", "Organize your memories with private labels"),
                ("eye.slash", "Profanity filter", "Focus only on what you want to read"),
                ("pencil.and.scribble", "Edit your bubble text", "Refine your words anytime")
            ]
        }
        return [
            ("nosign", "広告フリー", "シームレスな体験を"),
            ("dial.low", "バブルの数変更（0個〜10個）", "多くても、少なくても"),
            ("photo.on.rectangle.angled", "プレミアム背景解放", "泡の向こうに、もうひとつの景色"),
            ("tag", "オリジナルタグ作成", "自分だけのラベルで、記憶をそっと整理"),
            ("eye.slash", "暴言・汚言フィルター", "自分の見たい投稿だけに絞る"),
            ("pencil.and.scribble", "バブルの内容編集", "気づいたとき、書きなおせばいい")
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

                            Text(L.isEn ? "Unlock the full experience" : "すべての機能を解放しよう")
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
        }
    }

    @ViewBuilder
    private var paywallBackground: some View {
        ZStack {
            if let ui = UIImage(named: "都会_night") ?? UIImage(named: "都会") {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 1)
                    .overlay(
                        LinearGradient(
                            colors: [
                                Color.black.opacity(0.55),
                                Color(red: 0.03, green: 0.05, blue: 0.15).opacity(0.45),
                                Color.black.opacity(0.65)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            } else {
                Color.black
            }
        }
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
                            Text(L.isEn ? "BEST" : "おすすめ")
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
                Text(L.isEn ? "Continue" : "はじめる")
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
        if L.isEn { return .custom("AvenirNext-DemiBold", size: size) }
        return .custom("ZenKurenaido-Regular", size: size)
    }

    private func paywallBoldFont(_ size: CGFloat) -> Font {
        if L.isEn { return .custom("AvenirNext-DemiBold", size: size) }
        return .custom("ZenMaruGothic-Medium", size: size)
    }

    private func paywallRegularFont(_ size: CGFloat) -> Font {
        if L.isEn { return .custom("AvenirNext-Regular", size: size) }
        return .custom("ZenKurenaido-Regular", size: size)
    }

    private func packageTitle(for package: Package) -> String {
        switch package.packageType {
        case .annual: return L.isEn ? "Yearly" : "年間"
        case .monthly: return L.isEn ? "Monthly" : "毎月"
        case .weekly: return L.isEn ? "Weekly" : "毎週"
        case .lifetime: return L.isEn ? "Lifetime" : "買い切り"
        default: return package.storeProduct.localizedTitle
        }
    }

    private func packageSubtitle(for package: Package) -> String {
        switch package.packageType {
        case .annual: return L.isEn ? "For people who make this a ritual" : "ここを日常にしたい方へ"
        case .monthly: return L.isEn ? "Try with flexibility" : "気軽に試したい方へ"
        case .weekly: return L.isEn ? "Short-term trial" : "短期で試したい方へ"
        case .lifetime: return L.isEn ? "One-time unlock" : "一度の購入でずっと"
        default: return package.storeProduct.localizedDescription
        }
    }

    private func priceText(for package: Package) -> String {
        let unit: String
        if L.isEn {
            switch package.packageType {
            case .annual: unit = "/yr"
            case .monthly: unit = "/mo"
            case .weekly: unit = "/wk"
            default: unit = ""
            }
        } else {
            switch package.packageType {
            case .annual: unit = "/年"
            case .monthly: unit = "/月"
            case .weekly: unit = "/週"
            default: unit = ""
            }
        }
        #if targetEnvironment(simulator)
        if !L.isEn, let simulatedJPY = simulatorJapanesePriceText(for: package) {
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
    // ★ デバッグ: 投稿時のuserIdを確認
    print("💾 [投稿保存] userId=\(currentUserId), authUID=\(UserManager.shared.authUID ?? "nil"), firebaseUID=\(Auth.auth().currentUser?.uid ?? "nil")")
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
    init() {
            Purchases.configure(withAPIKey: "appl_VTjvzwwnTQKjPunhuJKMLpxzCge")
        }
    var body: some Scene {
        WindowGroup {
            BubbleSNSView()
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
                    // 検証用: water://setbg?type=stars などで背景を切り替える
                    if url.host == "setbg",
                       let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                       let typeValue = comps.queryItems?.first(where: { $0.name == "type" })?.value {
                        let map: [String: String] = [
                            "sunset": "海岸",
                            "forest": "森",
                            "stars": "大空",
                            "desert": "砂漠",
                            "city": "町",
                            "seafloor": "海底",
                            "sakura": "桜",
                            "snowycity": "雪の町",
                            "beach": "浜辺",
                            "urban": "都会"
                        ]
                        let raw = map[typeValue.lowercased()] ?? typeValue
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

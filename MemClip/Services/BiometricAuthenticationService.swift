import Combine
import Foundation
import LocalAuthentication

struct BiometricAuthenticationAvailability {
    let canAuthenticate: Bool
    let biometryName: String
    let systemImage: String
    let detailText: String

    static func current() -> BiometricAuthenticationAvailability {
        let context = LAContext()
        var error: NSError?
        let canAuthenticate = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)

        if canAuthenticate {
            return BiometricAuthenticationAvailability(
                canAuthenticate: true,
                biometryName: Self.biometryName(for: context.biometryType),
                systemImage: Self.systemImage(for: context.biometryType),
                detailText: String(localized: "开启后，MemClip 每次打开或从后台返回时都会先请求系统生物识别。")
            )
        }

        return BiometricAuthenticationAvailability(
            canAuthenticate: false,
            biometryName: String(localized: "Face ID / Touch ID"),
            systemImage: "lock.slash",
            detailText: Self.message(for: error)
        )
    }

    private static func biometryName(for type: LABiometryType) -> String {
        switch type {
        case .faceID:
            String(localized: "Face ID")
        case .touchID:
            String(localized: "Touch ID")
        case .opticID:
            String(localized: "Optic ID")
        case .none:
            String(localized: "Face ID / Touch ID")
        @unknown default:
            String(localized: "生物识别")
        }
    }

    private static func systemImage(for type: LABiometryType) -> String {
        switch type {
        case .faceID:
            "faceid"
        case .touchID:
            "touchid"
        case .opticID:
            "eye"
        case .none:
            "lock"
        @unknown default:
            "lock"
        }
    }

    static func message(for error: Error?) -> String {
        guard let error else {
            return String(localized: "此设备没有可用生物识别，无法启用 App 解锁。")
        }

        let nsError = error as NSError
        guard let code = LAError.Code(rawValue: nsError.code) else {
            return String(localized: "认证失败，请重试。")
        }

        switch code {
        case .biometryNotAvailable:
            return String(localized: "此设备没有可用生物识别，无法启用 App 解锁。")
        case .biometryNotEnrolled:
            return String(localized: "请先在系统设置中录入 Face ID 或 Touch ID。")
        case .biometryLockout:
            return String(localized: "生物识别已被系统锁定，请先在系统层解锁后重试。")
        case .passcodeNotSet:
            return String(localized: "此设备没有设置密码，无法使用生物识别。")
        case .userCancel, .appCancel, .systemCancel:
            return String(localized: "认证已取消。")
        case .authenticationFailed:
            return String(localized: "认证失败，请重试。")
        default:
            return String(localized: "认证失败，请重试。")
        }
    }
}

enum BiometricAuthenticationResult {
    case success
    case failure(String)
}

@MainActor
final class BiometricAuthenticationService: ObservableObject {
    @Published private(set) var availability = BiometricAuthenticationAvailability.current()

    func refreshAvailability() {
        availability = BiometricAuthenticationAvailability.current()
    }

    func authenticate(reason: String) async -> BiometricAuthenticationResult {
        let context = LAContext()
        context.localizedCancelTitle = String(localized: "取消")

        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
            availability = BiometricAuthenticationAvailability.current()
            return .failure(BiometricAuthenticationAvailability.message(for: error))
        }

        availability = BiometricAuthenticationAvailability.current()

        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, error in
                if success {
                    continuation.resume(returning: .success)
                } else {
                    continuation.resume(returning: .failure(BiometricAuthenticationAvailability.message(for: error)))
                }
            }
        }
    }
}

import Combine
import Foundation

@MainActor
final class AppSecuritySettingsStore: ObservableObject {
    @Published var requiresBiometricUnlock: Bool {
        didSet { save() }
    }

    private static let userDefaultsKey = "app.security.requiresBiometricUnlock.v1"

    init() {
        self.requiresBiometricUnlock = UserDefaults.standard.bool(forKey: Self.userDefaultsKey)
    }

    private func save() {
        UserDefaults.standard.set(requiresBiometricUnlock, forKey: Self.userDefaultsKey)
    }
}

import CryptoKit
import Foundation
import Security

// The Keychain ties each key to the exact build that may read it unless the app has an Apple team ID, so every
// new Mindsurf build used to ask for the Mac password again. This helper reads the keys instead. It is built and
// signed once and then copied unchanged into each build (scripts/key_helper.sh), so its approval lasts.
// Any edit to this file makes a new helper, which costs the user one more approval per key.

@objc(MindsurfKeyService) protocol MindsurfKeyService {
    func read(_ account: String, quietly: Bool, reply: @escaping (OSStatus, Data?) -> Void)
    func save(_ data: Data, account: String, reply: @escaping (OSStatus) -> Void)
    func remove(_ account: String, reply: @escaping (OSStatus) -> Void)
}

#if KEY_HELPER_TEST
let service = "app.mindsurf.kctest.byok", clientID = "app.mindsurf.kctest"
#else
let service = "app.mindsurf.mac.byok", clientID = "app.mindsurf.mac"
#endif

final class Keys: NSObject, MindsurfKeyService {
    private func query(_ account: String) -> [String: Any]? {
        guard account.hasSuffix("_api_key") else { return nil }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func read(_ account: String, quietly: Bool, reply: @escaping (OSStatus, Data?) -> Void) {
        guard var q = query(account) else { return reply(errSecParam, nil) }
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        if quietly { q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail }
        var result: AnyObject?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        reply(status, status == errSecSuccess ? result as? Data : nil)
    }

    func save(_ data: Data, account: String, reply: @escaping (OSStatus) -> Void) {
        guard var q = query(account) else { return reply(errSecParam) }
        let values: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(q as CFDictionary, values as CFDictionary)
        guard status == errSecItemNotFound else { return reply(status) }
        q.merge(values) { $1 }
        reply(SecItemAdd(q as CFDictionary, nil))
    }

    func remove(_ account: String, reply: @escaping (OSStatus) -> Void) {
        guard let q = query(account) else { return reply(errSecParam) }
        reply(SecItemDelete(q as CFDictionary))
    }
}

/// Only an app with Mindsurf's identifier, signed by the certificate that signed this helper, may ask.
func clientRequirement() -> String? {
    var code: SecCode?, file: SecStaticCode?, info: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
          SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
          SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let chain = (info as? [String: Any])?[kSecCodeInfoCertificates as String] as? [SecCertificate],
          let leaf = chain.first else { return nil }
    // Code requirements name certificates by SHA-1.
    let sha1 = Insecure.SHA1.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
    return "identifier \"\(clientID)\" and certificate leaf = H\"\(sha1)\""
}

final class Gate: NSObject, NSXPCListenerDelegate {
    let requirement = clientRequirement()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard let requirement else { return false }
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: MindsurfKeyService.self)
        connection.exportedObject = Keys()
        connection.resume()
        return true
    }
}

let gate = Gate()
let listener = NSXPCListener.service()
listener.delegate = gate
listener.resume()

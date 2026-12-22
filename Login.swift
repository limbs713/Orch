import Foundation
import Security

struct Login: Codable, Sendable {
    let username: String
    let password: String

    private static func query(_ origin: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.orch.vmodel.demo.ticket",
         kSecAttrAccount as String: origin]
    }

    private static func check(_ status: OSStatus, _ action: String) throws {
        guard status != errSecSuccess else { return }
        if status == errSecUserCanceled || status == errSecAuthFailed {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: "키체인 접근이 거부되었습니다. 다시 시도해 주세요."
            ])
        }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
            NSLocalizedDescriptionKey: "키체인에서 로그인 정보를 \(action)하지 못했습니다. (오류 \(status))"
        ])
    }

    static func load(origin: String) throws -> Login? {
        var request = query(origin)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        try check(status, "조회")
        guard let data = result as? Data, let login = try? JSONDecoder().decode(Login.self, from: data) else {
            throw NSError(domain: "Orch.Login", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "저장된 로그인 정보를 읽을 수 없습니다. 다시 입력해 주세요."
            ])
        }
        return login
    }

    // 키체인 확인 창이 떠 있는 동안 호출 스레드가 막히므로 메인 액터 밖에서 조회합니다.
    static func loadDetached(origin: String) async throws -> Login? {
        try await Task.detached { try load(origin: origin) }.value
    }

    func save(origin: String) throws {
        var request = Self.query(origin)
        let data = try JSONEncoder().encode(self)
        let changes = [kSecValueData as String: data]
        var status = SecItemUpdate(request as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            request[kSecValueData as String] = data
            status = SecItemAdd(request as CFDictionary, nil)
        }
        try Self.check(status, "저장")
    }

    static func remove(origin: String) throws {
        let status = SecItemDelete(query(origin) as CFDictionary)
        if status != errSecItemNotFound { try check(status, "삭제") }
    }
}

#if LOGIN_CHECK
@main struct LoginCheck {
    static func main() throws {
        guard SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { throw CancellationError() }
        let origin = "https://\(UUID().uuidString).invalid"
        defer { try? Login.remove(origin: origin) }
        for _ in 0..<2 {
            let login = Login(username: UUID().uuidString, password: UUID().uuidString)
            try login.save(origin: origin)
            let saved = try Login.load(origin: origin)
            precondition(saved?.username == login.username && saved?.password == login.password)
            let other = try Login.load(origin: origin + ":8443")
            precondition(other == nil)
        }
        try Login.remove(origin: origin)
        let deleted = try Login.load(origin: origin)
        precondition(deleted == nil)
        print("Keychain save, update, origin isolation and removal passed")
    }
}
#endif

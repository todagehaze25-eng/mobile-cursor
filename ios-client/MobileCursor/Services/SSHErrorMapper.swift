import Foundation

enum SSHErrorMapper {
    static func russian(_ error: Error) -> String {
        let raw = error.localizedDescription
        let lower = raw.lowercased()

        if lower.contains("disconnected") || raw.contains("ClientHandshakeHandler") {
            return """
            SSH-соединение оборвалось на handshake.
            Проверьте: IP доступен, порт \(22) открыт, пароль/ключ верные, на сервере разрешён PasswordAuthentication или PubkeyAuthentication.
            Технически: \(short(raw))
            """
        }
        if lower.contains("authentication") || lower.contains("auth") {
            return "Неверный логин/пароль или SSH-ключ. \(short(raw))"
        }
        if lower.contains("timed out") || lower.contains("timeout") {
            return "Таймаут SSH. Сервер не отвечает на порту 22 (firewall / wrong IP)."
        }
        if lower.contains("connection refused") {
            return "Connection refused — SSH-демон не слушает этот порт."
        }
        if lower.contains("nodename") || lower.contains("host") && lower.contains("not known") {
            return "Не удалось разрешить hostname. Проверьте IP."
        }
        if let provision = error as? ProvisionError {
            return provision.errorDescription ?? raw
        }
        return short(raw)
    }

    private static func short(_ raw: String) -> String {
        // Strip noisy Citadel nested type paths
        if raw.count > 180 {
            return String(raw.prefix(160)) + "…"
        }
        return raw
    }
}

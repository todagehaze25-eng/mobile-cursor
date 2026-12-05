import Foundation

enum SSHErrorMapper {
    static func russian(_ error: Error) -> String {
        let raw = error.localizedDescription
        let lower = raw.lowercased()

        if lower.contains("sftp") || raw.contains("SFTPMessage") || raw.contains("Status error") {
            return "Ошибка передачи файлов по SSH. Попробуйте ещё раз — загрузка идёт через shell (без SFTP). \(short(raw))"
        }
        if lower.contains("disconnected") || raw.contains("ClientHandshakeHandler") {
            return """
            SSH оборвался на handshake. Проверьте IP, порт, пароль/ключ и что sshd запущен.
            \(short(raw))
            """
        }
        if lower.contains("authentication") || lower.contains("auth") {
            return "Неверный логин/пароль или SSH-ключ."
        }
        if lower.contains("timed out") || lower.contains("timeout") {
            return "Таймаут SSH. Сервер не отвечает (firewall / неверный IP/порт)."
        }
        if lower.contains("connection refused") {
            return "Connection refused — SSH не слушает этот порт."
        }
        if let provision = error as? ProvisionError {
            return provision.errorDescription ?? raw
        }
        return short(raw)
    }

    private static func short(_ raw: String) -> String {
        raw.count > 160 ? String(raw.prefix(150)) + "…" : raw
    }
}

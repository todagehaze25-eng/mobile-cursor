import Foundation
import Combine

final class WebSocketClient: NSObject, ObservableObject, URLSessionWebSocketDelegate {
    private let keychain: KeychainStore
    private var session: URLSession!
    private var task: URLSessionWebSocketTask?
    private let subject = PassthroughSubject<WSEvent, Never>()
    var eventPublisher: AnyPublisher<WSEvent, Never> { subject.eraseToAnyPublisher() }
    @Published var isConnected = false
    private var pingTimer: Timer?
    private var shouldRun = false

    init(keychain: KeychainStore) {
        self.keychain = keychain
        super.init()
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = true
        // Allow self-signed certs from bootstrap
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: .main)
    }

    func connect() {
        shouldRun = true
        guard let cfg = keychain.loadServerConfig() else { return }
        task?.cancel(with: .goingAway, reason: nil)
        task = session.webSocketTask(with: cfg.wsURL)
        task?.resume()
        receiveLoop()
        startPing()
    }

    func disconnect() {
        shouldRun = false
        pingTimer?.invalidate()
        task?.cancel(with: .goingAway, reason: nil)
        isConnected = false
    }

    func reconnectIfNeeded() async {
        if !isConnected && shouldRun {
            connect()
        }
    }

    func send(type: String, payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: ["type": type, "payload": payload]),
              let text = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(text)) { _ in }
    }

    private func startPing() {
        pingTimer?.invalidate()
        pingTimer = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { [weak self] _ in
            self?.send(type: "ping", payload: [:])
        }
    }

    private func receiveLoop() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure:
                self.isConnected = false
                if self.shouldRun {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.connect() }
                }
            case .success(let message):
                self.isConnected = true
                if case .string(let text) = message,
                   let data = text.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let event = WSEvent(json: json) {
                    self.subject.send(event)
                }
                self.receiveLoop()
            }
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // Trust self-signed bootstrap cert
        if let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        isConnected = true
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        isConnected = false
    }
}

import Foundation
import UIKit

protocol PoTokenProvider: AnyObject {
    func fetchSessionToken(
        identifier: String,
        client: String,
        completion: @escaping (Result<String, Error>) -> Void
    )
    func invalidateToken(identifier: String)
}

final class RemotePoTokenService: NSObject, PoTokenProvider, UIWebViewDelegate {
    enum ProviderError: Error {
        case notReady
        case badResponse
    }

    static let shared = RemotePoTokenService()

    private let reqKey = "O43z0dpjhgX20SCx4KAo"
    private let apiKey = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"
    private let solverURL = "https://raw.githubusercontent.com/huynhsang0603/opaline-32bit/refs/heads/legacy/ios9-integration/solver/challenge_solver.html"

    private var webView: UIWebView?
    private var isBooting = false
    private var isReady = false
    private var renewAt: Date?
    private var waiters: [(binding: String, key: String, cb: (Result<String, Error>) -> Void)] = []
    private var cache: [String: (token: String, date: Date)] = [:]
    private let lock = NSLock()

    func fetchSessionToken(
        identifier: String,
        client: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let binding = resolveBinding(fallback: identifier)
        let key = "\(client)|\(binding)"
        if let hit = getCached(key) {
            AppLog.poToken("on-device cache hit for \(key)")
            completion(.success(hit))
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.enqueueMint(binding: binding, key: key, completion: completion)
        }
    }

    func invalidateToken(identifier: String) {
        lock.lock()
        cache = cache.filter { !$0.key.hasSuffix("|\(identifier)") }
        lock.unlock()
    }

    private func resolveBinding(fallback: String) -> String {
        if let channelId = UserDefaults.standard.string(forKey: "ownChannelId"), !channelId.isEmpty {
            return channelId
        }
        return fallback
    }

    private func getCached(_ key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let item = cache[key], Date().timeIntervalSince(item.date) < 1800 else { return nil }
        return item.token
    }

    private func storeCached(_ token: String, for key: String) {
        lock.lock()
        cache[key] = (token, Date())
        lock.unlock()
    }

    private funcwaiters append(binding: String, key: String, completion: @escaping (Result<String, Error>) -> Void) {
        if isReady, let exp = renewAt, exp > Date() {
            mintNow(binding: binding, key: key, completion: completion)
            return
        }
        waiters.append((binding, { [weak self] res in
            if case .success(let tok) = res { self?.storeCached(tok, for: key) }
            completion(res)
        }))
        if !isBooting {
            bootWebView()
        }
    }

    private func bootWebView() {
        isBooting = true
        isReady = false
        loadSolverHTML { [weak self] html in
            DispatchQueue.main.async {
                guard let self, let html else {
                    self?.failAllWaiters(ProviderError.notReady)
                    return
                }
                if self.webView == nil {
                   let wv = UIWebView(frame: CGRect(x: -500, y: -500, width: 100, height: 100))
wv.delegate = self
UIApplication.shared.keyWindow?.addSubview(wv)
self.webView = wv
wv.loadHTMLString(html, baseURL: URL(string: "https://youtube.com"))}

            }
        }
    }

    private func loadSolverHTML(completion: @escaping (String?) -> Void) {
        if let saved = UserDefaults.standard.string(forKey: "yt_po_solver_html"), saved.contains("mintPOToken") {
            completion(saved)
            return
        }
        guard let url = URL(string: solverURL) else { completion(nil); return }
        URLSession.shared.dataTask(with: url) { data, _, _ in
            if let data, let html = String(data: data, encoding: .utf8), html.contains("mintPOToken") {
                UserDefaults.standard.set(html, forKey: "yt_po_solver_html")
                completion(html)
            } else {
                completion(nil)
            }
        }.resume()
    }

   func webView(_ webView: UIWebView, shouldStartLoadWith request: URLRequest, navigationType: UIWebView.NavigationType) -> Bool {
    guard let u = request.url?.absoluteString else { return true }
    if u.hasPrefix("status://") {
        let st = String(u.dropFirst(9))
        if st == "scriptsLoaded" { fetchChallenge() }
        else if st == "vmReady" { _ = webView.stringByEvaluatingJavaScript(from: "createPOSignalOutput()") }
        else if st == "poReady" { isReady = true; isBooting = false; flushWaiters() }
        return false
    }
    if u.hasPrefix("botguard-response://") {
        let raw = String(u.dropFirst(20))
        fetchIntegrityToken(bgResponse: raw.removingPercentEncoding ?? raw)
        return false
    }
    return true
}


    private func fetchChallenge() {
        postAttestation(method: "Create", body: ["request_key": reqKey]) { [weak self] json in
            guard let self,
                  let scrambled = json?.values.first(where: { ($0 as? String)?.count ?? 0 > 100 }) as? String,
                  let parts = self.descramble(scrambled), parts.count >= 6,
                  let program = parts[4] as? String,
                  let globalName = parts[5] as? String else {
                DispatchQueue.main.async { self?.failAllWaiters(ProviderError.badResponse) }
                return
            }
            let script = (parts[1] as? [String])?.first(where: { !$0.isEmpty }) ?? (parts[1] as? String) ?? ""
            DispatchQueue.main.async {
               _ = self.webView?.stringByEvaluatingJavaScript(from: script)
_ = self.webView?.stringByEvaluatingJavaScript(from: "runBotguardChallenge(\(self.jsonLit(program)), \(self.jsonLit(globalName)))")

                    let js = "runBotguardChallenge(\(self.jsonLit(program)), \(self.jsonLit(globalName)))"
                    self.webView?.evaluateJavaScript(js, completionHandler: nil)
                }
            }
        }
    }

      private func fetchIntegrityToken(bgResponse: String) {
        postAttestation(
            method: "GenerateIT",
            body: ["request_key": reqKey, "botguard_response": bgResponse]
        ) { [weak self] json in
            guard let self, let token = json?["integrityToken"] as? String, !token.isEmpty else {
                DispatchQueue.main.async { self?.failAllWaiters(ProviderError.badResponse) }
                return
            }
            let ttl = (json?["estimatedTtlSecs"] as? Double) ?? 3600
            DispatchQueue.main.async {
                self.renewAt = Date().addingTimeInterval(ttl * 0.8)
                _ = self.webView?.stringByEvaluatingJavaScript(from: "processIntegrityToken(\(self.jsonLit(token)))")
            }
        }
    }


    private func mintNow(binding: String, key: String, completion: @escaping (Result<String, Error>) -> Void) {
        let js = "mintPOToken(\(jsonLit(binding)))"
        let tok = webView?.stringByEvaluatingJavaScript(from: "mintPOToken(\(jsonLit(binding)))") ?? ""
if !tok.isEmpty { storeCached(tok, for: key); completion(.success(tok)) }
else { completion(.failure(ProviderError.notReady)) }

            if let tok = val as? String, !tok.isEmpty {
                AppLog.poToken("on-device minted pot len=\(tok.count)")
                self?.storeCached(tok, for: key)
                completion(.success(tok))
            } else {
                completion(.failure(ProviderError.notReady))
            }
        }
    }

    private func flushWaiters() {
        let pending = waiters
        waiters.removeAll()
       for item in pending { mintNow(binding: item.binding, key: item.key, completion: item.cb) }
    }

    private func failAllWaiters(_ error: Error) {
        isBooting = false
        isReady = false
        let pending = waiters
        waiters.removeAll()
        pending.forEach {$0.cb(.failure(error)) }
    }

    private func descramble(_ scrambled: String) -> [Any]? {
        guard let raw = Data(base64Encoded: scrambled) else { return nil }
        let decoded = Data(raw.map { $0 &+ 97 })
        return (try? JSONSerialization.jsonObject(with: decoded)) as? [Any]
    }

    private func postAttestation(method: String, body: [String: Any], completion: @escaping ([String: Any]?) -> Void) {
        guard let url = URL(string: "https://www.youtube.com/api/jnn/v1/\(method)?noauth=1"),
              let payload = try? JSONSerialization.data(withJSONObject: body) else {
            completion(nil)
            return
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.httpBody = payload
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("grpc-web-javascript/0.1", forHTTPHeaderField: "x-user-agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data, let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(nil)
                return
            }
            completion(json)
        }.resume()
    }

    private func jsonLit(_ str: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [str]),
              let arr = String(data: data, encoding: .utf8),
              arr.count >= 2 else { return "\"\"" }
return String(arr.dropFirst().dropLast())
}
}

import Foundation
import UIKit
protocol PoTokenProvider: AnyObject {
    func fetchSessionToken(
        identifier: String,
        client: String,
        completion: @escaping (Result<String, Error>) -> Void
    )
}




final class RemotePoTokenService: NSObject, PoTokenProvider, UIWebViewDelegate {
    static let shared = RemotePoTokenService()

    private let requestKey = "O43z0dpjhgX20SCx4KAo"
    private let apiKey = "AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw"

    private let lock = NSLock()
    private var webView: UIWebView?
    private var safeScript: String?
    private var program: String?
    private var globalName: String?
    private var renewAfter: Date?

    private var started = false
    private var ready = false
    private var waiters: [(String, (Result<String, Error>) -> Void)] = []

    private override init() {
        super.init()
    }

    func fetchSessionToken(
        identifier: String,
        client: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard !identifier.isEmpty else {
            completion(.failure(NSError(domain: "PoToken", code: 1, userInfo: nil)))
            return
        }

        lock.lock()
        let isReadyNow = ready && (renewAfter == nil || renewAfter! > Date())
        if isReadyNow {
            lock.unlock()
            mintOnMain(identifier: identifier, completion: completion)
            return
        }

        waiters.append((identifier, completion))
        let shouldStart = !started || (renewAfter != nil && renewAfter! <= Date())
        if shouldStart {
            started = true
            ready = false
        }
        lock.unlock()

        if shouldStart {
            DispatchQueue.main.async {
                self.loadSolver()
            }
        }
    }

    // MARK: - Step 1: Load Solver HTML

    private func loadSolver() {
        let htmlPath = Bundle.main.path(forResource: "challenge_solver", ofType: "html")
            ?? Bundle.main.path(forResource: "challenge_solver", ofType: "html", inDirectory: "solver")

        guard let path = htmlPath,
              let html = try? String(contentsOfFile: path, encoding: .utf8),
              !html.isEmpty else {
            AppLog.player("[PoToken] solver HTML not found in Bundle")
            failAllWaiters()
            return
        }

        if webView == nil {
            let wv = UIWebView(frame: CGRect(x: -500, y: -500, width: 100, height: 100))
            wv.delegate = self
            if let window = UIApplication.shared.keyWindow ?? UIApplication.shared.windows.first {
                window.addSubview(wv)
            }
            webView = wv
        }

        AppLog.player("[PoToken] loading solver (\(html.count / 1024) KB)")
        webView?.loadHTMLString(html, baseURL: URL(string: "https://www.youtube.com"))
    }

    // MARK: - UIWebViewDelegate

    func webView(
        _ webView: UIWebView,
        shouldStartLoadWith request: URLRequest,
        navigationType: UIWebView.NavigationType
    ) -> Bool {
        guard let urlStr = request.url?.absoluteString else { return true }

        if urlStr.hasPrefix("status://") {
            let status = String(urlStr.dropFirst("status://".count))
                .removingPercentEncoding ?? ""
            AppLog.player("[PoToken] status: \(status)")

            if status == "scriptsLoaded" {
                DispatchQueue.global(qos: .userInitiated).async {
                    self.requestChallenge()
                }
            } else if status == "vmReady" {
                askBotguard()
            } else if status == "poReady" {
                lock.lock()
                ready = true
                let pending = waiters
                waiters.removeAll()
                lock.unlock()

                AppLog.player("[PoToken] minter ready, flushing \(pending.count) waiter(s)")
                for (id, cb) in pending {
                    mintOnMain(identifier: id, completion: cb)
                }
            }
            return false
        }

        if urlStr.hasPrefix("botguard-response://") {
            let raw = String(urlStr.dropFirst("botguard-response://".count))
            let answer = raw.removingPercentEncoding ?? ""
            AppLog.player("[PoToken] botguard response: \(answer.count) chars")
            DispatchQueue.global(qos: .userInitiated).async {
                self.requestIntegrityToken(botguardResponse: answer)
            }
            return false
        }

        return true
    }

    func webView(_ webView: UIWebView, didFailLoadWithError error: Error) {
        AppLog.player("[PoToken] webView load failed: \(error.localizedDescription)")
        failAllWaiters()
    }

    // MARK: - Step 2: Create Challenge

    private func askAttestation(method: String, body: [String: Any]) -> [String: Any]? {
       let endpoint = "https://youtube.com" + "/api/jnn/v1/" + method + "?noauth=1"
       guard let url = URL(string: endpoint),

              let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            return nil
        }

               var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15.0)
        req.httpMethod = "POST"
       req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36", forHTTPHeaderField: "User-Agent")

        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("2", forHTTPHeaderField: "x-goog-api-format-version")
        req.setValue("https://youtube.com", forHTTPHeaderField: "origin")
        req.setValue("https://youtube.com", forHTTPHeaderField: "referer")
        req.setValue("grpc-web-javascript/0.1", forHTTPHeaderField: "x-user-agent")
        req.httpShouldHandleCookies = false
        req.httpBody = bodyData

        let sem = DispatchSemaphore(value: 0)
        var resultJSON: [String: Any]?

        URLSession.shared.dataTask(with: req) { data, response, error in
            defer { sem.signal() }
            if let error = error {
                AppLog.player("[PoToken] \(method) net error: \(error.localizedDescription)")
                return
            }
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status), let data = data else {
            let errBody = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            AppLog.player("[PoToken] \(method) HTTP \(status): \(errBody)")
            return
        }

            resultJSON = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }.resume()

        _ = sem.wait(timeout: .now() + 16.0)
        return resultJSON
    }

    private func requestChallenge() {
        guard let json = askAttestation(method: "Create", body: ["request_key": requestKey]) else {
            failAllWaiters()
            return
        }

        var scrambled: String?
        for value in json.values {
            if let str = value as? String, str.count > 100 {
                scrambled = str
                break
            }
        }

        guard let parts = descramble(scrambled), parts.count >= 6 else {
            AppLog.player("[PoToken] descramble failed")
            failAllWaiters()
            return
        }

        var scriptStr: String?
        if let arr = parts[1] as? [Any] {
            for item in arr {
                if let s = item as? String, !s.isEmpty {
                    scriptStr = s
                    break
                }
            }
        } else if let s = parts[1] as? String {
            scriptStr = s
        }

        guard let script = scriptStr, !script.isEmpty,
              let prog = parts[4] as? String, !prog.isEmpty,
              let gName = parts[5] as? String, !gName.isEmpty else {
            AppLog.player("[PoToken] challenge missing program")
            failAllWaiters()
            return
        }

        lock.lock()
        safeScript = script
        program = prog
        globalName = gName
        lock.unlock()

        AppLog.player("[PoToken] challenge ok (prog=\(prog.count) chars)")
        DispatchQueue.main.async {
            self.startProgram()
        }
    }

    private func descramble(_ scrambled: String?) -> [Any]? {
        guard let scrambled = scrambled, !scrambled.isEmpty,
              let raw = Data(base64Encoded: scrambled), !raw.isEmpty else {
            return nil
        }
        var bytes = [UInt8](raw)
        for i in 0..<bytes.count {
            bytes[i] = bytes[i] &+ 97
        }
        let plain = Data(bytes)
        return (try? JSONSerialization.jsonObject(with: plain)) as? [Any]
    }

        // MARK: - Step 3: Run VM in UIWebView

    private func startProgram() {
        lock.lock()
        let script = safeScript
        let prog = program
        let gName = globalName
        safeScript = nil
        program = nil
        lock.unlock()

        guard let script = script, let prog = prog, let gName = gName else { return }
        _ = webView?.stringByEvaluatingJavaScript(from: script)

        let escapedProg = prog.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let escapedName = gName.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")

        let runJS = "(function(){try{runBotguardChallenge(\"\(escapedProg)\",\"\(escapedName)\");return 'ok';}catch(e){return 'err:'+e;}})()"
        let res = webView?.stringByEvaluatingJavaScript(from: runJS) ?? "nil"
        AppLog.player("[PoToken] startProgram: \(res)")
    }

    private func askBotguard() {
        let js = "(function(){try{createPOSignalOutput();return 'ok';}catch(e){return 'err:'+e;}})()"
        let res = webView?.stringByEvaluatingJavaScript(from: js) ?? "nil"
        AppLog.player("[PoToken] askBotguard: \(res)")
    }

    // MARK: - Step 4: Generate Integrity Token

    private func requestIntegrityToken(botguardResponse: String) {
        guard let json = askAttestation(
            method: "GenerateIT",
            body: ["request_key": requestKey, "botguard_response": botguardResponse]
        ),
        let token = json["integrityToken"] as? String, !token.isEmpty else {
            AppLog.player("[PoToken] GenerateIT failed")
            failAllWaiters()
            return
        }

        let ttl = (json["estimatedTtlSecs"] as? Int) ?? 3600
        lock.lock()
        renewAfter = Date().addingTimeInterval(Double(ttl) * 0.8)
        lock.unlock()

        AppLog.player("[PoToken] integrityToken ok (ttl=\(ttl)s)")
        DispatchQueue.main.async {
            let escaped = token.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let js = "(function(){try{processIntegrityToken(\"\(escaped)\");return 'ok';}catch(e){return 'err:'+e;}})()"
            let res = self.webView?.stringByEvaluatingJavaScript(from: js) ?? "nil"
            AppLog.player("[PoToken] processIntegrityToken: \(res)")
        }
    }

    // MARK: - Step 5: Mint PO-Token

    private func mintOnMain(
        identifier: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        DispatchQueue.main.async {
            let escaped = identifier.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let js = "(function(){try{return mintPOToken(\"\(escaped)\")||'';}catch(e){return '';}})()"
            let token = self.webView?.stringByEvaluatingJavaScript(from: js) ?? ""
            if token.isEmpty {
                AppLog.player("[PoToken] mint empty for \(identifier)")
                completion(.failure(NSError(domain: "PoToken", code: 2, userInfo: nil)))
            } else {
                completion(.success(token))
            }
        }
    }

    private func failAllWaiters() {
        lock.lock()
        started = false
        ready = false
        let pending = waiters
        waiters.removeAll()
        lock.unlock()

        let err = NSError(domain: "PoToken", code: 3, userInfo: nil)
        for (_, cb) in pending {
            cb(.failure(err))
        }
    }
}

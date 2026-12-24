import Foundation
import UIKit
private var renewAfter: Date?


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

        if let saved = cachedToken(for: identifier) {
            AppLog.player("[PoToken] disk cache hit (\(saved.count) chars)")
            completion(.success(saved))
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
                    self.fetchChallenge()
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
                self.fetchIntegrityToken(bgResp: answer)
            }
            return false
        }

        return true
    }

    func webView(_ webView: UIWebView, didFailLoadWithError error: Error) {
        AppLog.player("[PoToken] webView load failed: \(error.localizedDescription)")
        failAllWaiters()
    }

    // MARK: - Step 2: Network & Descramble

    private func sendJnn(api: String, payload: Any) -> [Any]? {
        let urlStr = "https://www.youtube.com/api/jnn/v1/" + api + "?noauth=1"
        guard let url = URL(string: urlStr),
              let rawBody = try? JSONSerialization.data(withJSONObject: payload) else {
            return nil
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25.0)
        req.httpMethod = "POST"
        req.setValue("application/json+protobuf", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.setValue("grpc-web-javascript/0.1", forHTTPHeaderField: "x-user-agent")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        req.setValue("https://www.youtube.com", forHTTPHeaderField: "Referer")
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        req.httpShouldHandleCookies = false
        req.httpBody = rawBody

        let sem = DispatchSemaphore(value: 0)
        var arrOut: [Any]?
        URLSession.shared.dataTask(with: req) { data, res, err in
            defer { sem.signal() }
            if let err = err { AppLog.player("[PoToken] \(api) err: \(err.localizedDescription)"); return }
            let code = (res as? HTTPURLResponse)?.statusCode ?? 0
            guard (200...299).contains(code), let data = data else {
                let msg = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                AppLog.player("[PoToken] \(api) HTTP \(code): \(msg)")
                return
            }

            var text = String(data: data, encoding: .utf8) ?? ""
            if text.hasPrefix(")]}'") {
                text = String(text.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let cleanData = text.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: cleanData) as? [Any] else {
                AppLog.player("[PoToken] \(api) bad JSON: \(text.prefix(120))")
                return
            }
            arrOut = parsed
        }.resume()

        _ = sem.wait(timeout: .now() + 16.0)
        return arrOut
    }

      private func descramble(_ scrambled: String?) -> [Any]? {
        guard var b64 = scrambled, !b64.isEmpty else { return nil }
        b64 = b64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let raw = Data(base64Encoded: b64), !raw.isEmpty else {
            AppLog.player("[PoToken] base64 decode failed")
            return nil
        }
        let plain = Data(raw.map { $0 &+ 97 })
        return (try? JSONSerialization.jsonObject(with: plain)) as? [Any]
    }

    // MARK: - Step 2b: Create Challenge

    private func fetchChallenge() {
    guard let resArr = sendJnn(api: "Create", payload: [requestKey]) else {
        AppLog.player("[PoToken] Create returned nil")
        failAllWaiters()
        return
    }
            guard let blob = resArr.compactMap({ $0 as? String }).first(where: { $0.count > 100 }) else {

        AppLog.player("[PoToken] Create bad response: \(resArr)")
        failAllWaiters()
        return
    }
    guard let items = descramble(blob) else {
        AppLog.player("[PoToken] descramble returned nil")
        failAllWaiters()
        return
    }
    AppLog.player("[PoToken] descrambled count=\(items.count)")
    guard items.count >= 6 else {
        AppLog.player("[PoToken] items too short: \(items)")
        failAllWaiters()
        return
    }
    let jsCode = (items[1] as? [Any])?.compactMap({ $0 as? String }).first(where: { !$0.isEmpty }) ?? (items[1] as? String)
    guard let script = jsCode, !script.isEmpty,
          let prog = items[4] as? String, !prog.isEmpty,
          let gName = items[5] as? String, !gName.isEmpty else {
        AppLog.player("[PoToken] challenge missing fields: \(items.map { type(of: $0) })")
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

       private func fetchIntegrityToken(bgResp: String) {
        guard let resArr = sendJnn(api: "GenerateIT", payload: [requestKey, bgResp]) else {
            AppLog.player("[PoToken] GenerateIT returned nil")
            failAllWaiters()
            return
        }
        guard let token = resArr.compactMap({ $0 as? String }).first(where: { !$0.isEmpty }) else {
            AppLog.player("[PoToken] GenerateIT failed: \(resArr)")
            failAllWaiters()
            return
        }
        let ttl = resArr.compactMap({ $0 as? Int }).first ?? 3600

        lock.lock()
        renewAfter = Date().addingTimeInterval(Double(ttl) * 0.8)
        lastTtlSecs = Double(ttl) * 0.8
        lock.unlock()
        AppLog.player("[PoToken] integrityToken ok (ttl=\(ttl)s)")
        DispatchQueue.main.async {
            let esc = token.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            let js = "(function(){try{processIntegrityToken(\"\(esc)\");return 'ok';}catch(e){return 'err:'+e;}})()"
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
           self.saveToken(token, for: identifier)
           completion(.success(token))
           DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
               self.releaseWebView()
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
       releaseWebView()
        let err = NSError(domain: "PoToken", code: 3, userInfo: nil)
        for (_, cb) in pending {
            cb(.failure(err))
        }
    }



    private var lastTtlSecs: TimeInterval = 36000 // Mặc định 10 tiếng nếu chưa nhận ttl
    private let cachePrefix = "opaline_potoken_v1_"

    private func cachedToken(for identifier: String) -> String? {
        let key = cachePrefix + identifier
        guard let dict = UserDefaults.standard.dictionary(forKey: key),
              let token = dict["token"] as? String, !token.isEmpty,
              let exp = dict["exp"] as? TimeInterval,
              exp > Date().timeIntervalSince1970 else {
            return nil
        }
        return token
    }

    private func saveToken(_ token: String, for identifier: String) {
        let key = cachePrefix + identifier
        let exp = Date().timeIntervalSince1970 + lastTtlSecs
        UserDefaults.standard.set(["token": token, "exp": exp], forKey: key)
    }

    private func releaseWebView() {
        DispatchQueue.main.async {
            self.webView?.stopLoading()
            self.webView?.delegate = nil
            self.webView?.removeFromSuperview()
            self.webView = nil
            self.lock.lock()
            self.started = false
            self.ready = false
            self.lock.unlock()
            AppLog.player("[PoToken] released UIWebView to free RAM")
        }
    }
}

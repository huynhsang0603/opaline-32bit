import Foundation

extension InnertubeVideoSource {
    func mintingTokenIfNeeded(_ done: @escaping (String?) -> Void) {
        guard let id = client.attestationBinding else {
            sabrPoToken = nil; done(nil); return
        }
        let guardLock = NSLock()
        var isFinished = false
        let finishOnce: (String?) -> Void = { [weak self] pot in
            guardLock.lock(); defer { guardLock.unlock() }
            guard !isFinished else { return }
            isFinished = true
            self?.sabrPoToken = pot.flatMap { SABRDelivery.decodeConfig($0) }
            done(pot)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.5) { finishOnce(nil) }
        poTokenProvider.fetchSessionToken(identifier: id, client: client.name) { res in
            finishOnce(try? res.get())
        }
    }
}

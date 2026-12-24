import Foundation

extension InnertubeVideoSource {
    func mintingTokenIfNeeded(_ done: @escaping (String?) -> Void) {
        let id = client.attestationBinding ?? (client.name == "TVHTML5" ? TVDeviceIdentity.livingRoomPoTokenId : nil)
        guard let id = id else {
            sabrPoToken = nil
            done(nil)
            return
        }
        AppLog.player("[PoToken] minting for \(client.name) id=\(id)")
        let guardLock = NSLock()
        var isFinished = false
        let finishOnce: (String?) -> Void = { [weak self] pot in
            guardLock.lock(); defer { guardLock.unlock() }
            guard !isFinished else { return }
            isFinished = true
            if let pot = pot {
                AppLog.player("[PoToken] minted ok (\(pot.count) chars)")
            } else {
                AppLog.player("[PoToken] failed or timed out")
            }
            self?.sabrPoToken = pot.flatMap { SABRDelivery.decodeConfig($0) }
            done(pot)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12.0) { finishOnce(nil) }
        poTokenProvider.fetchSessionToken(identifier: id, client: client.name) { res in
            finishOnce(try? res.get())
        }
    }
}

#if os(iOS) || os(watchOS)
    import Foundation
    import WatchConnectivity

    enum WatchRequest: Codable, Sendable {
        case create(Entry)
        case complete(identifier: String, list: String, title: String, start: Date)
    }

    final class WatchLink: NSObject, WCSessionDelegate, Sendable {
        static let shared = WatchLink()
        func start() {
            if WCSession.isSupported() {
                WCSession.default.delegate = self
                WCSession.default.activate()
            }
        }
        func session(
            _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?
        ) {}

        #if os(iOS)
            func sessionDidBecomeInactive(_ session: WCSession) {}
            func sessionDidDeactivate(_ session: WCSession) { session.activate() }
            private struct Reply: @unchecked Sendable {
                // WCSession invokes its delegate on a background queue. Reply once after the store commits.
                let send: (Data) -> Void
            }
            func session(
                _ session: WCSession, didReceiveMessageData data: Data, replyHandler: @escaping (Data) -> Void
            ) {
                let reply = Reply(send: replyHandler)
                Task { @MainActor in
                    do {
                        let plan = Planner.shared
                        guard plan.library.watchWrites == true && !plan.demo else {
                            reply.send(Data("Enable Watch edits in Daymark on your iPhone.".utf8))
                            return
                        }
                        let request = try JSONDecoder().decode(WatchRequest.self, from: data)
                        try await plan.accounts.applyWatchRequest(request)
                        reply.send(Data("OK".utf8))
                        await plan.reload()
                    } catch { reply.send(Data(error.localizedDescription.utf8)) }
                }
            }
        #else
            func send(_ request: WatchRequest) async -> String? {
                let session = WCSession.default
                guard session.activationState == .activated && session.isReachable else {
                    return "Open Daymark on your paired iPhone and try again."
                }
                guard let data = try? JSONEncoder().encode(request) else { return "Check your entry." }
                return await withCheckedContinuation { reply in
                    session.sendMessageData(data) { response in
                        let text = String(decoding: response, as: UTF8.self)
                        reply.resume(returning: text == "OK" ? nil : text)
                    } errorHandler: { _ in
                        reply.resume(returning: "No confirmation received. Check your iPhone before retrying.")
                    }
                }
            }
        #endif
    }
#endif

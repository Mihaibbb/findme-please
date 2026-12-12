// Adapted from Bitchat (Unlicense): bitchat/Nostr/NostrRelayConnection.swift @ 669d5ea (lines 7–96)
// Changes: no Tor, no Combine; the session protocol is Sendable; Bitchat's
// SecureLogger is replaced by os.Logger; the frame size bound is ours.

import Foundation
import os

protocol NostrRelayConnectionProtocol: AnyObject, Sendable {
    func resume()
    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?)
    func send(_ message: URLSessionWebSocketTask.Message, completionHandler: @escaping @Sendable (Error?) -> Void)
    func receive(completionHandler: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void)
    /// Invokes `pongReceiveHandler` at most once on an arbitrary queue; may
    /// invoke it zero times on cancellation, session invalidation, or a
    /// blackholed stream, so callers must bound waits with their own timeout.
    func sendPing(pongReceiveHandler: @escaping @Sendable (Error?) -> Void)
}

protocol NostrRelaySessionProtocol: Sendable {
    func webSocketTask(with url: URL) -> NostrRelayConnectionProtocol
}

final class URLSessionWebSocketTaskAdapter: NostrRelayConnectionProtocol, @unchecked Sendable {
    private let base: URLSessionWebSocketTask

    init(base: URLSessionWebSocketTask) {
        self.base = base
    }

    func resume() {
        base.resume()
    }

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        base.cancel(with: closeCode, reason: reason)
    }

    func send(_ message: URLSessionWebSocketTask.Message, completionHandler: @escaping @Sendable (Error?) -> Void) {
        base.send(message, completionHandler: completionHandler)
    }

    func receive(completionHandler: @escaping @Sendable (Result<URLSessionWebSocketTask.Message, Error>) -> Void) {
        base.receive(completionHandler: completionHandler)
    }

    private enum PingCallbackState {
        case pending
        case completed(hadError: Bool)
    }

    /// Wraps `pongReceiveHandler` in a one-shot lock so duplicate CFNetwork
    /// callbacks (e.g. concurrent pong and socket teardown/cancellation) invoke
    /// the downstream handler at most once, logging if a non-nil teardown error
    /// arrives after an initial pong.
    static func makeOneShotPingHandler(
        _ pongReceiveHandler: @escaping @Sendable (Error?) -> Void
    ) -> @Sendable (Error?) -> Void {
        let state = OSAllocatedUnfairLock(initialState: PingCallbackState.pending)
        return { error in
            let previous = state.withLock { current -> PingCallbackState in
                let prior = current
                if case .pending = current {
                    current = .completed(hadError: error != nil)
                }
                return prior
            }
            switch previous {
            case .pending:
                pongReceiveHandler(error)
            case .completed(let hadError):
                if !hadError, let error {
                    NostrLog.relay.debug(
                        "Ignored trailing WebSocket ping error after pong (code=\((error as NSError).code, privacy: .public))"
                    )
                }
            }
        }
    }

    func sendPing(pongReceiveHandler: @escaping @Sendable (Error?) -> Void) {
        base.sendPing(pongReceiveHandler: Self.makeOneShotPingHandler(pongReceiveHandler))
    }
}

/// Direct WebSocket connections over a plain `URLSession`, without a proxy.
struct URLSessionRelaySession: NostrRelaySessionProtocol {
    let base: URLSession

    init(base: URLSession = URLSession(configuration: .ephemeral)) {
        self.base = base
    }

    func webSocketTask(with url: URL) -> NostrRelayConnectionProtocol {
        let task = base.webSocketTask(with: url)
        // Byte bound per inbound frame; an oversized frame fails the receive.
        task.maximumMessageSize = NostrRelayConfig.maxInboundFrameBytes
        return URLSessionWebSocketTaskAdapter(base: task)
    }
}

import Foundation

/// Talks to the privileged helper. Async wrappers over NSXPCConnection.
public final class HelperClient: @unchecked Sendable {
    public enum ClientError: Error, CustomStringConvertible {
        case notInstalled(String)
        case rejected(String)
        case badReply

        public var description: String {
            switch self {
            case .notInstalled(let m): "Helper not reachable: \(m)"
            case .rejected(let m): "Helper refused: \(m)"
            case .badReply: "Unexpected reply from helper"
            }
        }
    }

    private let lock = NSLock()
    private var connection: NSXPCConnection?

    public init() {}

    deinit { connection?.invalidate() }

    private func proxy(_ onError: @escaping @Sendable (Error) -> Void) -> HelperXPC? {
        lock.lock(); defer { lock.unlock() }
        if connection == nil {
            let c = NSXPCConnection(machServiceName: HelperConstants.machService, options: .privileged)
            c.remoteObjectInterface = HelperConstants.interface()
            c.invalidationHandler = { [weak self] in
                self?.lock.lock(); self?.connection = nil; self?.lock.unlock()
            }
            c.resume()
            connection = c
        }
        return connection?.remoteObjectProxyWithErrorHandler(onError) as? HelperXPC
    }

    public func status() async throws -> HelperStatus {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<HelperStatus, Error>) in
            let once = Once()
            let p = proxy { e in once.run { k.resume(throwing: ClientError.notInstalled(e.localizedDescription)) } }
            p?.status { data in
                once.run {
                    if let s = try? JSONDecoder().decode(HelperStatus.self, from: data) { k.resume(returning: s) }
                    else { k.resume(throwing: ClientError.badReply) }
                }
            }
        }
    }

    public func apply(_ config: ChargeConfig) async throws {
        let data = try JSONEncoder().encode(config)
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            let once = Once()
            let p = proxy { e in once.run { k.resume(throwing: ClientError.notInstalled(e.localizedDescription)) } }
            p?.apply(config: data) { err in
                once.run {
                    if let err { k.resume(throwing: ClientError.rejected(err)) } else { k.resume() }
                }
            }
        }
    }
}

/// XPC can call both the error handler and the reply; resume exactly once.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func run(_ f: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        guard !done else { return }
        done = true
        f()
    }
}

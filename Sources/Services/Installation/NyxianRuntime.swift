import Darwin
import Foundation
import ObjectiveC

// MARK: - Nyxian runtime bridge

/// Use the existing guest runtime; never load host binaries or grant privileges.
enum NyxianRuntime {
    private static let lock = NSLock()
    private static var running = false

    static var isBusy: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    // MARK: - Serialized runtime invocation

    static func install(_ file: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.lock()
            guard !running else {
                lock.unlock()
                continuation.resume(throwing: InstallerError.nyxianBusy)
                return
            }
            running = true
            lock.unlock()
            let reply = NyxianInstallReply(continuation)
            DispatchQueue.global(qos: .userInitiated).async {
                let result = Result { try installPackage(at: file.path) }
                lock.lock()
                running = false
                lock.unlock()
                reply.finish(result)
            }
            // The host API can block forever. A timeout does not cancel it, and
            // the gate stays closed until the actual host call has returned.
            DispatchQueue.global().asyncAfter(deadline: .now() + 90) {
                reply.finish(.failure(InstallerError.nyxianTimedOut))
            }
        }
    }

    // MARK: - Objective-C host API validation

    static func installPackage(at path: String, workspaceClass: AnyClass? = NSClassFromString("LDEApplicationWorkspace")) throws {
        guard let workspaceClass else { throw InstallerError.nyxianRuntimeUnavailable }
        let shared = NSSelectorFromString("shared")
        let connect = NSSelectorFromString("connect")
        let install = NSSelectorFromString("installApplicationAtPackagePath:")
        guard let sharedMethod = class_getClassMethod(workspaceClass, shared),
              let connectMethod = class_getInstanceMethod(workspaceClass, connect),
              let installMethod = class_getInstanceMethod(workspaceClass, install),
              matches(sharedMethod, arguments: 2, returns: ["@"]),
              matches(connectMethod, arguments: 2, returns: ["B", "c"]),
              matches(installMethod, arguments: 3, returns: ["B", "c"])
        else { throw InstallerError.nyxianRuntimeUnavailable }
        guard let argument = method_copyArgumentType(installMethod, 2) else {
            throw InstallerError.nyxianRuntimeUnavailable
        }
        defer { free(argument) }
        guard String(cString: argument).hasPrefix("@") else {
            throw InstallerError.nyxianRuntimeUnavailable
        }
        typealias Shared = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        typealias Connect = @convention(c) (AnyObject, Selector) -> Bool
        typealias Install = @convention(c) (AnyObject, Selector, NSString) -> Bool
        let getShared = unsafeBitCast(method_getImplementation(sharedMethod), to: Shared.self)
        guard let workspace = getShared(workspaceClass, shared)?.takeUnretainedValue() else {
            throw InstallerError.nyxianRuntimeUnavailable
        }
        let connection = unsafeBitCast(method_getImplementation(connectMethod), to: Connect.self)
        guard connection(workspace, connect) else { throw InstallerError.nyxianConnectionDenied }
        let installer = unsafeBitCast(method_getImplementation(installMethod), to: Install.self)
        guard installer(workspace, install, path as NSString) else { throw InstallerError.nyxianRejected }
    }

    private static func matches(_ method: Method, arguments: UInt32, returns: Set<String>) -> Bool {
        guard method_getNumberOfArguments(method) == arguments else { return false }
        let type = method_copyReturnType(method)
        defer { free(type) }
        return returns.contains(String(cString: type))
    }
}

// MARK: - Thread-safe single reply

private final class NyxianInstallReply: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }
    func finish(_ result: Result<Void, Error>) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}

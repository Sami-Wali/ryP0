import XCTest
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers
import Combine
@testable import ryP0

// MARK: - HTTPStub URLProtocol

final class HTTPStubURLProtocol: URLProtocol {
    typealias Handler = (URLRequest) throws -> (Int, Data)

    // MARK: - Test state

    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]

    // MARK: - Fixtures and helpers

    static func session(_ handler: @escaping Handler) -> URLSession {
        let id = UUID().uuidString
        lock.lock(); handlers[id] = handler; lock.unlock()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [HTTPStubURLProtocol.self]
        config.httpAdditionalHeaders = ["X-Test-Session": id]
        return URLSession(configuration: config)
    }

    static func release(_ session: URLSession) {
        if let id = session.configuration.httpAdditionalHeaders?["X-Test-Session"] as? String {
            lock.lock(); handlers.removeValue(forKey: id); lock.unlock()
        }
        session.invalidateAndCancel()
    }

    static func body(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
        }
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        let handler = Self.handlers[request.value(forHTTPHeaderField: "X-Test-Session") ?? ""]
        Self.lock.unlock()
        do {
            let response = try XCTUnwrap(handler)(request)
            let http = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: response.0,
                                       httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: response.1)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

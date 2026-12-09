//
//  SafariWebExtensionHandler.swift
//  Shared (Extension)
//
//  Created by Crave on 2/20/26.
//

import SafariServices
import os.log

#if os(macOS)
import Darwin
import Foundation

private struct MarkdownReadError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private enum MarkdownFileReader {
    static let allowedExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn"]
    static let maxBytes = 20 * 1024 * 1024

    static func read(_ path: String) throws -> (data: Data, filename: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else {
            throw MarkdownReadError(message: "Expected an absolute file path")
        }

        let url = URL(fileURLWithPath: trimmed).standardizedFileURL
        let ext = url.pathExtension.lowercased()
        guard allowedExtensions.contains(ext) else {
            throw MarkdownReadError(message: "Not a Markdown file: \(url.lastPathComponent)")
        }

        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw MarkdownReadError(message: "File not found: \(url.path)")
        }

        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > maxBytes {
            throw MarkdownReadError(message: "File is larger than 20 MB")
        }

        do {
            let data = try Data(contentsOf: url)
            if data.count > maxBytes {
                throw MarkdownReadError(message: "File is larger than 20 MB")
            }
            let filename = url.lastPathComponent.isEmpty ? "file.md" : url.lastPathComponent
            return (data, filename)
        } catch let error as MarkdownReadError {
            throw error
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoPermissionError {
                throw MarkdownReadError(message: "Sandbox blocked reading \(url.path). Rebuild the extension so it includes the file-read entitlement.")
            }
            throw MarkdownReadError(message: "Cannot read \(url.path): \(nsError.localizedDescription)")
        }
    }
}

/// Serves one Markdown body per token on 127.0.0.1. Safari can inject into this
/// HTTP URL. It cannot inject into the file:// page the bytes came from.
private final class LoopbackMarkdownServer {
    static let shared = LoopbackMarkdownServer()

    private struct Stored {
        let data: Data
        let at: Date
    }

    private struct Start {
        let port: UInt16
        let sourceToResume: DispatchSourceRead?
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "safari-markdown.loopback")
    private var listenFD: Int32 = -1
    private var port: UInt16 = 0
    private var acceptSource: DispatchSourceRead?
    private var documents: [String: Stored] = [:]

    func publish(data: Data, filename: String) throws -> URL {
        lock.lock()
        let started: Start
        do {
            started = try ensureStartedLocked()
        } catch {
            lock.unlock()
            throw error
        }

        evictLocked()
        let token = UUID().uuidString
        documents[token] = Stored(data: data, at: Date())
        let boundPort = started.port
        lock.unlock()
        started.sourceToResume?.resume()

        let encoded = filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "file.md"
        guard let url = URL(string: "http://127.0.0.1:\(boundPort)/\(token)/\(encoded)") else {
            throw MarkdownReadError(message: "Could not build the loopback URL")
        }
        return url
    }

    private func ensureStartedLocked() throws -> Start {
        if listenFD >= 0, port > 0 {
            return Start(port: port, sourceToResume: nil)
        }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw MarkdownReadError(message: "Could not open a loopback socket")
        }

        var reuse: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var boundPort: UInt16 = 0
        var lastErrno: Int32 = 0
        for candidate in UInt16(8765)...UInt16(8774) {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = candidate.bigEndian
            addr.sin_addr.s_addr = in_addr_t(INADDR_LOOPBACK).bigEndian

            let result = withUnsafePointer(to: &addr) { pointer -> Int32 in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPointer in
                    Darwin.bind(fd, sockPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if result == 0 {
                boundPort = candidate
                break
            }
            lastErrno = errno
        }

        guard boundPort > 0 else {
            _ = Darwin.close(fd)
            let reason = lastErrno == 0 ? "bind failed" : String(cString: strerror(lastErrno))
            throw MarkdownReadError(message: "Could not bind 127.0.0.1:8765-8774 (\(reason))")
        }

        guard Darwin.listen(fd, 16) == 0 else {
            let reason = String(cString: strerror(errno))
            _ = Darwin.close(fd)
            throw MarkdownReadError(message: "Could not listen on 127.0.0.1:\(boundPort) (\(reason))")
        }

        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptClients()
        }
        source.setCancelHandler {
            _ = Darwin.close(fd)
        }

        listenFD = fd
        port = boundPort
        acceptSource = source
        return Start(port: boundPort, sourceToResume: source)
    }

    private func evictLocked() {
        let cutoff = Date().addingTimeInterval(-600)
        documents = documents.filter { $0.value.at >= cutoff }
    }

    private func data(for token: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return documents[token]?.data
    }

    private func acceptClients() {
        while true {
            let client = Darwin.accept(listenFD, nil, nil)
            if client < 0 {
                break
            }
            var noSigPipe: Int32 = 1
            _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            var receiveTimeout = timeval(tv_sec: 2, tv_usec: 0)
            _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &receiveTimeout, socklen_t(MemoryLayout<timeval>.size))
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.handleClient(client)
            }
        }
    }

    private func handleClient(_ client: Int32) {
        defer { _ = Darwin.close(client) }

        var buffer = Data()
        var tmp = [UInt8](repeating: 0, count: 2048)
        let separator = Data([13, 10, 13, 10])
        while buffer.range(of: separator) == nil && buffer.count < 16384 {
            let count = tmp.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.recv(client, base, raw.count, 0)
            }
            if count <= 0 { break }
            buffer.append(contentsOf: tmp.prefix(count))
        }

        guard let headerEnd = buffer.range(of: separator),
              let header = String(data: buffer.subdata(in: buffer.startIndex..<headerEnd.lowerBound), encoding: .utf8)
        else {
            writeHTTP(client, status: "400 Bad Request", body: Data())
            return
        }

        let requestLine = header.split(separator: "\r\n", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET" else {
            writeHTTP(client, status: "405 Method Not Allowed", body: Data())
            return
        }

        let path = String(parts[1]).split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        let token = path.split(separator: "/").first.map(String.init) ?? ""
        guard let body = data(for: token) else {
            writeHTTP(client, status: "404 Not Found", body: Data())
            return
        }
        writeHTTP(client, status: "200 OK", body: body)
    }

    private func writeHTTP(_ client: Int32, status: String, body: Data) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: text/plain\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n"
        header += "\r\n"
        var bytes = Data(header.utf8)
        bytes.append(body)
        bytes.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let wrote = Darwin.write(client, base.advanced(by: sent), raw.count - sent)
                if wrote <= 0 { break }
                sent += wrote
            }
        }
    }
}
#endif

class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {

    func beginRequest(with context: NSExtensionContext) {
        let request = context.inputItems.first as? NSExtensionItem

        let profile: UUID?
        if #available(iOS 17.0, macOS 14.0, *) {
            profile = request?.userInfo?[SFExtensionProfileKey] as? UUID
        } else {
            profile = request?.userInfo?["profile"] as? UUID
        }

        let message: Any?
        if #available(iOS 15.0, macOS 11.0, *) {
            message = request?.userInfo?[SFExtensionMessageKey]
        } else {
            message = request?.userInfo?["message"]
        }

        os_log(.default, "Received message from browser.runtime.sendNativeMessage: %@ (profile: %@)", String(describing: message), profile?.uuidString ?? "none")

        if let payload = message as? [String: Any], payload["type"] as? String == "serveLocalMarkdown" {
            reply(context, body: serveLocalMarkdown(payload))
            return
        }

        reply(context, body: ["echo": message ?? "null"])
    }

    private func serveLocalMarkdown(_ payload: [String: Any]) -> [String: Any] {
        #if os(macOS)
        do {
            let path = payload["path"] as? String ?? ""
            let file = try MarkdownFileReader.read(path)
            let url = try LoopbackMarkdownServer.shared.publish(data: file.data, filename: file.filename)
            var result: [String: Any] = [
                "ok": true,
                "url": url.absoluteString,
                "filename": file.filename
            ]
            // Kept for the extension-page fallback if the loopback process is gone
            // before Safari finishes the navigation. Skip huge files so the reply still fits.
            if file.data.count <= 1_500_000, let text = String(data: file.data, encoding: .utf8) {
                result["text"] = text
            }
            return result
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
        #else
        return ["ok": false, "error": "Local Markdown preview is available in the macOS app."]
        #endif
    }

    private func reply(_ context: NSExtensionContext, body: [String: Any]) {
        let response = NSExtensionItem()
        if #available(iOS 15.0, macOS 11.0, *) {
            response.userInfo = [SFExtensionMessageKey: body]
        } else {
            response.userInfo = ["message": body]
        }
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }

}

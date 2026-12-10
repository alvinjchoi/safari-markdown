//
//  AppDelegate.swift
//  macOS (App)
//
//  Created by Crave on 2/20/26.
//

import Cocoa

@main
class AppDelegate: NSObject, NSApplicationDelegate {

    func applicationDidFinishLaunching(_ notification: Notification) {
        MarkdownDropWatcher.shared.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // The drop watcher has to keep running after the setup window closes.
        return false
    }

}

/// Safari will not inject this extension into a file:// page. While this app is
/// running it notices a Markdown file opened there, serves the bytes on
/// 127.0.0.1 as text/plain, and moves that tab to the preview URL. The
/// extension then renders the http page.
final class MarkdownDropWatcher: NSObject {
    static let shared = MarkdownDropWatcher()

    private let server = DropPreviewServer()
    private var timer: Timer?
    private var busy = false
    private var tokens: [String: String] = [:]
    private let suffixes = [".md", ".markdown", ".mdown", ".mkd", ".mkdn"]

    func start() {
        guard timer == nil else { return }
        dropLog("watcher started")
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    private func tick() {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        redirectOpenMarkdownFiles()
    }

    private func redirectOpenMarkdownFiles() {
        guard let listed = runAppleScript("""
        tell application "Safari"
            set collected to ""
            repeat with d in documents
                try
                    set pageURL to URL of d
                    if pageURL is not missing value then set collected to collected & pageURL & linefeed
                end try
            end repeat
            return collected
        end tell
        """) else { return }

        for line in listed.split(whereSeparator: \.isNewline) {
            let fileURL = String(line)
            guard let path = markdownPath(from: fileURL) else { continue }
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
                dropLog("could not read a markdown file")
                continue
            }
            let filename = URL(fileURLWithPath: path).lastPathComponent
            let token = token(for: path)
            guard let preview = try? server.publish(data: data, filename: filename, token: token) else {
                dropLog("could not serve a markdown file")
                continue
            }
            let target = preview.absoluteString
            guard let moved = runAppleScript("""
            tell application "Safari"
                set moved to false
                repeat with d in documents
                    try
                        if URL of d is "\(escapeAppleScript(fileURL))" then
                            set URL of d to "\(escapeAppleScript(target))"
                            set moved to true
                        end if
                    end try
                end repeat
                return moved
            end tell
            """) else { continue }
            if moved == "true" {
                dropLog("redirected a markdown file")
            }
        }
    }

    private func token(for path: String) -> String {
        if let existing = tokens[path] { return existing }
        let created = UUID().uuidString.lowercased()
        tokens[path] = created
        return created
    }

    private func markdownPath(from fileURL: String) -> String? {
        guard fileURL.hasPrefix("file:") else { return nil }
        guard let url = URL(string: fileURL), url.isFileURL else { return nil }
        let resolved = url.resolvingSymlinksInPath()
        let lower = resolved.path.lowercased()
        guard suffixes.contains(where: { lower.hasSuffix($0) }) else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else { return nil }
        return resolved.path
    }

    private func escapeAppleScript(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func runAppleScript(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            let number = error["NSAppleScriptErrorNumber"] ?? "?"
            dropLog("APPLE_EVENT_STATUS \(number)")
            return nil
        }
        return result?.stringValue ?? ""
    }
}

private let dropLogLock = NSLock()

private func dropLog(_ message: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
    guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/safari-markdown-drop.log")
    dropLogLock.lock()
    defer { dropLogLock.unlock() }
    if !FileManager.default.fileExists(atPath: url.path) {
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
    }
    guard let handle = try? FileHandle(forWritingTo: url) else { return }
    _ = try? handle.seekToEnd()
    try? handle.write(contentsOf: data)
    try? handle.close()
}

private final class DropPreviewServer {
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var port: UInt16 = 0
    private var routes: [String: Data] = [:]
    private var acceptSource: DispatchSourceRead?

    func publish(data: Data, filename: String, token: String) throws -> URL {
        let boundPort = try ensureStarted()
        let encoded = filename.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "file.md"
        let route = "/\(token)/\(encoded)"
        lock.lock()
        routes[route] = data
        lock.unlock()
        guard let url = URL(string: "http://127.0.0.1:\(boundPort)\(route)") else {
            throw CocoaError(.fileReadUnknown)
        }
        return url
    }

    private func ensureStarted() throws -> UInt16 {
        lock.lock()
        if listenFD >= 0, port > 0 {
            let existing = port
            lock.unlock()
            return existing
        }
        lock.unlock()

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        var reuse: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var bound: UInt16 = 0
        for candidate in UInt16(8135)...UInt16(8144) {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = candidate.bigEndian
            addr.sin_addr.s_addr = in_addr_t(INADDR_LOOPBACK).bigEndian
            let result = withUnsafePointer(to: &addr) { pointer -> Int32 in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sock in
                    Darwin.bind(fd, sock, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if result == 0 {
                bound = candidate
                break
            }
        }
        guard bound > 0, Darwin.listen(fd, 16) == 0 else {
            _ = Darwin.close(fd)
            throw CocoaError(.fileReadUnknown)
        }
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue.global(qos: .userInitiated))
        source.setEventHandler { [weak self] in
            self?.acceptClients()
        }
        source.setCancelHandler {
            _ = Darwin.close(fd)
        }
        source.resume()

        lock.lock()
        listenFD = fd
        port = bound
        acceptSource = source
        lock.unlock()
        dropLog("listening on 127.0.0.1:\(bound)")
        return bound
    }

    private func acceptClients() {
        lock.lock()
        let fd = listenFD
        lock.unlock()
        guard fd >= 0 else { return }
        while true {
            let client = Darwin.accept(fd, nil, nil)
            if client < 0 { break }
            var noSigPipe: Int32 = 1
            _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            let flags = fcntl(client, F_GETFL)
            if flags >= 0 {
                _ = fcntl(client, F_SETFL, flags & ~O_NONBLOCK)
            }
            var timeout = timeval(tv_sec: 2, tv_usec: 0)
            _ = setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            DispatchQueue.global(qos: .userInitiated).async {
                self.handle(client)
            }
        }
    }

    private func handle(_ client: Int32) {
        var buffer = [UInt8](repeating: 0, count: 2048)
        var collected = Data()
        let deadline = Date().addingTimeInterval(2)
        let marker = Data("\r\n\r\n".utf8)
        while Date() < deadline, collected.count < 8192, collected.range(of: marker) == nil {
            let count = Darwin.read(client, &buffer, buffer.count)
            if count > 0 {
                collected.append(buffer, count: count)
            } else if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
                continue
            } else {
                break
            }
        }
        let header = String(data: collected, encoding: .isoLatin1) ?? ""
        let path = requestPath(from: header)
        lock.lock()
        let body = routes[path]
        lock.unlock()
        if let body {
            dropLog("served a preview")
            write(client, status: "200 OK", body: body, type: "text/plain; charset=utf-8")
        } else {
            dropLog("preview not found")
            write(client, status: "404 Not Found", body: Data("not found".utf8), type: "text/plain; charset=utf-8")
        }
        _ = Darwin.close(client)
    }

    private func requestPath(from header: String) -> String {
        guard let line = header.split(separator: "\r\n", maxSplits: 1, omittingEmptySubsequences: false).first else {
            return ""
        }
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else { return "" }
        var raw = String(parts[1])
        if let url = URL(string: raw), url.scheme != nil {
            raw = url.path
        }
        return raw.split(separator: "?", maxSplits: 1).first.map(String.init) ?? raw
    }

    private func write(_ client: Int32, status: String, body: Data, type: String) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(type)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "X-Content-Type-Options: nosniff\r\n"
        header += "Content-Security-Policy: sandbox; default-src 'none'; style-src 'unsafe-inline'; img-src https: data:\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "Connection: close\r\n\r\n"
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

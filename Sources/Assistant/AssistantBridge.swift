import AppKit
import Foundation
import Network

/// The MCP process that Claude starts: the app binary with --mcp.
/// It connects standard input and output to the socket of the running app.
/// When the app does not run, it opens the app and waits for the socket.
nonisolated enum AssistantBridge {
    static func run() -> Never {
        let path = AssistantServer.socketURL.path
        var opened = false
        for _ in 0..<60 {
            if FileManager.default.fileExists(atPath: path), let c = connect(path) { pipe(c) }
            if !opened {
                opened = true
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                p.arguments = ["-g", Bundle.main.bundleURL.path]
                try? p.run()
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        FileHandle.standardError.write(Data("Kuvalajittelija does not answer. Open the app and try again.\n".utf8))
        exit(1)
    }

    /// Gives a ready connection to the socket, or nil.
    private static func connect(_ path: String) -> NWConnection? {
        let c = NWConnection(to: .unix(path: path), using: .tcp)
        let ready = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var ok = false
        c.stateUpdateHandler = { s in
            switch s {
            case .ready: ok = true; ready.signal()
            case .failed, .waiting, .cancelled: ready.signal()
            default: break
            }
        }
        c.start(queue: DispatchQueue(label: "bridge"))
        _ = ready.wait(timeout: .now() + 2)
        if ok { c.stateUpdateHandler = { s in if case .failed = s { exit(0) }; if case .cancelled = s { exit(0) } }; return c }
        c.cancel()
        return nil
    }

    /// Copies the input to the socket and the socket to the output until one side closes.
    private static func pipe(_ c: NWConnection) -> Never {
        @Sendable func receive() {
            c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, done, error in
                if let data, !data.isEmpty { FileHandle.standardOutput.write(data) }
                if done || error != nil { exit(0) }
                receive()
            }
        }
        receive()
        FileHandle.standardInput.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { c.cancel(); exit(0) }
            c.send(content: d, completion: .idempotent)
        }
        dispatchMain()
    }
}

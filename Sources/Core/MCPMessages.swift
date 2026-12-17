import Foundation

/// The JSON-RPC 2.0 messages of the MCP server. The server reads the requests and writes the answers with these types.
nonisolated enum MCP {
    /// The id of a request: a number or a text. The answer gives the same id.
    nonisolated enum ID: Codable, Equatable, Sendable {
        case number(Int)
        case text(String)

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Int.self) { self = .number(n) } else { self = .text(try c.decode(String.self)) }
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self {
            case .number(let n): try c.encode(n)
            case .text(let s): try c.encode(s)
            }
        }
    }

    /// The method and the id of a message. A notification has no id and gets no answer.
    nonisolated struct Head: Decodable, Sendable {
        let id: ID?
        let method: String
    }

    /// A request with its parameters. The parameters can be missing.
    nonisolated struct Request<Params: Decodable & Sendable>: Decodable, Sendable {
        let params: Params?
    }

    nonisolated struct InitializeParams: Decodable, Sendable {
        let protocolVersion: String?
    }

    /// The parameters of tools/call. Each tool reads its own arguments from the free value.
    nonisolated struct CallParams: Decodable, Sendable {
        let name: String
        let arguments: JSONValue?
    }

    nonisolated struct Response<Result: Encodable & Sendable>: Encodable, Sendable {
        var jsonrpc = "2.0"
        let id: ID
        let result: Result
    }

    nonisolated struct ErrorResponse: Encodable, Sendable {
        nonisolated struct Body: Encodable, Sendable {
            let code: Int
            let message: String
        }

        var jsonrpc = "2.0"
        let id: ID
        let error: Body

        /// The answer to a method that the server does not know.
        static func unknownMethod(_ method: String, id: ID) -> ErrorResponse {
            ErrorResponse(id: id, error: Body(code: -32601, message: "Unknown method \(method)"))
        }
    }

    /// The result of a request with no data, for example ping.
    nonisolated struct Empty: Encodable, Sendable {}

    nonisolated struct InitializeResult: Encodable, Sendable {
        nonisolated struct ServerInfo: Encodable, Sendable {
            let name: String
            let version: String
        }

        let protocolVersion: String
        var capabilities: JSONValue = ["tools": [:]]
        let serverInfo: ServerInfo
        let instructions: String
    }

    nonisolated struct Tool: Encodable, Sendable {
        let name: String
        let description: String
        let inputSchema: JSONValue
    }

    nonisolated struct ToolList: Encodable, Sendable {
        let tools: [Tool]
    }

    /// One part of the result of a tool: a text or an image.
    nonisolated struct Content: Encodable, Equatable, Sendable {
        let type: String
        var text: String?
        var data: String?
        var mimeType: String?

        static func text(_ s: String) -> Content { Content(type: "text", text: s) }
        static func jpeg(_ d: Data) -> Content { Content(type: "image", data: d.base64EncodedString(), mimeType: "image/jpeg") }
    }

    nonisolated struct ToolResult: Encodable, Equatable, Sendable {
        let content: [Content]
        var isError = false

        static func text(_ s: String, error: Bool = false) -> ToolResult { ToolResult(content: [.text(s)], isError: error) }
    }

    /// Writes a message as one line of JSON.
    static func line(_ message: some Encodable) -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = .withoutEscapingSlashes
        guard var d = try? e.encode(message) else { return nil }
        d.append(0x0A)
        return d
    }
}

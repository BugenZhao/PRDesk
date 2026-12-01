import Foundation

/// The board's Area field: the part of the code an item is about (SPEC §3.1). The raw value is the
/// option's id, which the board's contract says to match by; the cases are in the board's order.
/// Only read here: nothing in the app writes it.
enum Area: String, CaseIterable, Sendable {
    case model = "39ba8540"
    case chat = "b29af03e"
    case structuredOutput = "15b04a6c"
    case api = "957360d0"
    case engine = "166772aa"
    case multimodal = "74ab5f1b"
    case tokenizer = "b4d8b06e"
    case grpc = "7b0ef5b6"
    case observability = "40ef2c97"
    case rl = "b0cf8659"
    case infra = "431b03b2"
    case bench = "4d311809"
    /// Not frontend code at all.
    case outside = "496386a8"

    /// As on the board.
    var name: String {
        switch self {
        case .model: "Model"
        case .chat: "Chat"
        case .structuredOutput: "Structured Output"
        case .api: "API"
        case .engine: "Engine"
        case .multimodal: "Multimodal"
        case .tokenizer: "Tokenizer"
        case .grpc: "gRPC & Render"
        case .observability: "Observability"
        case .rl: "RL"
        case .infra: "Infra"
        case .bench: "Bench"
        case .outside: "Outside"
        }
    }

    /// What the Area column shows: short enough for a narrow column, a dash for what is outside.
    var columnText: String { tag ?? "–" }

    /// What a row without the column (iOS) shows before the title; nothing for what is outside.
    var tag: String? {
        switch self {
        case .structuredOutput: "SO"
        case .multimodal: "MM"
        case .tokenizer: "Token"
        case .grpc: "gRPC"
        case .observability: "Obs"
        case .outside: nil
        case .model, .chat, .api, .engine, .rl, .infra, .bench: name
        }
    }

    var rank: Int { Self.allCases.firstIndex(of: self)! }

    /// Title tags the area's tag before the title stands for: those that name it, and Rust
    /// Frontend, which most items here have and which says less than any area.
    func stands(for tag: some StringProtocol) -> Bool {
        let tag = Self.squashed(tag)
        guard self.tag != nil else { return false }
        return tag == "rustfrontend" || names.contains(tag)
    }

    /// The area an `area:` filter names.
    init?(filterName: String) {
        let name = Self.squashed(filterName)
        guard let area = Self.allCases.first(where: { $0.names.contains(name) }) else { return nil }
        self = area
    }

    /// What it goes by, in titles and in the filter.
    private var names: Set<String> {
        switch self {
        case .structuredOutput: ["structuredoutput", "structuredoutputs", "so"]
        case .multimodal: ["multimodal", "mm"]
        case .tokenizer: ["tokenizer", "token"]
        case .grpc: ["grpc", "render", "renderer", "grpc&render"]
        case .observability: ["observability", "obs"]
        case .bench: ["bench", "benchmark"]
        case .model, .chat, .api, .engine, .rl, .infra, .outside: [name.lowercased()]
        }
    }

    private static func squashed(_ name: some StringProtocol) -> String {
        String(name.lowercased().filter { $0 != " " && $0 != "-" && $0 != "_" })
    }
}

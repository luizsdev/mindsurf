import Foundation

struct ProbeError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

// LiteRT-LM C API as shipped with Skyfall 0.4.0. Resolve only inside this
// executable so the main app neither links nor loads third-party runtimes.
final class LiteRT {
    typealias Handle = UnsafeMutableRawPointer?
    typealias Out = UnsafeMutablePointer<Handle>
    typealias Text = UnsafePointer<CChar>?
    typealias Status = Int32
    typealias Create = @convention(c) (Out) -> Status
    typealias SetHandle = @convention(c) (Handle, Handle) -> Status
    typealias SetInt = @convention(c) (Handle, Int32) -> Status
    typealias SetPath = @convention(c) (Handle, Text) -> Status
    typealias Delete = @convention(c) (Handle) -> Status
    private let library: UnsafeMutableRawPointer
    private var engine: Handle = nil
    private static let directory = "/Applications/Skyfall.app/Contents/Frameworks"

    private func api<F>(_ name: String, _ type: F.Type) throws -> F {
        guard let address = dlsym(library, "litert_lm_" + name) else { throw ProbeError("Missing LiteRT API: " + name) }
        return unsafeBitCast(address, to: type)
    }

    private func check(_ status: Status) throws {
        guard status != 0 else { return }
        let message = try api("get_last_error_message", (@convention(c) () -> Text).self)()
        throw ProbeError(message.map { String(cString: $0) } ?? "LiteRT error \(status)")
    }

    init(model: String, cache: String) throws {
        guard let lib = dlopen(Self.directory + "/liblitert-lm.dylib", RTLD_NOW | RTLD_LOCAL) else {
            throw ProbeError("Cannot load the Skyfall LiteRT-LM library")
        }
        library = lib
        typealias Settings = @convention(c) (Text, Text, Text, Text, Out) -> Status
        var settings: Handle = nil
        try check(api("engine_settings_create", Settings.self)(model, "npu", "gpu", "cpu", &settings))
        defer { release("engine_settings", settings) }
        try check(api("engine_settings_set_litert_dispatch_lib_dir", SetPath.self)(settings, Self.directory))
        try check(api("engine_settings_set_cache_dir", SetPath.self)(settings, cache))
        try check(api("engine_settings_set_max_num_tokens", SetInt.self)(settings, 4096))
        try check(api("engine_create", (@convention(c) (Handle, Out) -> Status).self)(settings, &engine))
    }

    private func release(_ type: String, _ object: Handle) {
        if let object { _ = try? api(type + "_delete", Delete.self)(object) }
    }

    deinit { forget(); release("engine", engine) }

    /// How every answer starts. Giving it to the model leaves only the two numbers to write.
    private static let opening = "```json\n[\n  {\"point\": ["

    /// Gemma's own turn format, written so that one turn can be sent in parts: the picture first, the question
    /// later. The text after the picture matters: a copy cannot start right after an image token.
    private static let template = """
    {%- if is_first_part | default(false) -%}{{- '<|turn>user\\n' -}}{%- endif -%}
    {%- if message is defined -%}
    {%- for item in message['content'] -%}
    {%- if item['type'] == 'image' -%}{{- '\\n\\n<|image|>\\n\\n' -}}{%- elif item['type'] == 'text' -%}{{- item['text'] | trim -}}{%- endif -%}
    {%- endfor -%}{%- endif -%}
    {%- if is_last_part | default(false) -%}{{- '<turn|>\\n<|turn>model\\n```json\\n[\\n  {"point": [' -}}{%- endif -%}{#- is_appending_to_prefill -#}
    """

    /// A conversation that has already read a picture. Each target is asked on a copy, so the picture is read once.
    private var seen: Handle = nil

    private func send(_ conversation: Handle, _ part: [String: Any], pending: Bool) throws -> String {
        let json = try JSONSerialization.data(withJSONObject: ["role": "user", "content": [part]], options: .sortedKeys)
        var options: Handle = nil, response: Handle = nil
        try check(api("conversation_optional_args_create", Create.self)(&options))
        defer { release("conversation_optional_args", options) }
        try check(api("conversation_optional_args_set_has_pending_message",
                      (@convention(c) (Handle, Bool) -> Status).self)(options, pending))
        typealias Send = @convention(c) (Handle, Text, Text, Handle, Out) -> Status
        try check(api("conversation_send_message", Send.self)(
            conversation, String(decoding: json, as: UTF8.self), nil, options, &response))
        defer { release("json_response", response) }
        if pending { return "" }
        var text: Text = nil
        typealias Read = @convention(c) (Handle, UnsafeMutablePointer<Text>) -> Status
        try check(api("json_response_get_string", Read.self)(response, &text))
        guard let text else { throw ProbeError("Empty LiteRT response") }
        struct Reply: Decodable {
            struct Part: Decodable { let text: String? }
            let content: [Part]
        }
        return try JSONDecoder().decode(Reply.self, from: Data(String(cString: text).utf8)).content.compactMap(\.text).joined()
    }

    func look(at image: URL) throws {
        forget()
        var sampler: Handle = nil, session: Handle = nil, thinking: Handle = nil, config: Handle = nil, conversation: Handle = nil
        try check(api("sampler_params_create", (@convention(c) (Int32, Out) -> Status).self)(0, &sampler))
        defer { release("sampler_params", sampler) }
        try check(api("sampler_params_set_top_k", SetInt.self)(sampler, 1))
        try check(api("sampler_params_set_temperature", (@convention(c) (Handle, Float) -> Status).self)(sampler, 0))
        try check(api("session_config_create", Create.self)(&session))
        defer { release("session_config", session) }
        try check(api("session_config_set_sampler_params", SetHandle.self)(session, sampler))
        try check(api("session_config_set_max_output_tokens", SetInt.self)(session, 40))
        try check(api("thinking_config_create", Create.self)(&thinking))
        defer { release("thinking_config", thinking) }
        try check(api("thinking_config_set_enable_thinking", (@convention(c) (Handle, Bool) -> Status).self)(thinking, false))
        try check(api("thinking_config_set_thinking_token_budget", SetInt.self)(thinking, 0))
        try check(api("conversation_config_create", Create.self)(&config))
        defer { release("conversation_config", config) }
        try check(api("conversation_config_set_session_config", SetHandle.self)(config, session))
        try check(api("conversation_config_set_thinking_config", SetHandle.self)(config, thinking))
        try check(api("conversation_config_set_prompt_template", SetPath.self)(config, Self.template))
        typealias Start = @convention(c) (Handle, Handle, Out) -> Status
        try check(api("conversation_create", Start.self)(engine, config, &conversation))
        do { _ = try send(conversation, ["type": "image", "path": image.path], pending: true) }
        catch { release("conversation", conversation); throw error }
        seen = conversation
    }

    func forget() {
        release("conversation", seen)
        seen = nil
    }

    /// Where `target` is in the picture given to `look(at:)`.
    func point(target: String) throws -> String {
        guard let seen else { throw ProbeError("No picture") }
        var copy: Handle = nil
        try check(api("conversation_clone", (@convention(c) (Handle, Out) -> Status).self)(seen, &copy))
        defer { release("conversation", copy) }
        return Self.opening + (try send(copy, ["type": "text", "text": "Point to the \(target)."], pending: false))
    }
}

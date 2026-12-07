import Foundation
import Security

/// 区域翻译的引擎类型。上层按此选择具体 `Translator` 实现。
enum TranslationEngine: String, CaseIterable {
    case deepseek
    case apple

    var title: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .apple: return "Apple 原生"
        }
    }

    /// 引擎切换开关上显示的模式名。DeepSeek 归入更可扩展的「自定义大模型」。
    var toggleTitle: String {
        switch self {
        case .apple: return "Apple 原生"
        case .deepseek: return "自定义大模型"
        }
    }

    /// 开关上模式名旁的头像（SF Symbol）。DeepSeek 暂用占位符号。
    var avatarSymbol: String {
        switch self {
        case .apple: return "apple.logo"
        case .deepseek: return "sparkles"
        }
    }

    var subtitle: String {
        switch self {
        case .apple: return "免费 · 离线 · 需 macOS 15+"
        case .deepseek: return "接入你的大模型 API Key"
        }
    }

    /// 是否需要填写 API Key。
    var needsAPIKey: Bool { self == .deepseek }
}

/// 把非 Sendable 值（如 NSImage）安全地带过 Task 边界；调用方须保证只在同一线程（主线程）使用。
struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// OCR 出的一行文字及其在选区内的归一化位置（Vision 坐标：左下原点，[0,1]）。
struct OCRLine {
    let text: String
    /// 归一化 boundingBox，origin 左下。覆盖层按选区尺寸换算成视图坐标。
    let box: CGRect
}

/// 翻译引擎抽象：输入若干行原文，返回一一对应的译文行。
protocol Translator {
    var isAvailable: Bool { get }
    func translate(_ lines: [String], to target: String) async throws -> [String]
}

/// 支持增量输出的引擎（目前只有 DeepSeek）。每解析出一行完整译文就回调一次，
/// 让覆盖层先出骨架行、再逐行替换，而不是等整段返回才建窗。
protocol StreamingTranslator: Translator {
    /// - Parameter onLines: 已完成行的快照，长度恒等于输入行数（未完成位置为空串），在主线程回调。
    /// - Returns: 与输入等长的最终译文行。
    func translateStreaming(_ lines: [String], to target: String,
                            onLines: @escaping @MainActor ([String]) -> Void) async throws -> [String]
}

enum TranslationError: LocalizedError {
    case missingAPIKey
    case badResponse(String)
    case engineUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .missingAPIKey: return "未配置 DeepSeek API Key，请到设置 → 翻译中填写"
        case .badResponse(let detail): return "翻译服务返回异常：\(detail)"
        case .engineUnavailable(let detail): return detail
        }
    }
}

// MARK: - 调试日志

/// 翻译调试日志：开关开启时把消息写进 `~/Library/Logs/IntentCapture/translation.log` 并 NSLog。
/// 脱敏原则：只记 target / 行数 / 字符数 / HTTP 状态，绝不写入原文、译文或 API Key。
enum TranslationDebugLog {
    static var isEnabled: Bool { AppSettings.shared.translationDebugLogEnabled }

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/IntentCapture", isDirectory: true)
        return dir.appendingPathComponent("translation.log")
    }

    static func log(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        let text = message()
        NSLog("IntentCapture 翻译: %@", text)
        append("[\(timestamp())] \(text)\n")
    }

    /// OCR 状态日志：错误必须无条件进 NSLog（`log stream` / Console.app 里能查到），
    /// 明细落文件仍受调试开关控制。只记状态、行数、字符数与错误，绝不记识别出的原文。
    static func ocr(_ message: @autoclosure () -> String) {
        let text = message()
        NSLog("IntentCapture OCR: %@", text)
        guard isEnabled else { return }
        append("[\(timestamp())] OCR \(text)\n")
    }

    private static func append(_ line: String) {
        let url = fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter.string(from: Date())
    }
}

// MARK: - DeepSeek（OpenAI 兼容 /chat/completions，仅用 URLSession，零依赖）

final class DeepSeekTranslator: StreamingTranslator {
    private let apiKey: String
    /// 默认线上接口；单测/本地回放时可通过 `init` 覆盖成别的 OpenAI 兼容端点。
    private let endpoint: URL

    init(apiKey: String, endpoint: URL = URL(string: "https://api.deepseek.com/chat/completions")!) {
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.endpoint = endpoint
    }

    var isAvailable: Bool { !apiKey.isEmpty }

    /// 非流式整段返回（保留给不支持流式的调用方与回归对照）。
    func translate(_ lines: [String], to target: String) async throws -> [String] {
        guard !apiKey.isEmpty else { throw TranslationError.missingAPIKey }
        guard !lines.isEmpty else { return [] }

        let request = try makeRequest(lines: lines, to: target, stream: false)
        TranslationDebugLog.log("DeepSeek 请求 target=\(target) 行数=\(lines.count) 原文字符数=\(lines.reduce(0) { $0 + $1.count })")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranslationError.badResponse("无 HTTP 响应")
        }
        guard http.statusCode == 200 else {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            TranslationDebugLog.log("DeepSeek 失败 HTTP \(http.statusCode): \(msg.prefix(400))")
            throw TranslationError.badResponse("HTTP \(http.statusCode) \(msg.prefix(200))")
        }

        let content = try Self.extractContent(from: data)
        TranslationDebugLog.log("DeepSeek 原始返回 \(content.count) 字符")
        let result = Self.parseLines(from: content, expected: lines.count)
        TranslationDebugLog.log("DeepSeek 解析后 \(result.count) 行")
        return result
    }

    /// 流式翻译：`stream: true`，边解析 SSE 边把已完成行交出去。
    /// 中断（网络错误 / 超时 / 非 200）时抛错，但调用方通过 `onLines` 已经拿到了已完成部分。
    func translateStreaming(_ lines: [String], to target: String,
                            onLines: @escaping @MainActor ([String]) -> Void) async throws -> [String] {
        guard !apiKey.isEmpty else { throw TranslationError.missingAPIKey }
        guard !lines.isEmpty else { return [] }

        let request = try makeRequest(lines: lines, to: target, stream: true)
        TranslationDebugLog.log("DeepSeek 流式请求 target=\(target) 行数=\(lines.count) 原文字符数=\(lines.reduce(0) { $0 + $1.count })")

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw TranslationError.badResponse("无 HTTP 响应")
        }
        guard http.statusCode == 200 else {
            var body = Data()
            do {
                for try await byte in bytes {
                    body.append(byte)
                    if body.count >= 2048 { break }
                }
            } catch {
                TranslationDebugLog.log("DeepSeek 流式错误响应读取失败: \(error)")
            }
            let msg = String(data: body, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            TranslationDebugLog.log("DeepSeek 流式失败 HTTP \(http.statusCode): \(msg.prefix(400))")
            throw TranslationError.badResponse("HTTP \(http.statusCode) \(msg.prefix(200))")
        }

        var parser = StreamingLinesParser()
        var deliveredCount = 0
        var sawDone = false
        for try await line in bytes.lines {
            guard let payload = SSEDecoder.payload(from: line) else { continue }
            if payload == "[DONE]" {
                sawDone = true
                break
            }
            guard let delta = SSEDecoder.contentDelta(in: payload), !delta.isEmpty else { continue }
            let completed = parser.append(delta)
            guard completed.count > deliveredCount else { continue }
            deliveredCount = completed.count
            let snapshot = Self.reconcile(completed, expected: lines.count)
            await onLines(snapshot)
        }

        if !sawDone {
            TranslationDebugLog.log("DeepSeek 流式结束但没有收到 [DONE]，按已收到的部分收尾")
        }
        // 收尾以「已闭合的字符串」为准；模型若没按 json_object 返回，再退回整体解析。
        var merged = Self.reconcile(parser.completed, expected: lines.count)
        let fallback = Self.parseLines(from: parser.raw, expected: lines.count)
        for index in merged.indices where merged[index].isEmpty {
            merged[index] = fallback[index]
        }
        TranslationDebugLog.log("DeepSeek 流式完成 \(merged.filter { !$0.isEmpty }.count)/\(lines.count) 行 content=\(parser.raw.count) 字符")
        return merged
    }

    /// 请求体构造的唯一真相源：非流式 / 流式共用，只差一个 `stream` 字段。
    private func makeRequest(lines: [String], to target: String, stream: Bool) throws -> URLRequest {
        // 以 JSON 数组承载原文，要求模型返回等长对象 {"lines": [...]}，保证逐行对齐。
        let payloadLines = try String(data: JSONEncoder().encode(lines), encoding: .utf8) ?? "[]"
        let system = """
        你是一个翻译引擎。把用户提供的 JSON 字符串数组中的每一项翻译成\(target)。
        只返回一个 JSON 对象，形如 {"lines": ["译文1", "译文2", ...]}，
        数组长度与顺序必须与输入完全一致；只输出译文本身，不要解释、不要加引号以外的多余字符。
        若某项已是目标语言或无需翻译，原样返回该项。
        """

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 30

        var body: [String: Any] = [
            "model": "deepseek-chat",
            "temperature": 0,
            "response_format": ["type": "json_object"],
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": payloadLines]
            ]
        ]
        if stream {
            body["stream"] = true
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    /// 取出 choices[0].message.content。
    private static func extractContent(from data: Data) throws -> String {
        guard
            let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = root["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            throw TranslationError.badResponse("无法解析 choices.message.content")
        }
        return content
    }

    /// 从模型返回的 content 里解析出译文行；解析失败时回退按换行切分。
    private static func parseLines(from content: String, expected: Int) -> [String] {
        let cleaned = content
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let data = cleaned.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let arr = obj["lines"] as? [String] {
            return Self.reconcile(arr, expected: expected)
        }
        if let data = cleaned.data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [String] {
            return Self.reconcile(arr, expected: expected)
        }
        // 回退：按换行切分。
        let fallback = cleaned.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return Self.reconcile(fallback, expected: expected)
    }

    /// 补齐/截断到期望行数，避免覆盖层错位。
    private static func reconcile(_ arr: [String], expected: Int) -> [String] {
        if arr.count == expected { return arr }
        if arr.count > expected { return Array(arr.prefix(expected)) }
        return arr + Array(repeating: "", count: expected - arr.count)
    }
}

// MARK: - Keychain

/// 极简 Keychain 读写（generic password），用于存 API Key。
enum KeychainStore {
    /// Keychain service 名：与 bundle id 一致，值保持历史不变（否则已有项会找不到）。
    /// 做成 `var` 只为让测试把它指到隔离的 service 上，避免测试读写用户真实 Key 项；
    /// 正式代码不得修改它。
    static var service = "local.intentcapture.mac"

    static func write(_ value: String, account: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(attrs as CFDictionary, nil)
        if status != errSecSuccess {
            // 只记状态码，不记内容；写失败时上层还会保留旧存储，不静默丢 Key。
            NSLog("IntentCapture Keychain: 写入 %@ 失败 status=%d", account, status)
        }
    }

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    /// 只判断是否已存在（不取出内容）：给设置页区分「没有 Key」与「有但这次读不出来」用。
    static func contains(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        return SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

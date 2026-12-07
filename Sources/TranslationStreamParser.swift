import Foundation

/// DeepSeek 流式返回（OpenAI 兼容 SSE）的**纯逻辑**部分：不碰网络、不碰 UI，便于单测。
///
/// 流式约定：每个事件一行 `data: {...}`，结尾一行 `data: [DONE]`；正文在
/// `choices[0].delta.content` 里逐段吐出来。因为请求带 `response_format: json_object`，
/// 拼起来的 content 是 `{"lines": ["译文1", "译文2", ...]}` 这种 JSON，所以可以
/// 在流还没结束时就把「已经闭合的字符串」当作已完成的行交给 UI。
enum SSEDecoder {
    /// 取出一行 SSE 里的 data 载荷；空行、注释行、`event:` / `id:` 行返回 nil。
    static func payload(from line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = trimmed.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
        return payload.isEmpty ? nil : payload
    }

    /// 取出 `choices[0].delta.content`；心跳、首尾元数据这类没有正文的事件返回 nil。
    static func contentDelta(in payload: String) -> String? {
        guard let data = payload.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any],
              let content = delta["content"] as? String else {
            return nil
        }
        return content
    }
}

/// 从逐段到达的 JSON content 里增量抽出 `{"lines": [...]}` 中已闭合的字符串。
///
/// 每次都基于累积全文重新扫描，而不是维护游标：译文总量只有几百到几千字符，
/// 重扫成本可以忽略，换来的是「任意时刻中断都能拿到正确的已完成行」。
struct StreamingLinesParser {
    /// 累积的完整 content（流结束后可用于兜底整体解析）。
    private(set) var raw = ""
    /// 当前已经解析出的完成行，顺序与请求一致。
    private(set) var completed: [String] = []

    /// 喂入一段新 content，返回到目前为止已完成的全部译文行。
    @discardableResult
    mutating func append(_ chunk: String) -> [String] {
        guard !chunk.isEmpty else { return completed }
        raw += chunk
        completed = Self.extractCompletedLines(from: raw)
        return completed
    }

    /// 切出 `"lines"` 数组里所有已经闭合的 JSON 字符串；未闭合的尾部直接丢弃。
    static func extractCompletedLines(from raw: String) -> [String] {
        guard let arrayStart = arrayStartIndex(in: raw) else { return [] }
        var index = raw.index(after: arrayStart)
        var lines: [String] = []
        var current = ""
        var inString = false
        var escaped = false

        while index < raw.endIndex {
            let character = raw[index]
            if inString {
                if escaped {
                    current.append(character)
                    escaped = false
                } else if character == "\\" {
                    current.append(character)
                    escaped = true
                } else if character == "\"" {
                    if let decoded = decodeJSONString(current) { lines.append(decoded) }
                    inString = false
                    current = ""
                } else {
                    current.append(character)
                }
            } else if character == "\"" {
                inString = true
            } else if character == "]" {
                break
            }
            index = raw.index(after: index)
        }
        return lines
    }

    /// 找到 `"lines"` 之后那个数组的 `[`，跳过中间的空格与冒号。
    private static func arrayStartIndex(in raw: String) -> String.Index? {
        var searchStart = raw.startIndex
        while let keyRange = raw.range(of: "\"lines\"", range: searchStart..<raw.endIndex) {
            var index = keyRange.upperBound
            while index < raw.endIndex, raw[index] == " " || raw[index] == "\t" || raw[index] == "\n" {
                index = raw.index(after: index)
            }
            if index < raw.endIndex, raw[index] == ":" {
                index = raw.index(after: index)
                while index < raw.endIndex, raw[index] == " " || raw[index] == "\t" || raw[index] == "\n" {
                    index = raw.index(after: index)
                }
            }
            if index < raw.endIndex, raw[index] == "[" { return index }
            searchStart = keyRange.upperBound
        }
        return nil
    }

    /// 把扫描到的字符串内容（含转义序列）按 JSON 规则解码。
    private static func decodeJSONString(_ content: String) -> String? {
        guard let data = "\"\(content)\"".data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(String.self, from: data)
    }
}

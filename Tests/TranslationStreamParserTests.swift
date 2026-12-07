import Foundation

private enum TestFailure: Error {
    case assertion(String)
}

/// 流式翻译解析的回归测试：SSE 载荷/增量抽取 + 边收边切出已完成译文行。
/// 只编译 Sources/TranslationStreamParser.swift 与本文件，不需要网络与 UI。
@main
struct TranslationStreamParserTests {
    static func main() throws {
        try testSSEPayload()
        try testContentDelta()
        try testIncrementalLines()
        try testEscapes()
        try testIgnoresIncompleteTail()
        print("translation stream parser tests passed.")
    }

    private static func testSSEPayload() throws {
        guard SSEDecoder.payload(from: #"data: {"choices":[]}"#) == #"{"choices":[]}"# else {
            throw TestFailure.assertion("data: 前缀的载荷应原样取出")
        }
        guard SSEDecoder.payload(from: "data:[DONE]") == "[DONE]" else {
            throw TestFailure.assertion("data: 后无空格时也要能取出 [DONE]")
        }
        guard SSEDecoder.payload(from: ": keep-alive") == nil else {
            throw TestFailure.assertion("注释行不是载荷")
        }
        guard SSEDecoder.payload(from: "") == nil else {
            throw TestFailure.assertion("空行不是载荷")
        }
        guard SSEDecoder.payload(from: "event: ping") == nil else {
            throw TestFailure.assertion("event: 行不是载荷")
        }
    }

    private static func testContentDelta() throws {
        let payload = #"{"choices":[{"delta":{"content":"{\"lines\""},"finish_reason":null}]}"#
        guard SSEDecoder.contentDelta(in: payload) == #"{"lines""# else {
            throw TestFailure.assertion("应取出 choices[0].delta.content 的正文片段")
        }
        guard SSEDecoder.contentDelta(in: #"{"choices":[{"delta":{},"finish_reason":"stop"}]}"#) == nil else {
            throw TestFailure.assertion("没有 content 的收尾事件应返回 nil")
        }
        guard SSEDecoder.contentDelta(in: "not json") == nil else {
            throw TestFailure.assertion("非 JSON 载荷应返回 nil 而不是崩溃")
        }
    }

    /// 逐段到达时必须逐行产出：先有第一行，再有第二行，不能等收尾才给。
    private static func testIncrementalLines() throws {
        var parser = StreamingLinesParser()
        guard parser.append(#"{"lines": ["你好""#) == ["你好"] else {
            throw TestFailure.assertion("第一行闭合后应立即产出")
        }
        let afterSecond = parser.append(#", "世界"]}"#)
        guard afterSecond == ["你好", "世界"] else {
            throw TestFailure.assertion("第二行闭合后应产出两行，实际 \(afterSecond)")
        }
        guard parser.raw == #"{"lines": ["你好", "世界"]}"# else {
            throw TestFailure.assertion("累积 content 应完整保留，便于收尾兜底解析")
        }
    }

    private static func testEscapes() throws {
        var parser = StreamingLinesParser()
        // JSON 里中文可能被转义成 \uXXXX，引号与换行也需要正确还原。
        let chunk = #"{"lines": ["\u4f60\u597d", "say \"hi\"", "a\nb"]"#
        _ = parser.append(chunk)
        guard parser.completed == ["你好", "say \"hi\"", "a\nb"] else {
            throw TestFailure.assertion("转义序列应还原成真实文本，实际 \(parser.completed)")
        }
    }

    /// 尾部未闭合的字符串不能被当成已完成行，否则 UI 会闪出半截译文。
    private static func testIgnoresIncompleteTail() throws {
        var parser = StreamingLinesParser()
        let partial = parser.append(#"{"lines": ["完整", "半截"#)
        guard partial == ["完整"] else {
            throw TestFailure.assertion("未闭合的尾部不应产出，实际 \(partial)")
        }
        guard StreamingLinesParser.extractCompletedLines(from: #"{"lines": ["a", "b\""#).count == 1 else {
            throw TestFailure.assertion("以转义引号结尾的半行不应算完成")
        }
    }
}

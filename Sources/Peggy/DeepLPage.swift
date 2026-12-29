import WebKit

enum DeepLPage {
    static func url(_ query: ReadingQuery) -> URL? {
        let target = query.target == .chinese ? "zh" : query.target.identifier
        let source = query.source == "zh-Hans" ? "zh" : query.source
        guard let encoded = query.text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "https://www.deepl.com/en/translator#\(source)/\(target)/\(encoded)")
    }

    // Only one idle page. A running request owns its page exclusively.
    @MainActor private static var idle: (page: WKWebView, source: String, target: ReadingLanguage)?
    @MainActor private static var expiry: Task<Void, Never>?

    @MainActor private static func trusted(_ page: WKWebView) -> Bool {
        page.url?.host == "www.deepl.com" && page.url?.scheme == "https" &&
        page.url?.path.hasSuffix("/translator") == true
    }

    private static let fields = """
        const fields = [...document.querySelectorAll('[contenteditable="true"]')].filter(e => e.offsetWidth > 0);
        """
    @MainActor private static func read(_ page: WKWebView) async -> [String]? {
        guard trusted(page) else { return nil }
        let script = "(() => { " + fields + " return fields.map(e => e.innerText.trim()); })()"
        return try? await page.evaluateJavaScript(script) as? [String]
    }

    @MainActor private static func replace(_ page: WKWebView, with text: String) async -> Bool {
        guard trusted(page) else { return false }
        let script = fields + """
            if (!location.pathname.endsWith('/translator') || location.origin !== 'https://www.deepl.com') return false;
            if (fields.length !== 2 && !(text && fields.length === 1)) return false;
            if (text && fields.some(e => e.innerText.trim())) return false;
            fields[0].focus();
            const range = document.createRange();
            range.selectNodeContents(fields[0]);
            const selection = window.getSelection();
            selection.removeAllRanges();
            selection.addRange(range);
            return text ? document.execCommand('insertText', false, text) : document.execCommand('delete');
            """
        // Keep user text out of the script and the system clipboard.
        return await withCheckedContinuation { continuation in
            page.callAsyncJavaScript(script, arguments: ["text": text], in: nil, in: .page) { result in
                continuation.resume(returning: (try? result.get() as? Bool) == true)
            }
        }
    }

    static func readyForReuse(_ fields: [String]?) -> Bool {
        // DeepL can remove the output editor when the input is empty.
        fields == [""] || fields == ["", ""]
    }

    @MainActor private static func recycle(_ page: WKWebView, source: String, target: ReadingLanguage) async {
        guard await replace(page, with: "") else { return }
        // DeepL changes the source before updating its result. Do not reuse either field until both clear.
        for _ in 0..<8 {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            guard readyForReuse(await read(page)) else { continue }
            expiry?.cancel()
            idle = (page, source, target)
            expiry = Task {
                do { try await Task.sleep(for: .seconds(45)) } catch { return }
                idle = nil
            }
            return
        }
    }

    @MainActor private static func acquire(_ query: ReadingQuery, url: URL) async -> WKWebView {
        if let cached = idle {
            idle = nil
            expiry?.cancel()
            if cached.source == query.source, cached.target == query.target,
               await replace(cached.page, with: query.text) { return cached.page }
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = WKWebView(frame: CGRect(x: 0, y: 0, width: 960, height: 700), configuration: configuration)
        page.load(URLRequest(url: url, timeoutInterval: 30))
        return page
    }

    @MainActor
    static func translate(_ query: ReadingQuery) async throws -> String {
        guard query.text.utf16.count <= 5000 else { throw ReadingEngine.Failure.length }
        guard let url = url(query) else { throw ReadingEngine.Failure.unavailable }
        try Task.checkCancellation()
        let page = await acquire(query, url: url)
        let expected = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var previous = ""
        let deadline = ContinuousClock.now + .seconds(40)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(200))
            guard let values = await read(page), values.count == 2, values[0] == expected, !values[1].isEmpty else {
                previous = ""
                continue
            }
            if previous == values[1] {
                try Task.checkCancellation()
                await recycle(page, source: query.source, target: query.target)
                try Task.checkCancellation()
                return previous
            }
            previous = values[1]
        }
        page.stopLoading()
        throw ReadingEngine.Failure.webTimeout
    }
}

import Foundation

enum ReadingMode: String, CaseIterable {
    case ask = "每次询问", youdao = "网易有道", deepL = "DeepL", apple = "Apple", ai = "AI 翻译"
}

enum ReadingEngine: String {
    case dictionary = "网易有道", deepL = "DeepL", apple = "Apple", ai = "AI 翻译", explain = "解释报错"

    static func recommended(_ query: ReadingQuery) -> Self {
        query.target == .chinese && query.source == "en" ||
            query.target == .english && query.source == "zh-Hans" ? .dictionary : .deepL
    }

    enum Failure: LocalizedError {
        case unavailable, missing, length, limited, auth, quota, webTimeout
        var errorDescription: String? {
            switch self {
            case .webTimeout: "DeepL 网页未返回译文，请检查网络或在浏览器中打开。"
            case .limited: "DeepL 暂时限流，请稍后再试或切换服务。"
            case .auth: "DeepL 密钥无效，请检查 API 密钥。"
            case .quota: "DeepL 翻译额度已用完。"
            case .unavailable: "服务暂时不可用，请重试或切换服务。"
            case .missing: "有道没有返回对应译文，请试试其他服务。"
            case .length: "请分段翻译，每次最多 5,000 字。"
            }
        }
    }

    func request(_ query: ReadingQuery, key: String = "") throws -> URLRequest {
        guard query.text.utf16.count <= 5000 else { throw Failure.length }
        if self == .deepL {
            let host = key.hasSuffix(":fx") ? "api-free.deepl.com" : "api.deepl.com"
            guard !key.isEmpty else { throw Failure.auth }
            let endpoint = "https://\(host)/v2/translate"
            var request = URLRequest(url: URL(string: endpoint)!, timeoutInterval: 12)
            request.httpMethod = "POST"
            request.setValue("DeepL-Auth-Key " + key, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let target = query.target == .chinese ? "ZH-HANS" : query.target.identifier.uppercased()
            let body: [String: Any] = ["text": [query.text], "target_lang": target]
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            return request
        }
        guard self == .dictionary else { throw Failure.unavailable }
        let address = "https://dict.youdao.com/jsonapi_s?doctype=json&jsonversion=4&le=en"
        guard let url = URL(string: address),
              let encoded = query.text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
            throw Failure.unavailable
        }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(("q=" + encoded).utf8)
        return request
    }

    func parse(_ data: Data, target: ReadingLanguage = .chinese) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw Failure.unavailable }
        switch self {
        case .dictionary:
            guard let root = json as? [String: Any] else { throw Failure.missing }
            if let sentence = root["fanyi"] as? [String: Any] {
                let expected = target == .chinese ? "en2zh-CHS" : "zh-CHS2en"
                guard sentence["type"] as? String == expected,
                      let text = sentence["tran"] as? String, !text.isEmpty else { throw Failure.missing }
                return text
            }
            let english = target == .english
            guard let dict = root[english ? "ce" : "ec"] as? [String: Any], let word = dict["word"] as? [String: Any],
                  let rows = word["trs"] as? [[String: Any]] else { throw Failure.missing }
            var lines = rows.compactMap { row -> String? in
                guard let value = row[english ? "#text" : "tran"] as? String, !value.isEmpty else { return nil }
                return ((row["pos"] as? String).map { $0 + " " } ?? "") + value
            }
            guard !lines.isEmpty else { throw Failure.missing }
            if let phone = word["usphone"] as? String, !phone.isEmpty { lines.insert("美 /\(phone)/", at: 0) }
            return lines.joined(separator: "\n")
        case .deepL:
            guard let root = json as? [String: Any], let rows = root["translations"] as? [[String: Any]],
                  let value = rows.first?["text"] as? String, !value.isEmpty else { throw Failure.unavailable }
            return value
        case .apple, .ai, .explain: throw Failure.unavailable
        }
    }

    func translate(_ query: ReadingQuery, useKey: Bool = false) async throws -> String {
        if self == .deepL && !useKey { return try await DeepLPage.translate(query) }
        let request = try request(query, key: self == .deepL && useKey ? ChatTranslation.deepLCredential.key() : "")
        do { return try parse(await TranslationHTTP.send(request), target: query.target) }
        catch ChatTranslation.Failure.status(429) where self == .deepL { throw Failure.limited }
        catch ChatTranslation.Failure.status(403) where self == .deepL && useKey { throw Failure.auth }
        catch ChatTranslation.Failure.status(456) where self == .deepL { throw Failure.quota }
        catch let error as Failure { throw error }
        catch { throw Failure.unavailable }
    }
}

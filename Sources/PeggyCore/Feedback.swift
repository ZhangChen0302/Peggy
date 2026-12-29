import Foundation

public enum Feedback: String, CaseIterable {
    case bug = "bug_report.yml"
    case feature = "feature_request.yml"
    case experience = "experience.yml"

    public static let repository = URL(string: "https://github.com/ZhangChen0302/Peggy")!

    public func url(version: String, macOS: String, chip: String, includeEnvironment: Bool) -> URL {
        var components = URLComponents(url: Self.repository.appendingPathComponent("issues/new"), resolvingAgainstBaseURL: false)!
        var fields = [URLQueryItem(name: "template", value: rawValue)]
        if includeEnvironment {
            fields += [URLQueryItem(name: "peggy_version", value: version),
                       URLQueryItem(name: "macos_version", value: macOS),
                       URLQueryItem(name: "chip", value: chip)]
        }
        components.queryItems = fields
        return components.url ?? Self.repository.appendingPathComponent("issues/new/choose")
    }
}

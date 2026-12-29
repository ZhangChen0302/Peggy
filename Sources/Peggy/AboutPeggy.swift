import SwiftUI
import PeggyCore

struct AboutPeggy: View {
    @State private var includeEnvironment = true
    @Environment(\.openURL) private var openURL
    @State private var failed = false
    static let version = Bundle.main.object(forInfoDictionaryKey: "PeggyVersion") as? String
        ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "开发版"
    private let macOS = {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }()
    private let chip = {
        #if arch(arm64)
        return "Apple Silicon"
        #else
        // A translated x86_64 process can still be running on Apple Silicon.
        var translated: Int32 = 0
        var size = MemoryLayout.size(ofValue: translated)
        sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0)
        return translated == 1 ? "Apple Silicon" : "Intel"
        #endif
    }()

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Peggy " + Self.version).font(.title2.bold())
                        Text("随手挂在屏幕边缘的洞洞板").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("GitHub ↗", destination: Feedback.repository)
                }
            }
            Section("社区反馈") {
                feedback(.bug, "反馈问题", "ladybug", "功能异常、闪退或卡顿")
                feedback(.experience, "改进体验", "cursorarrow.click", "布局、操作或提示不够顺手")
                feedback(.feature, "提出建议", "lightbulb", "分享新需求和使用场景")
                Toggle("打开 GitHub 时预填版本与芯片", isOn: $includeEnvironment)
                Text("Peggy \(Self.version)  ·  macOS \(macOS)  ·  \(chip)")
                    .foregroundStyle(.secondary).textSelection(.enabled)
                if failed { Text("无法打开浏览器，请检查默认浏览器设置。").foregroundStyle(.red) }
            }
            Section {
                Text("反馈会在浏览器中打开，由你确认提交。公开内容请先打码，勿附密钥、剪贴板记录或私人截图。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Link("安全漏洞请按私密报告指引处理 ↗", destination: Feedback.repository.appendingPathComponent("security/policy"))
            }
        }.formStyle(.grouped)
    }

    private func feedback(_ type: Feedback, _ title: String, _ icon: String, _ detail: String) -> some View {
        Button {
            openURL(type.url(version: Self.version, macOS: macOS, chip: chip, includeEnvironment: includeEnvironment)) {
                failed = !$0
            }
        } label: {
            HStack {
                Image(systemName: icon).frame(width: 22).foregroundStyle(Color.peggyAccent)
                Text(title)
                Spacer()
                Text(detail).foregroundStyle(.secondary)
                Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).actionHint("在 GitHub 打开「" + title + "」表单")
    }
}

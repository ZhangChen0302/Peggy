import SwiftUI
import PeggyCore

struct ShortcutView: View {
    @ObservedObject var keys: HotKeys
    @ObservedObject var hooks: Hooks

    @Binding var query: String
    private func row(_ action: String) -> some View {
        let recording = keys.recording == action
        let key = keys.bindings.values[action]
        let hook = hooks.items.first { $0.id == action }
        return HStack(spacing: 10) {
            if let hook, Peg.owner(action) == nil {
                Image(nsImage: hook.icon).resizable().frame(width: 26, height: 26)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(keys.name(action)).lineLimit(1).truncationMode(.middle)
                if !hooks.allows(action) {
                    Text("挂件已停用，快捷键未注册").font(.caption).foregroundStyle(.secondary)
                } else if let issue = keys.issues[action] {
                    Text(issue).font(.caption).foregroundStyle(.red)
                } else if hook == nil && !HotKeys.actions.contains(action) {
                    Text("已从板上摘下，快捷键仍保留").font(.caption).foregroundStyle(.secondary)
                }
            }.help(hook?.folder?.path ?? (hook?.isWidget == true || hook?.toolSymbol != nil ? nil : hook?.url.path) ?? keys.name(action))
            Spacer()
            Button {
                keys.feedback = nil
                keys.recording = recording ? nil : action
            } label: {
                Text(recording ? "请按组合键…" : key?.title ?? "录制")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .frame(width: 104, height: 26)
                    .background(recording ? Color.peggyAccent.opacity(0.18) : Color.primary.opacity(0.055),
                                in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(recording ? Color.peggyAccent : .clear))
            }.buttonStyle(.plain).actionHint("录制快捷键").disabled(!hooks.allows(action))
            Button { keys.assign(nil, to: action) } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }.buttonStyle(.plain).actionHint("清除快捷键").disabled(key == nil)
        }.frame(height: 40)
    }

    var body: some View {
        let paths = hooks.items.filter { !$0.isWidget && $0.toolSymbol == nil }.map { $0.id }
        let detached = keys.bindings.values.keys.filter { !HotKeys.actions.contains($0) && !paths.contains($0) }.sorted()
        let matches: (String) -> Bool = { action in
            query.isEmpty || keys.name(action).localizedCaseInsensitiveContains(query)
                || (Peg.owner(action)?.title.localizedCaseInsensitiveContains(query) == true)
                || keys.bindings.values[action]?.title.localizedCaseInsensitiveContains(query) == true
        }
        let actions = HotKeys.actions.filter(matches)
        let apps = (paths + detached).filter(matches)
        VStack(alignment: .leading, spacing: 12) {
            TextField("搜索挂件、动作或组合键", text: $query).textFieldStyle(.roundedBorder)
                .onChange(of: query) { _, _ in keys.recording = nil; keys.feedback = nil }
            if !keys.issues.isEmpty {
                Label("有 \(keys.issues.count) 个快捷键不可用，请更换组合键", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    if actions.contains("board") { row("board") }
                    ForEach(Peg.allCases) { peg in
                        let visible = peg.actions.filter(matches)
                        if !visible.isEmpty {
                            Text(peg.title).font(.headline).padding(.top, 10)
                            ForEach(visible, id: \.self) { row($0) }
                            Divider()
                        }
                    }
                    if !apps.isEmpty {
                        Text("打开挂钩").font(.headline)
                        ForEach(apps, id: \.self) { row($0) }
                    }
                    if actions.isEmpty && apps.isEmpty { Text("没有匹配的快捷键").foregroundStyle(.secondary) }
                }.padding(.horizontal, 14).padding(.vertical, 8)
            }.background(.background, in: RoundedRectangle(cornerRadius: 12))
            Text(keys.feedback ?? (keys.recording == nil ? "点击按键录制，使用至少两个修饰键和一个字母、数字或空格。" : "按 Esc 取消录制。"))
                .font(.callout).foregroundStyle(keys.feedback == nil ? Color.secondary : .red)
        }.padding(.horizontal, 22).padding(.bottom, 18)
    }
}

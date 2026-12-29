import SwiftUI
import PeggyCore

enum Peg: String, CaseIterable, Identifiable {
    case screenshot, liveInk, canvas, ocr, pickColor, clipboard, translation, todo, shelf, scratch, qr, awake, diff, json
    var id: String { rawValue }
    var title: String {
        switch self {
        case .translation: "翻译"
        case .ocr: "取字"
        default: hooks[0].name
        }
    }
    var actions: [String] {
        switch self {
        case .screenshot: ["screenshot", "shotCopy", "shotPin", "shotAgain"]
        case .ocr: ["ocr", "ocrReview"]
        case .pickColor: ["pickColor", "pickSeries"]
        case .translation: ["translation", "inputTranslation"]
        case .clipboard: ["clipboard", "pasteNext"]
        case .qr: ["qr", "scanQR"]
        default: [rawValue]
        }
    }
    var hooks: [Hook] { actions.compactMap(Hook.restore) }
    static func owner(_ action: String) -> Peg? { allCases.first { $0.actions.contains(action) } }
    var tint: Color {
        switch self {
        case .screenshot, .liveInk, .scratch: .orange
        case .canvas, .ocr, .todo: .teal
        case .translation, .qr: .indigo
        case .awake: .brown
        case .pickColor: .pink
        default: .blue
        }
    }
    var detail: String {
        switch self {
        case .screenshot: "框选、长截图、标注与钉屏"
        case .liveInk: "在桌面绘制并复制带标注的屏幕"
        case .canvas: "多图对比、标注与拼图导出"
        case .ocr: "识别后查看文字，可同时复制"
        case .pickColor: "单点或连续采集屏幕颜色"
        case .translation: "选中文字或手动输入翻译"
        case .clipboard: "摘下仍可记录，停用暂停记录，启用恢复原策略"
        case .todo: "快速添加和管理清单，停用不取消已安排的提醒"
        case .shelf: "拖放暂存文件，支持多个托盘"
        case .json: "格式化、转义、JSONPath 查询和生成脑图"
        case .diff: "左右对照两段文本，定位改动与增删"
        case .scratch: "多页临时草稿，退出 Peggy 后清空"
        case .qr: "生成二维码或识别图片和屏幕"
        case .awake: "临时阻止休眠，停用会结束当前计时"
        }
    }
}

extension Hooks {
    func enabled(_ peg: Peg) -> Bool { !disabledPegs.contains(peg.rawValue) }
    func allows(_ action: String) -> Bool { Peg.owner(action).map(enabled) ?? true }

    func setEnabled(_ peg: Peg, _ on: Bool) {
        guard on != enabled(peg), editor == nil else { return }
        if on { disabledPegs.remove(peg.id) } else { disabledPegs.insert(peg.id) }
        defaults.set(disabledPegs.sorted(), forKey: "disabledPegs.v1")
        if peg == .clipboard { history.store.setEnabled(on) }
        if peg == .translation { translator.setEnabled(on) }
        if !on {
            switch peg {
            case .clipboard: history.close()
            case .awake: awake.stop()
            case .canvas: canvas.window?.close()
            case .shelf: shelf.closeWindows()
            case .json: json.panel?.close()
            case .diff: diff.panel?.close()
            case .scratch: scratch.panel?.close()
            case .qr: screenshot.qr.panel?.close()
            case .pickColor: screenshot.colors.panel?.close()
            case .ocr: screenshot.reader.closeWindows()
            default: break
            }
        }
        availabilityChanged(peg)
    }

    func place(_ hook: Hook, onBoard: Bool) {
        guard editor == nil, Peg.owner(hook.id) != nil, !onBoard || allows(hook.id) else { return }
        if !onBoard { remove(hook); return }
        var next = layout
        next.insert([hook], size: hook.isWidget ? .large : .single)
        save(next)
    }
}

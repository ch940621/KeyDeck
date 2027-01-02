import AppKit
import SwiftUI

struct AboutTabView: View {
    @ObservedObject var store: SettingsStore

    private var appIconImage: NSImage {
        if let icns = Bundle.main.image(forResource: "AppIcon") {
            return icns
        }
        return NSApp.applicationIconImage
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 10) {
                    Image(nsImage: appIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 84, height: 84)
                        .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 5)

                    Text("瞬切 KeyDeck")
                        .font(.system(size: 21, weight: .bold, design: .rounded))

                    Text("版本 1.2.0 · 原生 macOS 极速应用与窗口切换器")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 8)

                KDSettingsCard("产品特性") {
                    FeatureBulletRow(
                        icon: "hand.tap.fill",
                        tint: .blue,
                        title: "多维修饰键与独立触发引擎",
                        detail: "支持按住、双击切换、双击并按住（左右键独立区分）、独立组合快捷键及鼠标中键/侧键触发，双通道自愈防失灵。"
                    )
                    KDCardDivider()
                    FeatureBulletRow(
                        icon: "square.stack.3d.up.fill",
                        tint: .cyan,
                        title: "长条 · 圆盘 · 竖条三形态融合",
                        detail: "通透毛玻璃切换条、自适应单/双环轮盘与键盘优先窗口竖条（呼出即搜、↑↓/Tab 切换、⌘1–9 直达、鼠标友好）各自独立启停。"
                    )
                    KDCardDivider()
                    FeatureBulletRow(
                        icon: "pin.circle.fill",
                        tint: .indigo,
                        title: "固定 + 动态混合与场景应用集",
                        detail: "前排固定槽位锁定肌肉记忆，尾随槽位动态追踪运行应用；可为不同工作场景绑定独立触发键。"
                    )
                    KDCardDivider()
                    FeatureBulletRow(
                        icon: "icloud.fill",
                        tint: .teal,
                        title: "iCloud Drive 同步与配置备份",
                        detail: "自动通过 iCloud Drive 跨设备同步全部偏好配置，并支持 JSON 一键导入导出。"
                    )
                }

                KDSettingsCard("本地数据") {
                    KDControlRow(
                        title: "配置文件目录",
                        subtitle: store.supportDirectory.path
                    ) {
                        Button("在访达中显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([store.supportDirectory])
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
    }
}

private struct FeatureBulletRow: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

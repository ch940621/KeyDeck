import SwiftUI

struct GeneralTabView: View {
    @ObservedObject var store: SettingsStore
    let onPreviewOverlay: (SwitcherPresentation) -> Void
    let onMenuBarVisibilityChanged: (Bool) -> Void

    @State private var showResetConfirm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Accessibility Permission
                KDSettingsCard("系统权限") {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill((store.accessibilityGranted ? Color.green : Color.orange).opacity(0.14))
                                .frame(width: 42, height: 42)
                            Image(systemName: store.accessibilityGranted ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(store.accessibilityGranted ? .green : .orange)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(store.accessibilityGranted ? "辅助功能权限已就绪" : "需要辅助功能权限以监听全局快捷键")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text(
                                store.accessibilityGranted
                                    ? (store.isEventTapRunning ? "全局键盘与指针监听正常运行中，随时响应触发按键。" : "权限已授予，正在启动监听服务…")
                                    : "请在「系统设置 → 隐私与安全性 → 辅助功能」中启用「瞬切 KeyDeck」，授权后自动生效。"
                            )
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer()

                        if !store.accessibilityGranted {
                            HStack(spacing: 8) {
                                Button("前往授权") {
                                    store.requestAccessibilityPermission()
                                    AppActivator.openAccessibilitySettings()
                                }
                                .buttonStyle(.borderedProminent)
                                Button("在访达中定位") {
                                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                                }
                                .buttonStyle(.bordered)
                                .help("如列表中已有旧记录导致未生效，请先移除旧条目，再将应用拖入系统设置列表")
                            }
                        } else {
                            Label(store.isEventTapRunning ? "运行中" : "待启动", systemImage: "bolt.circle.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(store.isEventTapRunning ? .green : .orange)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill((store.isEventTapRunning ? Color.green : Color.orange).opacity(0.12))
                                )
                        }
                    }
                    .padding(14)
                }

                // Startup & System Integration
                KDSettingsCard("系统集成") {
                    KDToggleRow(
                        title: "登录时自动启动",
                        subtitle: "登录 macOS 时在后台静默启动",
                        isOn: Binding(
                            get: { store.config.launchAtLogin },
                            set: { store.setLaunchAtLogin($0) }
                        )
                    )
                    KDCardDivider()
                    KDToggleRow(
                        title: "在菜单栏显示图标",
                        subtitle: "通过菜单栏快速切换应用配置、暂停服务或打开偏好设置",
                        isOn: Binding(
                            get: { store.config.showMenuBarIcon },
                            set: { newVal in
                                store.config.showMenuBarIcon = newVal
                                onMenuBarVisibilityChanged(newVal)
                            }
                        )
                    )
                    KDCardDivider()
                    KDToggleRow(
                        title: "操作状态轻提示",
                        subtitle: "执行隐藏、最小化或暂停切换时，在屏幕上方显示简短提示",
                        isOn: $store.config.showToastFeedback
                    )
                }

                // Active Status Overview
                KDSettingsCard("当前状态") {
                    KDControlRow(
                        title: "默认应用配置",
                        subtitle: "按键排布：\(store.activeProfile.shortcutLayout.shortName)"
                    ) {
                        Picker("", selection: $store.config.activeProfileID) {
                            ForEach(store.config.profiles) { profile in
                                Text(profile.name).tag(profile.id)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 170)
                    }
                    KDCardDivider()
                    KDControlRow(
                        title: "切换条",
                        subtitle: store.isBarEnabled
                            ? store.enabledTriggers(for: .bar).map(\.fullDisplayString).joined(separator: "  ·  ")
                            : "未配置触发按键（未启用）"
                    ) {
                        Button("预览切换条") {
                            onPreviewOverlay(.bar)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    KDCardDivider()
                    KDControlRow(
                        title: "环形轮盘",
                        subtitle: store.isRingEnabled
                            ? store.enabledTriggers(for: .ring).map(\.fullDisplayString).joined(separator: "  ·  ")
                            : "未配置触发按键（未启用）"
                    ) {
                        Button("预览轮盘") {
                            onPreviewOverlay(.ring)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                // Maintenance
                KDSettingsCard("重置") {
                    KDControlRow(
                        title: "还原全部默认设置",
                        subtitle: "将触发按键、外观样式与配置列表恢复为初始设置，不影响历史用量统计"
                    ) {
                        Button("还原默认", role: .destructive) {
                            showResetConfirm = true
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
        .confirmationDialog("确定要还原所有设置为默认值吗？", isPresented: $showResetConfirm) {
            Button("还原全部默认设置", role: .destructive) {
                store.resetAllDefaults()
                onMenuBarVisibilityChanged(store.config.showMenuBarIcon)
            }
            Button("取消", role: .cancel) {}
        }
    }
}

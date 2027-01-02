import SwiftUI

struct GeneralTabView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var cloudSync = CloudSyncManager.shared
    let onPreviewOverlay: (SwitcherPresentation) -> Void
    let onMenuBarVisibilityChanged: (Bool) -> Void

    @State private var showResetConfirm = false
    @State private var backupNotice: String? = nil

    private var syncStatusSubtitle: String {
        if !cloudSync.isCloudDriveAvailable {
            return "未检测到 iCloud Drive，请在系统设置登录 Apple ID 并开启 iCloud 云盘"
        }
        if store.config.iCloudSyncEnabled {
            if let ts = cloudSync.lastSyncedAt {
                let fmt = DateFormatter()
                fmt.dateFormat = "HH:mm:ss"
                return "\(cloudSync.statusText) · 最近同步 \(fmt.string(from: ts))"
            }
            return cloudSync.statusText
        }
        return "开启后自动将触发键、外观、静默列表与场景配置同步至 iCloud Drive/KeyDeck"
    }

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
                                    ? (store.isSecureInputActive
                                        ? "系统当前处于安全输入模式（如密码框或终端安全输入），退出后会自动恢复监听。"
                                        : (store.isEventTapRunning ? "全局键盘与指针监听正常运行中，锁屏解锁或休眠唤醒后将自动热恢复。" : "权限已授予，正在启动监听服务…"))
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
                KDSettingsCard("系统集成", onReset: {
                    store.resetGeneralIntegrationDefaults()
                    onMenuBarVisibilityChanged(store.config.showMenuBarIcon)
                }) {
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
                        subtitle: "执行隐藏、最小化、退出或暂停切换时，在屏幕上方显示简短提示",
                        isOn: $store.config.showToastFeedback
                    )
                }

                // iCloud Drive Sync & JSON Backup
                KDSettingsCard("iCloud 同步与配置备份") {
                    KDToggleRow(
                        title: "使用 iCloud Drive 同步偏好配置",
                        subtitle: syncStatusSubtitle,
                        isOn: Binding(
                            get: { store.config.iCloudSyncEnabled },
                            set: { store.setICloudSyncEnabled($0) }
                        ),
                        disabled: !cloudSync.isCloudDriveAvailable
                    )
                    KDCardDivider()
                    KDControlRow(
                        title: "云端同步与本地导入导出",
                        subtitle: backupNotice ?? "支持多台 Mac 间自动同步，或手动导出 JSON 配置文件备份迁移"
                    ) {
                        HStack(spacing: 8) {
                            if store.config.iCloudSyncEnabled {
                                Button("立即同步") {
                                    cloudSync.syncNow(with: store)
                                    backupNotice = cloudSync.statusText
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button("云端目录") {
                                    cloudSync.revealCloudFolderInFinder()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                            Button("导出…") {
                                if let msg = cloudSync.exportConfigWithPanel(store.config) {
                                    backupNotice = msg
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)

                            Button("导入…") {
                                if let imported = cloudSync.importConfigWithPanel() {
                                    var merged = imported
                                    merged.launchAtLogin = store.config.launchAtLogin
                                    store.config = merged
                                    onMenuBarVisibilityChanged(merged.showMenuBarIcon)
                                    backupNotice = "已成功导入配置并生效"
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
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
                    KDCardDivider()
                    KDControlRow(
                        title: "窗口竖条",
                        subtitle: store.paletteTriggerSummary
                    ) {
                        Button("预览竖条") {
                            onPreviewOverlay(.palette)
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

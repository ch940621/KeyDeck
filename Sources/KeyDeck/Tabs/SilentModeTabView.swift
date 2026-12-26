import SwiftUI

struct SilentModeTabView: View {
    @ObservedObject var store: SettingsStore
    @State private var selectedID: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("如果当前前台正在使用的 App 在此列表中，瞬切 KeyDeck 不会在触发时弹出切换条。")
                    .font(.system(size: 13))
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb.fill")
                        .foregroundStyle(.yellow)
                        .font(.system(size: 12))
                    Text("勾选「禁用快捷键」可在该 App 中完全穿透快捷键（适合终端 / 游戏 / 虚拟机）。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            // Table Card
            VStack(spacing: 0) {
                HStack {
                    Text("应用")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("禁用快捷键")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 90, alignment: .center)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.035))

                Divider()

                if store.config.silentModeApps.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "hand.raised.slash")
                            .font(.system(size: 28))
                            .foregroundStyle(.tertiary)
                        Text("暂未添加静默模式应用")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("点击左下角「+」添加应用，或一键导入常用终端。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach($store.config.silentModeApps) { $item in
                                let isSelected = (selectedID == item.id)
                                HStack(spacing: 12) {
                                    Image(nsImage: IconCache.shared.icon(for: item.path))
                                        .resizable()
                                        .frame(width: 28, height: 28)

                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(item.name)
                                            .font(.system(size: 13, weight: .medium))
                                        Text(item.path)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }

                                    Spacer()

                                    Toggle("", isOn: $item.disableShortcuts)
                                        .labelsHidden()
                                        .toggleStyle(.checkbox)
                                        .frame(width: 90, alignment: .center)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    selectedID = item.id
                                }

                                Divider().padding(.leading, 54).opacity(0.55)
                            }
                        }
                    }
                }
            }
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            // Bottom Toolbar
            HStack(spacing: 8) {
                Button {
                    let picked = AppActivator.pickApplications(multiple: true)
                    for app in picked {
                        if !store.config.silentModeApps.contains(where: { $0.path == app.path }) {
                            store.config.silentModeApps.append(
                                SilentModeApp(
                                    name: app.name,
                                    path: app.path,
                                    bundleIdentifier: app.bundleIdentifier,
                                    disableShortcuts: true
                                )
                            )
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 22, height: 18)
                }
                .buttonStyle(.bordered)
                .help("添加应用程序")

                Button {
                    if let sid = selectedID {
                        store.config.silentModeApps.removeAll { $0.id == sid }
                        selectedID = nil
                    }
                } label: {
                    Image(systemName: "minus")
                        .frame(width: 22, height: 18)
                }
                .buttonStyle(.bordered)
                .disabled(selectedID == nil)
                .help("移除所选应用程序")

                Spacer()

                Button("一键添加已安装终端") {
                    addInstalledTerminals()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private func addInstalledTerminals() {
        let candidates: [(String, String, String)] = [
            ("Terminal", "/System/Applications/Utilities/Terminal.app", "com.apple.Terminal"),
            ("iTerm", "/Applications/iTerm.app", "com.googlecode.iterm2"),
            ("Ghostty", "/Applications/Ghostty.app", "com.mitchellh.ghostty"),
            ("WezTerm", "/Applications/WezTerm.app", "com.github.wez.wezterm"),
            ("Warp", "/Applications/Warp.app", "dev.warp.Warp-Stable")
        ]
        for (name, path, bid) in candidates {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            if !store.config.silentModeApps.contains(where: { $0.path == path || $0.bundleIdentifier == bid }) {
                store.config.silentModeApps.append(
                    SilentModeApp(name: name, path: path, bundleIdentifier: bid, disableShortcuts: true)
                )
            }
        }
    }
}

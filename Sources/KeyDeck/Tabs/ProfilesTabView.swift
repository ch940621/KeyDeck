import SwiftUI

struct ProfilesTabView: View {
    @ObservedObject var store: SettingsStore

    private enum DetailSubTab: String, CaseIterable, Identifiable {
        case general = "通用"
        case filter = "过滤"
        var id: String { rawValue }
    }

    @State private var selectedProfileID: UUID? = nil
    @State private var subTab: DetailSubTab = .general
    @State private var selectedExcludedID: String? = nil

    private var effectiveSelectedID: UUID {
        if let id = selectedProfileID, store.config.profiles.contains(where: { $0.id == id }) {
            return id
        }
        return store.config.activeProfileID
    }

    private func bindingForSelectedProfile() -> Binding<AppProfile>? {
        guard let idx = store.config.profiles.firstIndex(where: { $0.id == effectiveSelectedID }) else {
            return nil
        }
        return $store.config.profiles[idx]
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            // Left Profile List Sidebar
            VStack(spacing: 8) {
                VStack(spacing: 0) {
                    Text("配置模式")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.primary.opacity(0.035))

                    Divider()

                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(store.config.profiles) { profile in
                                let isSelected = (profile.id == effectiveSelectedID)
                                let isDefault = (profile.id == store.config.activeProfileID)
                                HStack(spacing: 8) {
                                    Image(systemName: iconForKind(profile.kind))
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                                        .frame(width: 16)
                                    Text(profile.name)
                                        .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                                        .lineLimit(1)
                                    Spacer()
                                    if isDefault {
                                        Text("默认")
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(Color.accentColor)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    selectedProfileID = profile.id
                                }
                            }
                        }
                        .padding(6)
                    }
                }
                .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )

                // Sidebar Bottom Buttons
                HStack(spacing: 6) {
                    Button {
                        let created = store.addCustomProfile()
                        selectedProfileID = created.id
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 20, height: 18)
                    }
                    .buttonStyle(.bordered)
                    .help("新建自定义配置")

                    Button {
                        let idToDelete = effectiveSelectedID
                        store.deleteProfile(idToDelete)
                        selectedProfileID = store.config.activeProfileID
                    } label: {
                        Image(systemName: "minus")
                            .frame(width: 20, height: 18)
                    }
                    .buttonStyle(.bordered)
                    .disabled(store.profile(for: effectiveSelectedID).kind != .custom)
                    .help("删除所选自定义配置")

                    Menu {
                        Button("设为默认激活配置") {
                            store.config.activeProfileID = effectiveSelectedID
                        }
                        Button("复制当前配置为自定义") {
                            let copy = store.duplicateProfile(store.profile(for: effectiveSelectedID))
                            selectedProfileID = copy.id
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 20, height: 18)
                    }
                    .menuStyle(.borderedButton)
                    .frame(width: 36)

                    Spacer()
                }
            }
            .frame(width: 182)

            // Right Detail Area
            if let profileBinding = bindingForSelectedProfile() {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Spacer()
                        Picker("", selection: $subTab) {
                            ForEach(DetailSubTab.allCases) { t in
                                Text(t.rawValue).tag(t)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                        Spacer()
                    }

                    if subTab == .general {
                        ProfileGeneralDetailView(
                            store: store,
                            profile: profileBinding,
                            isDefault: profileBinding.wrappedValue.id == store.config.activeProfileID,
                            onSetDefault: {
                                store.config.activeProfileID = profileBinding.wrappedValue.id
                            }
                        )
                    } else {
                        ProfileFilterDetailView(
                            profile: profileBinding,
                            selectedExcludedID: $selectedExcludedID
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private func iconForKind(_ kind: ProfileKind) -> String {
        switch kind {
        case .dock: return "dock.rectangle"
        case .switcher: return "rectangle.stack"
        case .custom: return "star.square.on.square"
        }
    }
}

private struct ProfileGeneralDetailView: View {
    @ObservedObject var store: SettingsStore
    @Binding var profile: AppProfile
    let isDefault: Bool
    let onSetDefault: () -> Void

    private var keyPreviewBadges: [String] {
        switch profile.shortcutLayout {
        case .classicMixed:
            return ["1", "2", "…", "9", "0", "Q", "W", "…", "P"]
        case .numericSequence:
            return ["1", "2", "…", "9", "10", "11", "…", "19", "20"]
        case .customSequence:
            let chars = Array(KeyCodeMap.sanitizeSequence(profile.shortcutSequence)).prefix(9).map { String($0) }
            return chars
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header & Kind Description
                KDSettingsCard {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            if profile.kind == .custom {
                                TextField("配置名称", text: $profile.name)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(maxWidth: 220)
                            } else {
                                Text(profile.name)
                                    .font(.system(size: 14, weight: .semibold))
                            }
                            Text(descriptionForKind(profile.kind))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !isDefault {
                            Button("设为默认") { onSetDefault() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        } else {
                            Label("当前默认", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.green)
                        }
                    }
                    .padding(14)
                }

                // Shortcut Layout Selection (Classic Mixed vs Pure Numeric 1-9, 10-19, 20...!)
                KDSettingsCard(
                    "快捷键排列方式",
                    footer: profile.shortcutLayout.description
                ) {
                    KDControlRow(title: "编号类型") {
                        Picker("", selection: $profile.shortcutLayout) {
                            ForEach(ShortcutLayoutStyle.allCases) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 245)
                    }

                    if profile.shortcutLayout == .numericSequence {
                        KDCardDivider()
                        KDControlRow(
                            title: "两位数字确认方式",
                            subtitle: store.config.numericDisambiguationMode == .countdown
                                ? "当前倒计时 \(Int(store.config.multiDigitTimeoutMs)) ms，可按空格/松手立即确认单位数"
                                : "输入首位后持续等待，不会超时误切，按空格/松手确认单位数"
                        ) {
                            Picker("", selection: $store.config.numericDisambiguationMode) {
                                ForEach(NumericDisambiguationMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 145)
                        }
                    }

                    if profile.shortcutLayout == .customSequence {
                        KDCardDivider()
                        KDControlRow(title: "自定义按键顺序") {
                            TextField("1234567890QWERTYUIOP", text: $profile.shortcutSequence)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 210)
                        }
                    }

                    KDCardDivider()

                    // Visual Keycap Sequence Preview Strip
                    HStack(spacing: 6) {
                        Text("排布预览")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        ForEach(Array(keyPreviewBadges.enumerated()), id: \.offset) { _, key in
                            if key == "…" {
                                Text("…")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.tertiary)
                            } else {
                                Text(key)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, key.count >= 2 ? 6 : 0)
                                    .frame(minWidth: 20, minHeight: 20)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(Color(nsColor: NSColor(white: 0.18, alpha: 0.9)))
                                    )
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                // Behavior Options
                KDSettingsCard("列表规则") {
                    if profile.kind != .custom {
                        KDToggleRow(
                            title: "将 Finder 作为第一个 App",
                            isOn: $profile.includeFinderFirst
                        )
                        KDCardDivider()
                    }
                    if profile.kind != .switcher {
                        KDToggleRow(
                            title: "仅显示正在运行的应用",
                            subtitle: "隐藏尚未启动的应用图标",
                            isOn: $profile.excludeNotRunning
                        )
                        KDCardDivider()
                    }
                    KDControlRow(
                        title: "最大显示应用数量",
                        subtitle: "推荐 15–20 个，保证单行优雅排布"
                    ) {
                        Stepper("\(profile.maxItems) 个", value: $profile.maxItems, in: 6...30)
                            .frame(width: 110, alignment: .trailing)
                    }
                }

                // Custom Profile App List Editor
                if profile.kind == .custom {
                    KDSettingsCard("自定义应用列表（\(profile.customApps.count) 个）") {
                        if profile.customApps.isEmpty {
                            Text("暂未添加应用，点击下方按钮添加常用 App。")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .padding(14)
                        } else {
                            ForEach(Array(profile.customApps.enumerated()), id: \.element.id) { idx, item in
                                HStack(spacing: 10) {
                                    Image(nsImage: IconCache.shared.icon(for: item.path))
                                        .resizable()
                                        .frame(width: 24, height: 24)
                                    Text(item.name)
                                        .font(.system(size: 12.5, weight: .medium))
                                    Spacer()
                                    TextField("自动", text: Binding(
                                        get: { profile.customApps[idx].customKey ?? "" },
                                        set: { newVal in
                                            let trimmed = newVal.trimmingCharacters(in: .whitespaces).uppercased()
                                            profile.customApps[idx].customKey = trimmed.isEmpty ? nil : String(trimmed.prefix(2))
                                        }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.center)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .frame(width: 48)
                                    .help("自定义该应用专属按键（留空则按序号自动分配）")

                                    Button {
                                        guard idx > 0 else { return }
                                        profile.customApps.swapAt(idx, idx - 1)
                                    } label: {
                                        Image(systemName: "chevron.up")
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(idx == 0)

                                    Button {
                                        guard idx + 1 < profile.customApps.count else { return }
                                        profile.customApps.swapAt(idx, idx + 1)
                                    } label: {
                                        Image(systemName: "chevron.down")
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(idx + 1 >= profile.customApps.count)

                                    Button {
                                        profile.customApps.remove(at: idx)
                                    } label: {
                                        Image(systemName: "trash")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                KDCardDivider()
                            }
                        }

                        HStack {
                            Button {
                                let picked = AppActivator.pickApplications(multiple: true)
                                for app in picked {
                                    if !profile.customApps.contains(where: { $0.path == app.path }) {
                                        profile.customApps.append(app)
                                    }
                                }
                            } label: {
                                Label("添加应用…", systemImage: "plus")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Spacer()
                        }
                        .padding(12)
                    }
                }
            }
        }
    }

    private func descriptionForKind(_ kind: ProfileKind) -> String {
        switch kind {
        case .dock:
            return "与系统程序坞（Dock）中常驻的 App 顺序保持一致。"
        case .switcher:
            return "与系统应用切换器（⌘ + Tab）保持一致，按最近使用顺序动态排列。"
        case .custom:
            return "自由挑选专属应用列表并指定固定顺序或自定义按键。"
        }
    }
}

private struct ProfileFilterDetailView: View {
    @Binding var profile: AppProfile
    @Binding var selectedExcludedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("在此列表中的 App 将在「\(profile.name)」模式中被排除显示。")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                if profile.excludedApps.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 26))
                            .foregroundStyle(.tertiary)
                        Text("暂无被排除的 App")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(profile.excludedApps) { app in
                                let isSel = (selectedExcludedID == app.id)
                                HStack(spacing: 10) {
                                    Image(nsImage: IconCache.shared.icon(for: app.path))
                                        .resizable()
                                        .frame(width: 24, height: 24)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(app.name).font(.system(size: 12.5, weight: .medium))
                                        Text(app.path).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(isSel ? Color.accentColor.opacity(0.12) : Color.clear)
                                .contentShape(Rectangle())
                                .onTapGesture { selectedExcludedID = app.id }
                                Divider().padding(.leading, 46).opacity(0.5)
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

            HStack(spacing: 8) {
                Button {
                    let picked = AppActivator.pickApplications(multiple: true)
                    for app in picked {
                        if !profile.excludedApps.contains(where: { $0.path == app.path }) {
                            profile.excludedApps.append(app)
                        }
                    }
                } label: {
                    Image(systemName: "plus").frame(width: 20, height: 18)
                }
                .buttonStyle(.bordered)

                Button {
                    if let sid = selectedExcludedID {
                        profile.excludedApps.removeAll { $0.id == sid }
                        selectedExcludedID = nil
                    }
                } label: {
                    Image(systemName: "minus").frame(width: 20, height: 18)
                }
                .buttonStyle(.bordered)
                .disabled(selectedExcludedID == nil)

                Spacer()
            }
        }
    }
}

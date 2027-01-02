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
        let targetID = effectiveSelectedID
        guard store.config.profiles.contains(where: { $0.id == targetID }) else {
            return nil
        }
        return Binding(
            get: {
                store.config.profiles.first(where: { $0.id == targetID }) ?? store.activeProfile
            },
            set: { updated in
                if let idx = store.config.profiles.firstIndex(where: { $0.id == targetID }) {
                    store.config.profiles[idx] = updated
                }
            }
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            // Left Profile List Sidebar
            VStack(spacing: 8) {
                VStack(spacing: 0) {
                    Text("配置与场景")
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
                                let boundCount = store.triggersBound(to: profile.id).count
                                HStack(spacing: 8) {
                                    Image(systemName: profile.iconSymbol ?? iconForKind(profile.kind))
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
                                    } else if boundCount > 0 {
                                        Image(systemName: "bolt.fill")
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(.orange)
                                            .help("已绑定 \(boundCount) 个独立触发键")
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

                // Sidebar Bottom Buttons (Includes Scene Templates!)
                HStack(spacing: 6) {
                    Menu {
                        Button("新建空白工作场景") {
                            let created = store.addCustomProfile()
                            selectedProfileID = created.id
                        }
                        Button("从当前运行应用创建场景") {
                            let created = store.addCustomProfile(
                                name: "当前工作场景",
                                kind: .custom,
                                iconSymbol: "sparkles.rectangle.stack",
                                apps: store.runningAppRefs()
                            )
                            selectedProfileID = created.id
                        }
                        Divider()
                        Button("创建「编码工作台」模板") {
                            let created = store.addCustomProfile(
                                name: "编码工作台",
                                kind: .custom,
                                iconSymbol: "chevron.left.forwardslash.chevron.right",
                                apps: detectedCodingApps()
                            )
                            selectedProfileID = created.id
                        }
                        Button("创建「办公沟通」模板") {
                            let created = store.addCustomProfile(
                                name: "办公沟通",
                                kind: .custom,
                                iconSymbol: "briefcase",
                                apps: detectedOfficeApps()
                            )
                            selectedProfileID = created.id
                        }
                        Divider()
                        Button("新建「固定 + 动态」混合配置") {
                            let created = store.addCustomProfile(
                                name: "固定 + 动态（自定义）",
                                kind: .hybrid,
                                iconSymbol: "pin.circle",
                                apps: Array(store.runningAppRefs().prefix(4))
                            )
                            selectedProfileID = created.id
                        }
                    } label: {
                        Image(systemName: "plus")
                            .frame(width: 20, height: 18)
                    }
                    .menuStyle(.borderedButton)
                    .frame(width: 36)
                    .help("新建场景或混合配置")

                    Button {
                        let idToDelete = effectiveSelectedID
                        store.deleteProfile(idToDelete)
                        selectedProfileID = store.config.activeProfileID
                    } label: {
                        Image(systemName: "minus")
                            .frame(width: 20, height: 18)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canDeleteSelectedProfile)
                    .help("删除所选自定义配置")

                    Menu {
                        Button("设为默认激活配置") {
                            store.config.activeProfileID = effectiveSelectedID
                        }
                        Button("复制当前配置为工作场景") {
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
            .frame(width: 186)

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

    private var canDeleteSelectedProfile: Bool {
        let p = store.profile(for: effectiveSelectedID)
        if p.kind == .custom { return true }
        if p.kind == .hybrid {
            return store.config.profiles.filter { $0.kind == .hybrid }.count > 1
        }
        return false
    }

    private func iconForKind(_ kind: ProfileKind) -> String {
        switch kind {
        case .dock: return "dock.rectangle"
        case .switcher: return "rectangle.stack"
        case .hybrid: return "pin.circle"
        case .custom: return "square.grid.2x2"
        }
    }

    private func detectedCodingApps() -> [AppItemRef] {
        let paths = [
            "/Applications/Visual Studio Code.app",
            "/Applications/Cursor.app",
            "/Applications/Xcode.app",
            "/Applications/iTerm.app",
            "/Applications/Ghostty.app",
            "/Applications/WezTerm.app",
            "/System/Applications/Utilities/Terminal.app",
            "/Applications/Google Chrome.app",
            "/Applications/Safari.app"
        ]
        return resolveExistingApps(paths)
    }

    private func detectedOfficeApps() -> [AppItemRef] {
        let paths = [
            "/Applications/WeChat.app",
            "/Applications/Feishu.app",
            "/Applications/Lark.app",
            "/Applications/Slack.app",
            "/System/Applications/Mail.app",
            "/System/Applications/Notes.app",
            "/System/Applications/Calendar.app",
            "/Applications/Notion.app",
            "/Applications/Obsidian.app"
        ]
        return resolveExistingApps(paths)
    }

    private func resolveExistingApps(_ paths: [String]) -> [AppItemRef] {
        paths.compactMap { path in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            let url = URL(fileURLWithPath: path)
            let name = FileManager.default.displayName(atPath: path)
            let clean = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
            return AppItemRef(name: clean, path: path, bundleIdentifier: Bundle(url: url)?.bundleIdentifier)
        }
    }
}

// MARK: - Profile General Detail View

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
            return Array(KeyCodeMap.sanitizeSequence(profile.shortcutSequence)).prefix(9).map { String($0) }
        }
    }

    private var boundTriggers: [TriggerBinding] {
        store.triggersBound(to: profile.id)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header & Kind Description
                KDSettingsCard {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            if profile.kind == .custom || profile.kind == .hybrid {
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

                // Dedicated Scene Trigger Quick-Bind
                KDSettingsCard("独立触发键绑定") {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2.5) {
                            Text(boundTriggers.isEmpty ? "尚未绑定专属触发键" : "已绑定触发键")
                                .font(.system(size: 12.5, weight: .medium))
                            Text(
                                boundTriggers.isEmpty
                                    ? "可为此配置单独绑定按住或双击按键，实现不同工作场景一键呼出"
                                    : boundTriggers.map { "\($0.presentation.displayName)：\($0.fullDisplayString)" }.joined(separator: "  ·  ")
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Menu("绑定按键") {
                            Button("绑定至「切换条」触发键（双击 ⌥）") {
                                store.bindNewTrigger(to: profile.id, presentation: .bar, mode: .doubleTapToggle, modifiers: [.option])
                            }
                            Button("绑定至「环形轮盘」触发键（双击 ⌃）") {
                                store.bindNewTrigger(to: profile.id, presentation: .ring, mode: .doubleTapToggle, modifiers: [.control])
                            }
                            Button("绑定至「窗口竖条」触发键（双击 ⌥）") {
                                store.bindNewTrigger(to: profile.id, presentation: .palette, mode: .doubleTapToggle, modifiers: [.option])
                            }
                        }
                        .menuStyle(.borderedButton)
                        .controlSize(.small)
                        .frame(width: 92)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                // Shortcut Layout Selection
                KDSettingsCard(
                    "快捷键排列方式",
                    footer: profile.shortcutLayout.description,
                    onReset: {
                        store.resetProfileRuleDefaults(id: profile.id)
                    }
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
                                ? String(format: "当前倒计时 %.1fs（可在「高级」调至 0.3s–15s），空格/松手立即确认单位数", store.config.multiDigitTimeoutMs / 1000.0)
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
                    if profile.kind == .dock || profile.kind == .switcher {
                        KDToggleRow(
                            title: "将 Finder 作为第一个应用",
                            isOn: $profile.includeFinderFirst
                        )
                        KDCardDivider()
                    }
                    if profile.kind != .switcher {
                        KDToggleRow(
                            title: "仅显示正在运行的应用",
                            subtitle: profile.kind == .hybrid
                                ? "固定槽位始终保留，仅过滤尾随列表"
                                : "隐藏尚未启动的应用图标",
                            isOn: $profile.excludeNotRunning
                        )
                        KDCardDivider()
                    }
                    KDControlRow(
                        title: "最大显示应用数量",
                        subtitle: "推荐 12–20 个，兼顾单屏展示效率与识别速度"
                    ) {
                        Stepper("\(profile.maxItems) 个", value: $profile.maxItems, in: 6...24)
                            .frame(width: 110, alignment: .trailing)
                    }
                }

                // Pinned Muscle-Memory Slots Editor (for .hybrid)
                if profile.kind == .hybrid {
                    AppRefListEditorCard(
                        title: "固定前排槽位（肌肉记忆 · \(profile.pinnedApps.count) 个）",
                        emptyHint: "添加到这里的应用将永远固定在 1、2、3… 前排位置，后续槽位按最近使用动态补全。",
                        items: $profile.pinnedApps,
                        runningAppsProvider: { store.runningAppRefs() }
                    )
                }

                // Custom Scene App List Editor (for .custom)
                if profile.kind == .custom {
                    AppRefListEditorCard(
                        title: "场景应用列表（\(profile.customApps.count) 个）",
                        emptyHint: "添加属于此工作场景的常用应用，可自定义顺序与专属快捷键。",
                        items: $profile.customApps,
                        runningAppsProvider: { store.runningAppRefs() }
                    )
                }
            }
        }
    }

    private func descriptionForKind(_ kind: ProfileKind) -> String {
        switch kind {
        case .dock:
            return "与系统程序坞中常驻的应用顺序保持一致。"
        case .switcher:
            return "按最近使用顺序动态排列当前正在运行的应用。"
        case .hybrid:
            return "前排槽位永久固定为核心应用，其余位置由最近运行的动态应用自动填充。"
        case .custom:
            return "面向特定工作流的应用集合，可单独绑定独立触发键一键切换。"
        }
    }
}

// MARK: - Reusable Ordered App List Editor (Used by Hybrid Pinned Slots & Custom Scene Sets)

private struct AppRefListEditorCard: View {
    let title: String
    let emptyHint: String
    @Binding var items: [AppItemRef]
    let runningAppsProvider: () -> [AppItemRef]

    var body: some View {
        KDSettingsCard(title) {
            if items.isEmpty {
                Text(emptyHint)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(14)
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    let itemID = item.id
                    HStack(spacing: 10) {
                        Text("\(idx + 1)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, alignment: .trailing)

                        Image(nsImage: IconCache.shared.icon(for: item.path))
                            .resizable()
                            .frame(width: 24, height: 24)
                        Text(item.name)
                            .font(.system(size: 12.5, weight: .medium))
                        Spacer()
                        TextField("自动", text: Binding(
                            get: {
                                items.first(where: { $0.id == itemID })?.customKey ?? ""
                            },
                            set: { newVal in
                                guard let i = items.firstIndex(where: { $0.id == itemID }) else { return }
                                let trimmed = newVal.trimmingCharacters(in: .whitespaces).uppercased()
                                items[i].customKey = trimmed.isEmpty ? nil : String(trimmed.prefix(2))
                            }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(width: 48)
                        .help("自定义该应用专属按键（留空按序号自动分配）")

                        Button {
                            guard let i = items.firstIndex(where: { $0.id == itemID }), i > 0 else { return }
                            items.swapAt(i, i - 1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .buttonStyle(.plain)
                        .disabled(idx == 0)

                        Button {
                            guard let i = items.firstIndex(where: { $0.id == itemID }), i + 1 < items.count else { return }
                            items.swapAt(i, i + 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .buttonStyle(.plain)
                        .disabled(idx + 1 >= items.count)

                        Button {
                            items.removeAll { $0.id == itemID }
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

            HStack(spacing: 8) {
                Button {
                    let picked = AppActivator.pickApplications(multiple: true)
                    for app in picked {
                        if !items.contains(where: { $0.path == app.path }) {
                            items.append(app)
                        }
                    }
                } label: {
                    Label("选择应用…", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Menu("从运行中添加") {
                    let running = runningAppsProvider()
                    ForEach(running) { app in
                        Button(app.name) {
                            if !items.contains(where: { $0.path == app.path }) {
                                items.append(app)
                            }
                        }
                    }
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .frame(width: 112)

                Spacer()
            }
            .padding(12)
        }
    }
}

// MARK: - Profile Filter Detail View

private struct ProfileFilterDetailView: View {
    @Binding var profile: AppProfile
    @Binding var selectedExcludedID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("在此列表中的应用将在「\(profile.name)」模式中被排除显示。")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                if profile.excludedApps.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 26))
                            .foregroundStyle(.tertiary)
                        Text("暂无被排除的应用")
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

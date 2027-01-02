import SwiftUI

// Isolated live tester pill so key status updates never trigger full settings redraws
private struct LiveTriggerTesterRow: View {
    @ObservedObject var feedback = TapTestFeedbackState.shared

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: feedback.isSuccess ? "checkmark.circle.fill" : "waveform.path.ecg")
                .font(.system(size: 13.5))
                .foregroundStyle(feedback.isSuccess ? Color.green : Color.accentColor)
            Text(feedback.message)
                .font(.system(size: 12))
                .foregroundStyle(feedback.isSuccess ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(feedback.isSuccess ? Color.green.opacity(0.09) : Color.primary.opacity(0.04))
        )
    }
}

struct AdvancedTabView: View {
    @ObservedObject var store: SettingsStore

    private var delayText: String {
        let v = store.config.showDelaySeconds
        return v > 2.0 ? "从不" : String(format: "%.1fs", v)
    }

    private var autoHideText: String {
        let v = store.config.autoHideSeconds
        return v <= 0.05 ? "从不" : String(format: "%.1fs", v)
    }

    private var multiDigitText: String {
        let sec = store.config.multiDigitTimeoutMs / 1000.0
        if sec >= 10.0 {
            return String(format: "%.0fs", sec)
        }
        return String(format: "%.1fs", sec)
    }

    private func triggerIDs(for presentation: SwitcherPresentation) -> [UUID] {
        store.config.extraTriggers
            .filter { $0.presentation == presentation }
            .map(\.id)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 1. Linear App Bar Triggers
                TriggerPresentationCard(
                    title: "切换条触发按键",
                    presentation: .bar,
                    isActive: store.isBarEnabled,
                    emptyHint: "未配置触发按键，切换条当前处于关闭状态。点击下方按钮添加后即刻启用。",
                    footer: "配置任意按住或双击按键以启用切换条；单键支持独立区分左键与右键（例如左 ⌘ 唤出切换条）。",
                    includePrimary: store.config.primaryTrigger.presentation == .bar,
                    primaryBinding: $store.config.primaryTrigger,
                    extraIDs: triggerIDs(for: .bar),
                    extraTriggers: $store.config.extraTriggers,
                    profiles: store.config.profiles,
                    onReset: {
                        store.resetTriggersDefaults(for: .bar)
                    },
                    onAdd: {
                        store.config.extraTriggers.append(
                            TriggerBinding(
                                mode: .doubleTapToggle,
                                modifiers: [.option],
                                side: .leftOnly,
                                presentation: .bar,
                                targetProfileID: nil,
                                isEnabled: true,
                                isPrimary: false
                            )
                        )
                    }
                )

                // 2. Radial Ring Triggers (Feature enabled iff at least one trigger is configured & enabled!)
                TriggerPresentationCard(
                    title: "环形轮盘触发按键",
                    presentation: .ring,
                    isActive: store.isRingEnabled,
                    emptyHint: "未配置触发按键，环形轮盘当前未启用。添加一个按键（如按住右 ⌘）即可启用。",
                    footer: "环形轮盘由独立触发按键管理：未配置或全部关闭时该功能自动停用；启用后按住可向任意扇区轻滑松手直达。",
                    includePrimary: store.config.primaryTrigger.presentation == .ring,
                    primaryBinding: $store.config.primaryTrigger,
                    extraIDs: triggerIDs(for: .ring),
                    extraTriggers: $store.config.extraTriggers,
                    profiles: store.config.profiles,
                    onReset: {
                        store.resetTriggersDefaults(for: .ring)
                    },
                    onAdd: {
                        store.config.extraTriggers.append(
                            TriggerBinding(
                                mode: .hold,
                                modifiers: [.command],
                                side: .rightOnly,
                                presentation: .ring,
                                targetProfileID: nil,
                                isEnabled: true,
                                isPrimary: false
                            )
                        )
                    }
                )

                // 2.5 Vertical Window Palette Triggers (Independent Combo Hotkey + Mouse Button + Optional Modifier Triggers!)
                PaletteTriggerCard(
                    store: store,
                    extraIDs: triggerIDs(for: .palette),
                    extraTriggers: $store.config.extraTriggers
                )

                // Conflict Warning + Live Trigger Feedback
                VStack(alignment: .leading, spacing: 8) {
                    if store.hasTriggerConflict {
                        Label("检测到重复的触发按键组合，请调整按键、左右侧或触发方式以避免冲突。", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 4)
                    }
                    LiveTriggerTesterRow()
                }

                // 3. Display Screen & Timing
                KDSettingsCard("显示与响应时机", onReset: {
                    store.resetTimingDefaults()
                }) {
                    KDControlRow(title: "显示屏幕") {
                        Picker("", selection: $store.config.displayScreen) {
                            ForEach(DisplayScreenOption.allCases) { opt in
                                Text(opt.displayName).tag(opt)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 220)
                    }
                    KDCardDivider()
                    KDSliderRow(
                        title: "按住延迟显示",
                        valueText: delayText,
                        value: $store.config.showDelaySeconds,
                        range: 0.0...2.2,
                        step: 0.1
                    )
                    KDCardDivider()
                    KDSliderRow(
                        title: "自动隐藏时长",
                        valueText: autoHideText,
                        value: $store.config.autoHideSeconds,
                        range: 0.0...4.0,
                        step: 0.5
                    )
                    KDCardDivider()
                    KDSliderRow(
                        title: "双击识别间隔",
                        valueText: "\(Int(store.config.doubleTapIntervalMs)) ms",
                        value: $store.config.doubleTapIntervalMs,
                        range: 180...550,
                        step: 20
                    )
                    KDCardDivider()
                    KDControlRow(
                        title: "两位数字确认方式",
                        subtitle: store.config.numericDisambiguationMode.description
                    ) {
                        Picker("", selection: $store.config.numericDisambiguationMode) {
                            ForEach(NumericDisambiguationMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 150)
                    }
                    if store.config.numericDisambiguationMode == .countdown {
                        KDCardDivider()
                        VStack(spacing: 4) {
                            KDSliderRow(
                                title: "两位数字倒计时",
                                valueText: multiDigitText,
                                value: $store.config.multiDigitTimeoutMs,
                                range: 300...15000,
                                step: 100
                            )
                            HStack(spacing: 6) {
                                Text("快捷预设")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                ForEach([600.0, 1000.0, 3000.0, 5000.0, 10000.0, 15000.0], id: \.self) { ms in
                                    let isSelected = abs(store.config.multiDigitTimeoutMs - ms) < 50
                                    let label = ms < 1000 ? String(format: "%.1fs", ms / 1000) : String(format: "%.0fs", ms / 1000)
                                    Button(label) {
                                        store.config.multiDigitTimeoutMs = ms
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .tint(isSelected ? .accentColor : nil)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.bottom, 10)
                        }
                    }
                }

                // 4. Activation Policy
                KDSettingsCard(
                    "激活与切换策略",
                    footer: store.config.frontmostAction.explanation,
                    onReset: {
                        store.resetActivationDefaults()
                    }
                ) {
                    KDControlRow(
                        title: "目标应用已在前台时",
                        subtitle: "未在前台或已最小化的应用将自动展开并置顶唤醒"
                    ) {
                        Picker("", selection: $store.config.frontmostAction) {
                            ForEach(FrontmostAppAction.allCases) { action in
                                Text(action.displayName).tag(action)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 185)
                    }
                    KDCardDivider()
                    KDToggleRow(
                        title: "切换条悬停松手切换",
                        subtitle: "按住唤出切换条时，光标悬停在图标上并松开修饰键立即切换",
                        isOn: $store.config.switchHoveredOnRelease
                    )
                    KDCardDivider()
                    KDToggleRow(
                        title: "键盘方向键与回车选择",
                        subtitle: "界面显示期间支持 ← / → / Tab 移动高亮，按 Return 或空格确认",
                        isOn: $store.config.allowArrowKeyNavigation
                    )
                    KDCardDivider()
                    KDToggleRow(
                        title: "双击主触发键暂停 / 恢复服务",
                        subtitle: "仅在主触发键为按住模式时开启，便于临时屏蔽全局监听",
                        isOn: $store.config.doubleTapPrimaryTogglesPause
                    )
                }

                // 5. Multi-Window Expansion & Optional Quick Window Actions
                KDSettingsCard(
                    "多窗口展开与快捷动作",
                    footer: "开启快捷动作后，当指针悬停或键盘选中某个应用时，可按 ⇧Q 退出、⇧H 隐藏、⇧M 最小化（若 Q/H/M 未被占用为应用序号，也可单键直接触发）。",
                    onReset: {
                        store.resetMultiWindowAndActionsDefaults()
                    }
                ) {
                    KDToggleRow(
                        title: "同应用多窗口二级展开",
                        subtitle: "在包含多个窗口的应用上短暂停留或按 ↓ 键，展开该应用全部窗口（含已最小化窗口）并一键直达",
                        isOn: $store.config.enableMultiWindowExpand
                    )
                    if store.config.enableMultiWindowExpand {
                        KDCardDivider()
                        KDSliderRow(
                            title: "悬停展开延迟",
                            valueText: "\(Int(store.config.multiWindowHoverDelayMs)) ms",
                            value: $store.config.multiWindowHoverDelayMs,
                            range: 150...800,
                            step: 50
                        )
                    }
                    KDCardDivider()
                    KDToggleRow(
                        title: "启用快捷窗口动作（退出 / 隐藏 / 最小化）",
                        subtitle: "在切换条或环形轮盘中直接对选中应用执行退出、隐藏或最小化操作",
                        isOn: $store.config.enableQuickActions
                    )
                    KDCardDivider()
                    KDToggleRow(
                        title: "启用环形轮盘外甩退出应用",
                        subtitle: "按住唤出轮盘并指向某个应用后，继续将光标大幅滑出外缘并松手以退出该应用",
                        isOn: $store.config.enableRingFlingToQuit
                    )
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
    }
}

// MARK: - Trigger Group Card for a Specific Presentation (Bar or Ring)

private struct TriggerPresentationCard: View {
    let title: String
    let presentation: SwitcherPresentation
    let isActive: Bool
    let emptyHint: String
    let footer: String
    let includePrimary: Bool
    @Binding var primaryBinding: TriggerBinding
    let extraIDs: [UUID]
    @Binding var extraTriggers: [TriggerBinding]
    let profiles: [AppProfile]
    let onReset: () -> Void
    let onAdd: () -> Void

    private var hasAnyRow: Bool {
        includePrimary || !extraIDs.isEmpty
    }

    private func safeTriggerBinding(id: UUID) -> Binding<TriggerBinding> {
        Binding(
            get: {
                extraTriggers.first(where: { $0.id == id })
                    ?? TriggerBinding(id: id, mode: .doubleTapToggle, modifiers: [.command], presentation: presentation)
            },
            set: { updated in
                if let idx = extraTriggers.firstIndex(where: { $0.id == id }) {
                    extraTriggers[idx] = updated
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: presentation.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(isActive ? "已启用" : "未启用")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isActive ? Color.green : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(isActive ? Color.green.opacity(0.12) : Color.primary.opacity(0.06))
                    )
                Button(action: onReset) {
                    Label("恢复默认", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("恢复此形态的默认触发按键")
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                if !hasAnyRow {
                    Text(emptyHint)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    KDCardDivider()
                } else {
                    if includePrimary {
                        TriggerRowEditor(
                            binding: $primaryBinding,
                            profiles: profiles,
                            canDelete: false,
                            onDelete: {}
                        )
                        KDCardDivider()
                    }
                    ForEach(extraIDs, id: \.self) { triggerID in
                        TriggerRowEditor(
                            binding: safeTriggerBinding(id: triggerID),
                            profiles: profiles,
                            canDelete: true,
                            onDelete: {
                                extraTriggers.removeAll { $0.id == triggerID }
                            }
                        )
                        KDCardDivider()
                    }
                }

                HStack {
                    Button(action: onAdd) {
                        Label("添加\(presentation.displayName)按键", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            Text(footer)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct TriggerRowEditor: View {
    @Binding var binding: TriggerBinding
    let profiles: [AppProfile]
    let canDelete: Bool
    let onDelete: () -> Void

    private var presetBinding: Binding<String> {
        Binding(
            get: { ModifierPreset.match(families: binding.modifiers)?.id ?? "cmd" },
            set: { presetID in
                if let preset = ModifierPreset.all.first(where: { $0.id == presetID }) {
                    binding.modifiers = preset.families
                    if preset.families.count > 1 {
                        binding.side = .any
                    }
                }
            }
        )
    }

    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: $binding.isEnabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)

            Picker("", selection: $binding.mode) {
                ForEach(TriggerMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .labelsHidden()
            .frame(width: 98)

            Picker("", selection: presetBinding) {
                ForEach(ModifierPreset.all) { preset in
                    Text(preset.label).tag(preset.id)
                }
            }
            .labelsHidden()
            .frame(width: 128)

            if binding.modifiers.count == 1 {
                Picker("", selection: $binding.side) {
                    ForEach(ModifierSide.allCases) { side in
                        Text(side.displayName).tag(side)
                    }
                }
                .labelsHidden()
                .frame(width: 78)
            } else {
                Spacer().frame(width: 78)
            }

            Picker("", selection: $binding.targetProfileID) {
                Text("默认配置").tag(UUID?.none)
                ForEach(profiles) { p in
                    Text(p.name).tag(UUID?.some(p.id))
                }
            }
            .labelsHidden()
            .frame(width: 108)

            Spacer()

            if canDelete {
                Button(action: onDelete) {
                    Image(systemName: "minus.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("移除此按键")
            } else {
                Text("主")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

// MARK: - Dedicated Trigger Card for Vertical Window Palette (Combo Hotkey + Mouse Button + Modifier Triggers)

private struct PaletteTriggerCard: View {
    @ObservedObject var store: SettingsStore
    let extraIDs: [UUID]
    @Binding var extraTriggers: [TriggerBinding]

    private var hotkeyPresetBinding: Binding<String> {
        Binding(
            get: {
                PaletteHotkeyPreset.match(
                    modifiers: store.config.paletteHotkey.modifiers,
                    keyCode: store.config.paletteHotkey.keyCode
                )?.id ?? "opt_space"
            },
            set: { presetID in
                if let preset = PaletteHotkeyPreset.all.first(where: { $0.id == presetID }) {
                    store.config.paletteHotkey.modifiers = preset.modifiers
                    store.config.paletteHotkey.keyCode = preset.keyCode
                }
            }
        )
    }

    private func safeTriggerBinding(id: UUID) -> Binding<TriggerBinding> {
        Binding(
            get: {
                extraTriggers.first(where: { $0.id == id })
                    ?? TriggerBinding(id: id, mode: .doubleTapToggle, modifiers: [.option], presentation: .palette)
            },
            set: { updated in
                if let idx = extraTriggers.firstIndex(where: { $0.id == id }) {
                    extraTriggers[idx] = updated
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: SwitcherPresentation.palette.symbolName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(store.isPaletteEnabled ? Color.accentColor : .secondary)
                Text("窗口竖条触发方式（键盘优先 · 鼠标友好）")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(store.isPaletteEnabled ? "已启用" : "未启用")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(store.isPaletteEnabled ? Color.green : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(store.isPaletteEnabled ? Color.green.opacity(0.12) : Color.primary.opacity(0.06))
                    )
                Button {
                    store.resetPaletteTriggersDefaults()
                } label: {
                    Label("恢复默认", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("恢复窗口竖条默认触发设置")
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                // 1. Standard Combo Hotkey (Independent of modifier-hold / double-tap!)
                HStack(spacing: 10) {
                    Toggle("", isOn: $store.config.paletteHotkey.isEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("独立组合快捷键")
                            .font(.system(size: 13))
                        Text("弹出后默认聚焦搜索框，直接打字定位或按 ↑↓ / Tab 切换")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Picker("", selection: hotkeyPresetBinding) {
                        ForEach(PaletteHotkeyPreset.all) { preset in
                            Text(preset.label).tag(preset.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 148)
                    .disabled(!store.config.paletteHotkey.isEnabled)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                KDCardDivider()

                // 2. Non-Keyboard Mouse Button Trigger
                KDControlRow(
                    title: "鼠标按键触发（免键盘）",
                    subtitle: "不按快捷键也可单手呼出窗口竖条，点击或滚动即切"
                ) {
                    Picker("", selection: $store.config.paletteMouseTrigger) {
                        ForEach(PaletteMouseTrigger.allCases) { opt in
                            Text(opt.displayName).tag(opt)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                }

                KDCardDivider()

                // 3. Target Profile for Palette Hotkey / Mouse
                KDControlRow(title: "数据来源配置") {
                    Picker("", selection: $store.config.paletteTargetProfileID) {
                        Text("跟随默认配置").tag(UUID?.none)
                        ForEach(store.config.profiles) { p in
                            Text(p.name).tag(UUID?.some(p.id))
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                // 4. Optional Additional Modifier Triggers (e.g. Double-Tap ⌥)
                ForEach(extraIDs, id: \.self) { triggerID in
                    KDCardDivider()
                    TriggerRowEditor(
                        binding: safeTriggerBinding(id: triggerID),
                        profiles: store.config.profiles,
                        canDelete: true,
                        onDelete: {
                            extraTriggers.removeAll { $0.id == triggerID }
                        }
                    )
                }

                KDCardDivider()

                HStack {
                    Button {
                        extraTriggers.append(
                            TriggerBinding(
                                mode: .doubleTapToggle,
                                modifiers: [.option],
                                side: .any,
                                presentation: .palette,
                                targetProfileID: nil,
                                isEnabled: true,
                                isPrimary: false
                            )
                        )
                    } label: {
                        Label("添加修饰键触发（按住 / 双击）", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            Text("窗口竖条同时支持独立组合快捷键、鼠标中键/侧键与修饰键双击三种触发通道；弹出即自动聚焦搜索框，回车或单击即可直达任意窗口。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

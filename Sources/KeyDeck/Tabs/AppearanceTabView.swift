import SwiftUI

struct AppearanceTabView: View {
    @ObservedObject var store: SettingsStore
    let onPreviewOverlay: (SwitcherPresentation) -> Void

    private enum SubTab: String, CaseIterable, Identifiable {
        case indicator = "指示器"
        case bar = "切换条"
        case ring = "环形轮盘"
        case palette = "窗口竖条"
        var id: String { rawValue }
    }

    @State private var selectedSubTab: SubTab = .bar
    @State private var ringPreviewCount: Int = 8

    private var sampleCatalog: [(String, String, String)] {
        let base: [(String, String, String)] = [
            ("Finder", "/System/Library/CoreServices/Finder.app", "com.apple.finder"),
            ("Safari", "/Applications/Safari.app", "com.apple.Safari"),
            ("Notes", "/System/Applications/Notes.app", "com.apple.Notes"),
            ("Terminal", "/System/Applications/Utilities/Terminal.app", "com.apple.Terminal"),
            ("System Settings", "/System/Applications/System Settings.app", "com.apple.systempreferences"),
            ("App Store", "/System/Applications/App Store.app", "com.apple.AppStore"),
            ("Mail", "/System/Applications/Mail.app", "com.apple.mail"),
            ("Calendar", "/System/Applications/Calendar.app", "com.apple.iCal"),
            ("Messages", "/System/Applications/Messages.app", "com.apple.MobileSMS"),
            ("Music", "/System/Applications/Music.app", "com.apple.Music"),
            ("Photos", "/System/Applications/Photos.app", "com.apple.Photos"),
            ("Maps", "/System/Applications/Maps.app", "com.apple.Maps"),
            ("Reminders", "/System/Applications/Reminders.app", "com.apple.reminders"),
            ("Calculator", "/System/Applications/Calculator.app", "com.apple.calculator"),
            ("Preview", "/System/Applications/Preview.app", "com.apple.Preview"),
            ("Weather", "/System/Applications/Weather.app", "com.apple.weather"),
            ("Clock", "/System/Applications/Clock.app", "com.apple.clock"),
            ("Books", "/System/Applications/Books.app", "com.apple.iBooksX")
        ]
        return base.map { item in
            let resolvedPath = FileManager.default.fileExists(atPath: item.1)
                ? item.1
                : "/System/Library/CoreServices/Finder.app"
            return (item.0, resolvedPath, item.2)
        }
    }

    private func makePreviewEntries(count: Int) -> [ResolvedAppEntry] {
        let isNumeric = (store.activeProfile.shortcutLayout == .numericSequence)
        let classicKeys = Array(KeyCodeMap.defaultSequence).map { String($0) }
        let items = sampleCatalog
        return (0..<count).map { idx in
            let item = items[idx % items.count]
            let key: String
            if isNumeric {
                key = "\(idx + 1)"
            } else {
                key = idx < classicKeys.count ? classicKeys[idx] : ""
            }
            return ResolvedAppEntry(
                id: "preview_\(idx)",
                name: item.0,
                path: item.1,
                bundleIdentifier: item.2,
                shortcutKey: key,
                isRunning: true,
                isFrontmost: idx == 1
            )
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // Live Interactive Preview Stage
                VStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.16, green: 0.30, blue: 0.56),
                                        Color(red: 0.32, green: 0.24, blue: 0.52),
                                        Color(red: 0.18, green: 0.44, blue: 0.58)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(
                                ZStack {
                                    Circle()
                                        .fill(Color(red: 0.38, green: 0.72, blue: 1.0).opacity(0.45))
                                        .frame(width: 190, height: 190)
                                        .blur(radius: 42)
                                        .offset(x: -160, y: -30)
                                    Circle()
                                        .fill(Color(red: 0.94, green: 0.48, blue: 0.68).opacity(0.35))
                                        .frame(width: 180, height: 180)
                                        .blur(radius: 44)
                                        .offset(x: 150, y: 26)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            )
                            .frame(height: selectedSubTab == .ring ? 248 : (selectedSubTab == .palette ? 228 : 126))

                        if selectedSubTab == .ring {
                            LiveRingPreview(
                                entries: makePreviewEntries(count: ringPreviewCount),
                                appearance: store.config.appearance
                            )
                        } else if selectedSubTab == .palette {
                            LivePalettePreview(
                                entries: makePreviewEntries(count: 4),
                                appearance: store.config.appearance
                            )
                        } else {
                            LiveAppearanceBarPreview(
                                entries: makePreviewEntries(count: 6),
                                appearance: store.config.appearance
                            )
                        }
                    }
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    )

                    HStack {
                        if selectedSubTab == .ring {
                            HStack(spacing: 6) {
                                Text("模拟数量")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                Picker("", selection: $ringPreviewCount) {
                                    Text("4 个").tag(4)
                                    Text("8 个").tag(8)
                                    Text("12 个").tag(12)
                                    Text("18 个（双环）").tag(18)
                                }
                                .labelsHidden()
                                .pickerStyle(.segmented)
                                .controlSize(.small)
                                .frame(width: 245)
                            }
                        } else {
                            Label("实时预览当前毛玻璃材质、间距与角标比例", systemImage: "sparkles")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            let target: SwitcherPresentation = {
                                switch selectedSubTab {
                                case .ring: return .ring
                                case .palette: return .palette
                                default: return .bar
                                }
                            }()
                            onPreviewOverlay(target)
                        } label: {
                            Label(
                                selectedSubTab == .ring
                                    ? "在屏幕上预览轮盘"
                                    : (selectedSubTab == .palette ? "在屏幕上预览竖条" : "在屏幕上预览切换条"),
                                systemImage: "eye"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                // Segmented Sub-Tab Switcher
                HStack {
                    Spacer()
                    Picker("", selection: $selectedSubTab) {
                        ForEach(SubTab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 340)
                    Spacer()
                }

                switch selectedSubTab {
                case .indicator:
                    KDSettingsCard("角标指示器", onReset: {
                        store.resetIndicatorAppearanceDefaults()
                    }) {
                        KDSliderRow(
                            title: "角标大小",
                            valueText: "\(Int(store.config.appearance.badgeSize)) pt",
                            value: $store.config.appearance.badgeSize,
                            range: 16...32,
                            step: 1
                        )
                        KDCardDivider()
                        KDSliderRow(
                            title: "水平位置",
                            valueText: "\(Int(store.config.appearance.badgeHorizontalOffset * 100))%",
                            value: $store.config.appearance.badgeHorizontalOffset,
                            range: 0.05...0.95
                        )
                        KDCardDivider()
                        KDSliderRow(
                            title: "垂直位置",
                            valueText: "\(Int(store.config.appearance.badgeVerticalOffset * 100))%",
                            value: $store.config.appearance.badgeVerticalOffset,
                            range: 0.05...0.95
                        )
                        KDCardDivider()
                        KDSliderRow(
                            title: "边框粗细",
                            valueText: String(format: "%.1f pt", store.config.appearance.badgeBorderWidth),
                            value: $store.config.appearance.badgeBorderWidth,
                            range: 0.0...3.0,
                            step: 0.1
                        )
                        KDCardDivider()
                        KDSliderRow(
                            title: "透明度",
                            valueText: "\(Int(store.config.appearance.badgeOpacity * 100))%",
                            value: $store.config.appearance.badgeOpacity,
                            range: 0.35...1.0
                        )
                    }

                case .bar:
                    KDSettingsCard("材质与布局", onReset: {
                        store.resetBarAppearanceDefaults()
                    }) {
                        KDControlRow(title: "玻璃风格") {
                            Picker("", selection: $store.config.appearance.barTheme) {
                                ForEach(AppBarTheme.allCases) { theme in
                                    Text(theme.displayName).tag(theme)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)
                        }
                        KDCardDivider()
                        KDControlRow(title: "屏幕位置") {
                            Picker("", selection: $store.config.appearance.barPosition) {
                                ForEach(AppBarPosition.allCases) { pos in
                                    Text(pos.displayName).tag(pos)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 190)
                        }
                        KDCardDivider()
                        KDSliderRow(
                            title: "图标大小",
                            valueText: "\(Int(store.config.appearance.iconSize)) pt",
                            value: $store.config.appearance.iconSize,
                            range: 44...84,
                            step: 2
                        )
                        KDCardDivider()
                        KDSliderRow(
                            title: "图标间距",
                            valueText: "\(Int(store.config.appearance.iconSpacing)) pt",
                            value: $store.config.appearance.iconSpacing,
                            range: 6...24,
                            step: 1
                        )
                        KDCardDivider()
                        KDSliderRow(
                            title: "玻璃通透度",
                            valueText: "\(Int(store.config.appearance.barOpacity * 100))%",
                            value: $store.config.appearance.barOpacity,
                            range: 0.65...1.0
                        )
                    }

                    KDSettingsCard("视觉与动效") {
                        KDToggleRow(
                            title: "前台应用高亮描边",
                            subtitle: "在当前活跃应用图标边缘呈现柔和流光，快速识别当前窗口",
                            isOn: $store.config.appearance.showFrontmostGlow
                        )
                        KDCardDivider()
                        KDToggleRow(
                            title: "悬停显示应用名称",
                            subtitle: "鼠标悬停或键盘选中图标时，在切换条下方浮现应用名称胶囊",
                            isOn: $store.config.appearance.showHoverAppName
                        )
                        KDCardDivider()
                        KDToggleRow(
                            title: "弹簧过渡动效",
                            subtitle: "呼出、收起与选中高亮使用原生级微弹簧动画曲线",
                            isOn: $store.config.appearance.enableSpringAnimation
                        )
                    }

                case .ring:
                    KDSettingsCard(
                        "环形轮盘布局与交互",
                        footer: "轮盘根据应用数量自动优化排布：1–12 个应用采用自适应单环，13 个以上自动切换为内 8 + 外环错位双环，无需翻页即可一眼直达。",
                        onReset: {
                            store.resetRingAppearanceDefaults()
                        }
                    ) {
                        KDControlRow(title: "呼出位置") {
                            Picker("", selection: $store.config.appearance.ringAnchor) {
                                ForEach(RingAnchorMode.allCases) { anchor in
                                    Text(anchor.displayName).tag(anchor)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 210)
                        }
                        KDCardDivider()
                        KDSliderRow(
                            title: "轮盘尺寸",
                            valueText: "\(Int(store.config.appearance.ringScale * 100))%",
                            value: $store.config.appearance.ringScale,
                            range: 0.70...1.50,
                            step: 0.05
                        )
                        KDCardDivider()
                        KDControlRow(
                            title: "单环容量上限",
                            subtitle: "应用数量超出上限时自动切换为内 8 + 外环双层排布"
                        ) {
                            Picker("", selection: $store.config.appearance.ringSingleMaxCount) {
                                Text("8 个").tag(8)
                                Text("10 个").tag(10)
                                Text("12 个").tag(12)
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 175)
                        }
                        KDCardDivider()
                        KDToggleRow(
                            title: "松开触发键切换指向应用",
                            subtitle: "按住呼出轮盘后将光标滑向目标扇区并松手立即切换；留在中心圆内松手则取消",
                            isOn: $store.config.appearance.ringSelectOnRelease
                        )
                        KDCardDivider()
                        KDToggleRow(
                            title: "在轮盘图标上显示快捷键角标",
                            subtitle: "轮盘呼出期间同样支持直接按数字或字母瞬切目标应用",
                            isOn: $store.config.appearance.ringShowShortcutBadges
                        )
                    }

                case .palette:
                    KDSettingsCard(
                        "窗口竖条布局与显示",
                        footer: "窗口竖条采用键盘优先、鼠标友好的交互：弹出即自动聚焦搜索框，支持模糊匹配窗口标题与应用名，↑↓/Tab 快速切换，⌘1–9 直达，单击任意行同样立即切换。",
                        onReset: {
                            store.resetPaletteAppearanceDefaults()
                        }
                    ) {
                        KDSliderRow(
                            title: "竖条宽度",
                            valueText: "\(Int(store.config.appearance.paletteWidth)) pt",
                            value: $store.config.appearance.paletteWidth,
                            range: 440...740,
                            step: 20
                        )
                        KDCardDivider()
                        KDControlRow(
                            title: "最多同时显示行数",
                            subtitle: "超出后自动支持平滑滚动与键盘跟随定位"
                        ) {
                            Stepper("\(store.config.appearance.paletteMaxVisibleRows) 行", value: $store.config.appearance.paletteMaxVisibleRows, in: 5...14)
                                .frame(width: 110, alignment: .trailing)
                        }
                        KDCardDivider()
                        KDToggleRow(
                            title: "展开显示每个应用的独立窗口",
                            subtitle: "将浏览器、编辑器、访达等的多个窗口与已最小化窗口拆分为独立可搜索行",
                            isOn: $store.config.appearance.paletteShowIndividualWindows
                        )
                        KDCardDivider()
                        KDToggleRow(
                            title: "显示 ⌘1–⌘9 快捷直达提示",
                            subtitle: "在竖条前 9 行右侧标注快捷键，搜索期间也可一键直达",
                            isOn: $store.config.appearance.paletteShowNumberShortcuts
                        )
                    }
                }

                HStack(spacing: 10) {
                    Spacer()
                    Button("恢复当前子项默认") {
                        switch selectedSubTab {
                        case .indicator: store.resetIndicatorAppearanceDefaults()
                        case .bar: store.resetBarAppearanceDefaults()
                        case .ring: store.resetRingAppearanceDefaults()
                        case .palette: store.resetPaletteAppearanceDefaults()
                        }
                    }
                    .buttonStyle(.bordered)
                    Button("还原全部外观默认") {
                        store.resetAppearanceDefaults()
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
        }
    }
}

// MARK: - Inline Bar Preview

private struct LiveAppearanceBarPreview: View {
    let entries: [ResolvedAppEntry]
    let appearance: AppearanceSettings

    var body: some View {
        let layout = AppBarView.computeLayout(
            entryCount: entries.count,
            appearance: appearance,
            maxAvailableWidth: 520
        )

        ZStack {
            RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                .fill(previewMaterial(for: appearance.barTheme))
                .opacity(appearance.barOpacity)

            RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                .fill(previewSheen(for: appearance.barTheme))

            RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.62), Color.white.opacity(0.16)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.85
                )

            HStack(spacing: layout.spacing) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                    AppTileView(
                        entry: entry,
                        index: idx,
                        iconSize: layout.iconSize,
                        scale: layout.scale,
                        appearance: appearance,
                        isHovered: false,
                        isKeyboardSelected: false,
                        pendingPrefix: "",
                        onTap: {},
                        onHover: { _ in }
                    )
                }
            }
            .padding(.horizontal, layout.hPad)
            .padding(.vertical, layout.vPad)
        }
        .frame(width: layout.barWidth, height: layout.barHeight)
        .shadow(color: Color.black.opacity(0.28), radius: 14, x: 0, y: 8)
    }
}

// MARK: - Inline Scaled Radial Ring Preview

private struct LiveRingPreview: View {
    let entries: [ResolvedAppEntry]
    let appearance: AppearanceSettings

    var body: some View {
        let layout = RingGeometry.computeLayout(
            count: entries.count,
            userScale: CGFloat(appearance.ringScale),
            singleRingLimit: appearance.ringSingleMaxCount
        )
        let slots = RingGeometry.slots(for: layout)
        let fitScale = min(1.0, 224.0 / max(1, layout.outerGlassRadius * 2))
        let diameter = layout.outerGlassRadius * 2

        ZStack {
            Circle()
                .fill(previewMaterial(for: appearance.barTheme))
                .opacity(appearance.barOpacity)
                .frame(width: diameter, height: diameter)
                .position(layout.center)

            Circle()
                .fill(previewSheen(for: appearance.barTheme))
                .frame(width: diameter, height: diameter)
                .position(layout.center)

            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.62), Color.white.opacity(0.16)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
                .frame(width: diameter, height: diameter)
                .position(layout.center)

            if layout.isDualRing {
                Circle()
                    .strokeBorder(Color.white.opacity(0.26), lineWidth: 0.8)
                    .frame(width: layout.innerOuterEdge * 2, height: layout.innerOuterEdge * 2)
                    .position(layout.center)
            }

            if slots.indices.contains(1) {
                let s = slots[1]
                RingSectorShape(
                    center: layout.center,
                    innerRadius: s.sectorInnerRadius,
                    outerRadius: s.sectorOuterRadius,
                    startAngle: s.startAngle,
                    endAngle: s.endAngle
                )
                .fill(Color.white.opacity(0.22))
            }

            if layout.deadzoneRadius > 0 {
                ZStack {
                    Circle()
                        .fill(Color.black.opacity(0.20))
                        .frame(width: layout.deadzoneRadius * 2 - 4, height: layout.deadzoneRadius * 2 - 4)
                    Circle()
                        .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8)
                        .frame(width: layout.deadzoneRadius * 2 - 4, height: layout.deadzoneRadius * 2 - 4)
                    Text(entries.indices.contains(1) ? entries[1].name : "")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .position(layout.center)
            }

            ForEach(Array(zip(entries.indices, entries)), id: \.1.id) { idx, entry in
                if slots.indices.contains(idx) {
                    RingAppTileView(
                        entry: entry,
                        slot: slots[idx],
                        appearance: appearance,
                        isSelected: idx == 1,
                        isVisibleContent: true,
                        pendingPrefix: ""
                    )
                }
            }
        }
        .frame(width: layout.canvasSize, height: layout.canvasSize)
        .scaleEffect(fitScale)
        .frame(width: 236, height: 236)
        .shadow(color: Color.black.opacity(0.26), radius: 14, x: 0, y: 7)
    }
}

// MARK: - Inline Scaled Vertical Window Palette Preview

private struct LivePalettePreview: View {
    let entries: [ResolvedAppEntry]
    let appearance: AppearanceSettings

    var body: some View {
        let isLight = appearance.barTheme == .frostedLight
        let primary = isLight ? Color.black.opacity(0.88) : Color.white.opacity(0.95)
        let secondary = isLight ? Color.black.opacity(0.50) : Color.white.opacity(0.60)
        let sampleTitles = ["KeyDeck — GitHub", "产品交互文档.md", "zsh — ~/Projects", "桌面"]

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundColor(secondary)
                Text("输入关键词定位窗口，↑↓ 切换…")
                    .font(.system(size: 12))
                    .foregroundColor(secondary)
                Spacer()
                Text("\(entries.count)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Divider().opacity(0.35)

            VStack(spacing: 2) {
                ForEach(Array(entries.prefix(4).enumerated()), id: \.element.id) { idx, entry in
                    let isSel = (idx == 1)
                    HStack(spacing: 9) {
                        Image(nsImage: IconCache.shared.icon(for: entry.path))
                            .resizable()
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(appearance.paletteShowIndividualWindows ? sampleTitles[idx % sampleTitles.count] : entry.name)
                                .font(.system(size: 11.5, weight: isSel ? .semibold : .medium))
                                .foregroundColor(isSel ? .white : primary)
                                .lineLimit(1)
                            Text(entry.name)
                                .font(.system(size: 9.5))
                                .foregroundColor(isSel ? .white.opacity(0.80) : secondary)
                        }
                        Spacer()
                        if appearance.paletteShowNumberShortcuts {
                            Text("⌘\(idx + 1)")
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .foregroundColor(isSel ? .white : secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(isSel ? 0.22 : 0.12)))
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSel ? Color.accentColor.opacity(0.85) : Color.clear)
                    )
                }
            }
            .padding(6)
        }
        .frame(width: min(360, CGFloat(appearance.paletteWidth) * 0.62))
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(previewMaterial(for: appearance.barTheme))
                    .opacity(appearance.barOpacity)
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(previewSheen(for: appearance.barTheme))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.58), Color.white.opacity(0.16)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.85
                    )
            }
        )
        .shadow(color: Color.black.opacity(0.28), radius: 14, x: 0, y: 7)
    }
}

private func previewMaterial(for theme: AppBarTheme) -> Material {
    switch theme {
    case .frostedSystem: return .ultraThinMaterial
    case .frostedLight: return .thinMaterial
    case .frostedDark: return .regularMaterial
    }
}

private func previewSheen(for theme: AppBarTheme) -> LinearGradient {
    switch theme {
    case .frostedSystem:
        return LinearGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.05)], startPoint: .top, endPoint: .bottom)
    case .frostedLight:
        return LinearGradient(colors: [Color.white.opacity(0.36), Color.white.opacity(0.14)], startPoint: .top, endPoint: .bottom)
    case .frostedDark:
        return LinearGradient(colors: [Color.black.opacity(0.32), Color.black.opacity(0.18)], startPoint: .top, endPoint: .bottom)
    }
}

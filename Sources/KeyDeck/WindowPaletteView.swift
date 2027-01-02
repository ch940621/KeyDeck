import AppKit
import SwiftUI

// MARK: - Palette State (Instant Search, Smart Fuzzy Ranking, Keyboard/Mouse Harmony)

@MainActor
final class PaletteState: ObservableObject {
    @Published var query: String = "" {
        didSet {
            recomputeFiltered(resetSelection: true)
        }
    }
    @Published var allRows: [PaletteRowItem] = []
    @Published var filteredRows: [PaletteRowItem] = []
    @Published var selectedIndex: Int = 0
    @Published var isVisibleContent: Bool = false
    @Published var isLoadingWindows: Bool = false
    @Published var appearance: AppearanceSettings = .defaultValue
    @Published var quickActionsEnabled: Bool = false
    @Published var focusRequestToken: UUID = UUID()

    // Prevents stationary cursor from fighting ↑/↓ keyboard navigation
    var lastKeyboardNavMousePoint: NSPoint = .zero
    var suppressHoverUntilMouseMoves: Bool = false

    var selectedRow: PaletteRowItem? {
        guard filteredRows.indices.contains(selectedIndex) else { return nil }
        return filteredRows[selectedIndex]
    }

    func prepareForShow(
        initialRows: [PaletteRowItem],
        appearance: AppearanceSettings,
        quickActionsEnabled: Bool,
        isLoadingWindows: Bool
    ) {
        self.appearance = appearance
        self.quickActionsEnabled = quickActionsEnabled
        self.isLoadingWindows = isLoadingWindows
        self.allRows = initialRows
        self.query = ""
        self.filteredRows = initialRows
        // Default focus to row 0 (instant top match) or row 1 when 0 is frontmost?
        // Keep row 0 selected when typing; when empty & row 0 is frontmost and row 1 exists,
        // selecting row 1 lets instant Enter jump to the previous window (just like ⌘Tab / TabTab)!
        if initialRows.count >= 2 && initialRows[0].isFrontmost {
            self.selectedIndex = 1
        } else {
            self.selectedIndex = 0
        }
        self.suppressHoverUntilMouseMoves = true
        self.lastKeyboardNavMousePoint = NSEvent.mouseLocation
        self.focusRequestToken = UUID()
    }

    func updateEnrichedRows(_ rows: [PaletteRowItem]) {
        let previousSelectedID = selectedRow?.id
        self.allRows = rows
        self.isLoadingWindows = false
        recomputeFiltered(resetSelection: false)
        if let prevID = previousSelectedID,
           let matchedIdx = filteredRows.firstIndex(where: { $0.id == prevID }) {
            selectedIndex = matchedIdx
        } else if query.isEmpty && filteredRows.count >= 2 && filteredRows[0].isFrontmost && selectedIndex == 0 {
            selectedIndex = 1
        } else if !filteredRows.isEmpty {
            selectedIndex = min(selectedIndex, filteredRows.count - 1)
        } else {
            selectedIndex = 0
        }
    }

    func moveSelection(delta: Int) {
        guard !filteredRows.isEmpty else { return }
        suppressHoverUntilMouseMoves = true
        lastKeyboardNavMousePoint = NSEvent.mouseLocation
        let count = filteredRows.count
        selectedIndex = (selectedIndex + delta + count) % count
    }

    func handleRowHover(_ idx: Int) {
        guard filteredRows.indices.contains(idx) else { return }
        if suppressHoverUntilMouseMoves {
            let nowPt = NSEvent.mouseLocation
            if hypot(nowPt.x - lastKeyboardNavMousePoint.x, nowPt.y - lastKeyboardNavMousePoint.y) < 4.5 {
                return
            }
            suppressHoverUntilMouseMoves = false
        }
        if selectedIndex != idx {
            selectedIndex = idx
        }
    }

    private func recomputeFiltered(resetSelection: Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            filteredRows = allRows
            if resetSelection {
                selectedIndex = (filteredRows.count >= 2 && filteredRows[0].isFrontmost) ? 1 : 0
            }
            return
        }

        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var scored: [(row: PaletteRowItem, score: Int, order: Int)] = []
        scored.reserveCapacity(allRows.count)

        for (order, row) in allRows.enumerated() {
            var totalScore = 0
            var allMatched = true
            let titleLower = row.title.lowercased()
            let appLower = row.entry.name.lowercased()

            for token in tokens {
                if let s = Self.matchScore(query: token, title: titleLower, app: appLower, blob: row.searchBlob) {
                    totalScore += s
                } else {
                    allMatched = false
                    break
                }
            }
            if allMatched {
                scored.append((row, totalScore, order))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.order < rhs.order
        }
        filteredRows = scored.map(\.row)
        if resetSelection {
            selectedIndex = 0
        } else if !filteredRows.isEmpty {
            selectedIndex = min(selectedIndex, filteredRows.count - 1)
        } else {
            selectedIndex = 0
        }
    }

    private static func matchScore(query: String, title: String, app: String, blob: String) -> Int? {
        if app == query || title == query { return 1000 }
        if app.hasPrefix(query) { return 820 }
        if title.hasPrefix(query) { return 780 }
        if app.contains(query) { return 620 }
        if title.contains(query) { return 560 }
        if blob.contains(query) { return 420 }

        // Fuzzy subsequence match (e.g. "vsc" -> "Visual Studio Code", "kd" -> "KeyDeck")
        var qIdx = query.startIndex
        var consecutive = 0
        var bonus = 0
        for ch in blob {
            if ch == query[qIdx] {
                consecutive += 1
                bonus += consecutive * 8
                qIdx = query.index(after: qIdx)
                if qIdx == query.endIndex {
                    return 220 + min(bonus, 180)
                }
            } else {
                consecutive = 0
            }
        }
        return nil
    }
}

// MARK: - Native Auto-Focused Search TextField (Full IME Support + Instant ↑↓ / Tab / Return / Esc)

struct PaletteSearchTextField: NSViewRepresentable {
    @Binding var text: String
    let focusToken: UUID
    let placeholder: String
    let isLightGlass: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let tf = NSTextField()
        tf.isBordered = false
        tf.isBezeled = false
        tf.drawsBackground = false
        tf.focusRingType = .none
        tf.font = NSFont.systemFont(ofSize: 16, weight: .regular)
        tf.lineBreakMode = .byTruncatingTail
        tf.usesSingleLineMode = true
        tf.delegate = context.coordinator
        applyColors(to: tf)
        return tf
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        applyColors(to: nsView)

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                nsView.window?.makeFirstResponder(nsView)
                if let editor = nsView.currentEditor() {
                    editor.selectedRange = NSRange(location: nsView.stringValue.count, length: 0)
                }
            }
        }
    }

    private func applyColors(to tf: NSTextField) {
        let primary = isLightGlass ? NSColor.black.withAlphaComponent(0.90) : NSColor.white.withAlphaComponent(0.96)
        let placeholderColor = isLightGlass ? NSColor.black.withAlphaComponent(0.42) : NSColor.white.withAlphaComponent(0.45)
        tf.textColor = primary
        tf.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: placeholderColor,
                .font: NSFont.systemFont(ofSize: 15.5, weight: .regular)
            ]
        )
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteSearchTextField
        var lastFocusToken: UUID?

        init(_ parent: PaletteSearchTextField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let tf = obj.object as? NSTextField else { return }
            if parent.text != tf.stringValue {
                parent.text = tf.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // Respect active IME composition (e.g. picking Chinese candidates)
            if textView.hasMarkedText() {
                return false
            }

            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)),
                 #selector(NSResponder.insertBacktab(_:)):
                parent.onMoveUp()
                return true

            case #selector(NSResponder.moveDown(_:)),
                 #selector(NSResponder.insertTab(_:)):
                parent.onMoveDown()
                return true

            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true

            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
                return true

            default:
                return false
            }
        }
    }
}

// MARK: - Main Frosted-Glass Vertical Window Palette View

struct WindowPaletteView: View {
    @ObservedObject var state: PaletteState
    let onSelectRow: (PaletteRowItem) -> Void
    let onQuickAction: (QuickAppAction, PaletteRowItem) -> Void
    let onDismiss: () -> Void

    private var isLightGlass: Bool {
        state.appearance.barTheme == .frostedLight
    }

    private var primaryText: Color {
        isLightGlass ? Color.black.opacity(0.90) : Color.white.opacity(0.96)
    }

    private var secondaryText: Color {
        isLightGlass ? Color.black.opacity(0.54) : Color.white.opacity(0.62)
    }

    private var dividerColor: Color {
        isLightGlass ? Color.black.opacity(0.09) : Color.white.opacity(0.14)
    }

    private var rowHeight: CGFloat { 48 }

    private var listHeight: CGFloat {
        let visibleCount = max(1, min(state.filteredRows.count, state.appearance.paletteMaxVisibleRows))
        return CGFloat(visibleCount) * rowHeight + 12
    }

    var body: some View {
        let width = CGFloat(state.appearance.paletteWidth)
        let cornerRadius: CGFloat = 16

        ZStack {
            // Layer 1: Unified KeyDeck Frosted Glass Backing
            FrostedGlassSurface(
                theme: state.appearance.barTheme,
                cornerRadius: cornerRadius,
                opacity: state.appearance.barOpacity
            )

            // Layer 2: Subtle Glass Sheen
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(paletteSheen(for: state.appearance.barTheme))
                .allowsHitTesting(false)

            // Layer 3: Hairline Specular Rim
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(paletteBorder(for: state.appearance.barTheme), lineWidth: 0.9)
                .allowsHitTesting(false)

            // Layer 4: Search Header + Scrollable Window Rows + Footer Hints
            VStack(spacing: 0) {
                // Auto-Focused Search Header
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(secondaryText)

                    PaletteSearchTextField(
                        text: $state.query,
                        focusToken: state.focusRequestToken,
                        placeholder: "输入关键词定位窗口或应用，↑↓ 切换，回车直达…",
                        isLightGlass: isLightGlass,
                        onMoveUp: { state.moveSelection(delta: -1) },
                        onMoveDown: { state.moveSelection(delta: 1) },
                        onSubmit: {
                            if let row = state.selectedRow {
                                onSelectRow(row)
                            }
                        },
                        onCancel: {
                            if !state.query.isEmpty {
                                state.query = ""
                            } else {
                                onDismiss()
                            }
                        }
                    )
                    .frame(height: 24)

                    if !state.query.isEmpty {
                        Button {
                            state.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundColor(secondaryText)
                        }
                        .buttonStyle(.plain)
                    } else if state.isLoadingWindows {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.72)
                    } else {
                        Text("\(state.filteredRows.count)")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(secondaryText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(dividerColor))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)

                Rectangle()
                    .fill(dividerColor)
                    .frame(height: 0.75)

                // Window / App Vertical List
                if state.filteredRows.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "macwindow.badge.plus")
                            .font(.system(size: 22))
                            .foregroundColor(secondaryText.opacity(0.7))
                        Text(state.query.isEmpty ? "当前没有可切换的窗口" : "未找到匹配「\(state.query)」的窗口")
                            .font(.system(size: 13))
                            .foregroundColor(secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 92)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(spacing: 2) {
                                ForEach(Array(state.filteredRows.enumerated()), id: \.element.id) { idx, row in
                                    PaletteRowView(
                                        row: row,
                                        index: idx,
                                        isSelected: state.selectedIndex == idx,
                                        isLightGlass: isLightGlass,
                                        showFrontmostGlow: state.appearance.showFrontmostGlow,
                                        showNumberHint: state.appearance.paletteShowNumberShortcuts && idx < 9,
                                        quickActionsEnabled: state.quickActionsEnabled,
                                        onTap: { onSelectRow(row) },
                                        onHover: { state.handleRowHover(idx) },
                                        onQuickAction: { action in onQuickAction(action, row) }
                                    )
                                    .id(row.id)
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                        }
                        .frame(height: listHeight)
                        .onChange(of: state.selectedIndex) { newIdx in
                            if state.filteredRows.indices.contains(newIdx) {
                                withAnimation(.easeOut(duration: 0.10)) {
                                    proxy.scrollTo(state.filteredRows[newIdx].id, anchor: .center)
                                }
                            }
                        }
                    }
                }

                Rectangle()
                    .fill(dividerColor)
                    .frame(height: 0.75)

                // Ultra-Slim Keyboard & Mouse Hint Footer
                HStack(spacing: 14) {
                    FooterKeyHint(key: "↵", label: "切换", isLight: isLightGlass)
                    FooterKeyHint(key: "↑↓ / Tab", label: "选择", isLight: isLightGlass)
                    if state.appearance.paletteShowNumberShortcuts {
                        FooterKeyHint(key: "⌘1–9", label: "直达", isLight: isLightGlass)
                    }
                    Spacer()
                    FooterKeyHint(key: "Esc", label: state.query.isEmpty ? "关闭" : "清空", isLight: isLightGlass)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
            }
        }
        .frame(width: width)
        .shadow(color: Color.black.opacity(0.28), radius: 24, x: 0, y: 12)
        .shadow(color: Color.black.opacity(0.12), radius: 4, x: 0, y: 1)
        .padding(22)
        .scaleEffect(state.isVisibleContent ? 1.0 : 0.965)
        .offset(y: state.isVisibleContent ? 0 : -6)
        .opacity(state.isVisibleContent ? 1.0 : 0.0)
        .animation(
            state.appearance.enableSpringAnimation
                ? .spring(response: 0.19, dampingFraction: 0.82)
                : .easeOut(duration: 0.09),
            value: state.isVisibleContent
        )
    }

    private func paletteSheen(for theme: AppBarTheme) -> LinearGradient {
        switch theme {
        case .frostedSystem:
            return LinearGradient(
                colors: [Color.white.opacity(0.20), Color.white.opacity(0.08), Color.black.opacity(0.12)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedLight:
            return LinearGradient(
                colors: [Color.white.opacity(0.55), Color.white.opacity(0.32)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedDark:
            return LinearGradient(
                colors: [Color.black.opacity(0.36), Color.black.opacity(0.46)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private func paletteBorder(for theme: AppBarTheme) -> LinearGradient {
        switch theme {
        case .frostedSystem:
            return LinearGradient(
                colors: [Color.white.opacity(0.55), Color.white.opacity(0.20)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedLight:
            return LinearGradient(
                colors: [Color.white.opacity(0.78), Color.black.opacity(0.12)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frostedDark:
            return LinearGradient(
                colors: [Color.white.opacity(0.30), Color.white.opacity(0.10)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

// MARK: - Single Window Palette Row

private struct PaletteRowView: View {
    let row: PaletteRowItem
    let index: Int
    let isSelected: Bool
    let isLightGlass: Bool
    let showFrontmostGlow: Bool
    let showNumberHint: Bool
    let quickActionsEnabled: Bool
    let onTap: () -> Void
    let onHover: () -> Void
    let onQuickAction: (QuickAppAction) -> Void

    private var titleColor: Color {
        if isSelected { return .white }
        return isLightGlass ? Color.black.opacity(0.88) : Color.white.opacity(0.95)
    }

    private var subtitleColor: Color {
        if isSelected { return Color.white.opacity(0.82) }
        return isLightGlass ? Color.black.opacity(0.52) : Color.white.opacity(0.58)
    }

    var body: some View {
        HStack(spacing: 11) {
            // App Icon with subtle frontmost luminous ring
            ZStack {
                if row.isFrontmost && showFrontmostGlow {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.9), Color(red: 0.38, green: 0.82, blue: 1.0)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.4
                        )
                        .frame(width: 31, height: 31)
                }

                Image(nsImage: IconCache.shared.icon(for: row.entry.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
            }
            .frame(width: 32, height: 32)

            // Primary Window Title + Secondary App Context
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text(row.title)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                        .foregroundColor(titleColor)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if row.isFrontmost {
                        Text("当前")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(isSelected ? .white : Color(red: 0.36, green: 0.82, blue: 1.0))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule().fill(isSelected ? Color.white.opacity(0.24) : Color(red: 0.36, green: 0.82, blue: 1.0).opacity(0.16))
                            )
                    } else if row.isMinimized {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(isSelected ? .yellow : .orange)
                    }
                }

                Text(row.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundColor(subtitleColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 8)

            // Hover Quick Action Icons (Only when opted in & row is selected & running)
            if isSelected && quickActionsEnabled && row.entry.isRunning {
                HStack(spacing: 4) {
                    Button { onQuickAction(.minimize) } label: {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 13))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .help("最小化窗口")

                    Button { onQuickAction(.hide) } label: {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .help("隐藏应用")

                    Button { onQuickAction(.quit) } label: {
                        Image(systemName: "xmark.circle")
                            .font(.system(size: 13))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                    .help("退出应用")
                }
                .padding(.trailing, 4)
            }

            // Quick ⌘1–⌘9 Shortcut Hint Pill
            if showNumberHint {
                Text("⌘\(index + 1)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(isSelected ? Color.white.opacity(0.95) : subtitleColor)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isSelected ? Color.white.opacity(0.22) : Color.primary.opacity(isLightGlass ? 0.07 : 0.14))
                    )
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.86) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onHover { hovering in
            if hovering { onHover() }
        }
    }
}

private struct FooterKeyHint: View {
    let key: String
    let label: String
    let isLight: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(isLight ? Color.black.opacity(0.75) : Color.white.opacity(0.88))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.14))
                )
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(isLight ? Color.black.opacity(0.55) : Color.white.opacity(0.60))
        }
    }
}

import AppKit
import SwiftUI

// MARK: - Settings Tabs

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "通用"
    case advanced = "高级"
    case appearance = "外观"
    case silentMode = "静默模式"
    case profiles = "配置"
    case usage = "用量"
    case about = "关于"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .advanced: return "gearshape"
        case .appearance: return "paintbrush"
        case .silentMode: return "hand.raised.slash"
        case .profiles: return "wrench.and.screwdriver"
        case .usage: return "chart.bar.fill"
        case .about: return "info.circle"
        }
    }
}

@MainActor
final class SettingsNavigationState: ObservableObject {
    static let shared = SettingsNavigationState()
    @Published var selectedTab: SettingsTab = .advanced
    private init() {}
}

// MARK: - Zero-Lag Native macOS Settings Window View

struct SettingsWindowView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var nav: SettingsNavigationState
    weak var window: NSWindow?
    let onPreviewOverlay: (SwitcherPresentation) -> Void
    let onMenuBarVisibilityChanged: (Bool) -> Void

    @State private var mountedTabs: Set<SettingsTab> = [.advanced]
    @State private var hoveredTab: SettingsTab? = nil

    var body: some View {
        VStack(spacing: 0) {
            // macOS-style Top Toolbar Tab Strip
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases) { tab in
                    let isSelected = nav.selectedTab == tab
                    let isHovered = hoveredTab == tab
                    Button {
                        mountedTabs.insert(tab)
                        nav.selectedTab = tab
                        window?.title = "瞬切 KeyDeck — \(tab.rawValue)"
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: tab.symbolName)
                                .font(.system(size: 18, weight: .regular))
                                .foregroundStyle(
                                    isSelected
                                        ? Color.accentColor
                                        : (isHovered ? Color.primary : Color.secondary)
                                )
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(
                                    isSelected
                                        ? Color.accentColor
                                        : (isHovered ? Color.primary : Color.secondary)
                                )
                        }
                        .frame(width: 72, height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(
                                    isSelected
                                        ? Color.accentColor.opacity(0.12)
                                        : (isHovered ? Color.primary.opacity(0.055) : Color.clear)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.25) : Color.clear, lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredTab = hovering ? tab : (hoveredTab == tab ? nil : hoveredTab)
                    }
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            // Keep visited tabs mounted inside ZStack -> 0ms instant switching, zero AppKit control rebuild stutter!
            ZStack {
                if mountedTabs.contains(.general) {
                    tabContainer(isVisible: nav.selectedTab == .general) {
                        GeneralTabView(
                            store: store,
                            onPreviewOverlay: onPreviewOverlay,
                            onMenuBarVisibilityChanged: onMenuBarVisibilityChanged
                        )
                    }
                }
                if mountedTabs.contains(.advanced) {
                    tabContainer(isVisible: nav.selectedTab == .advanced) {
                        AdvancedTabView(store: store)
                    }
                }
                if mountedTabs.contains(.appearance) {
                    tabContainer(isVisible: nav.selectedTab == .appearance) {
                        AppearanceTabView(store: store, onPreviewOverlay: onPreviewOverlay)
                    }
                }
                if mountedTabs.contains(.silentMode) {
                    tabContainer(isVisible: nav.selectedTab == .silentMode) {
                        SilentModeTabView(store: store)
                    }
                }
                if mountedTabs.contains(.profiles) {
                    tabContainer(isVisible: nav.selectedTab == .profiles) {
                        ProfilesTabView(store: store)
                    }
                }
                if mountedTabs.contains(.usage) {
                    tabContainer(isVisible: nav.selectedTab == .usage) {
                        UsageTabView(store: store)
                    }
                }
                if mountedTabs.contains(.about) {
                    tabContainer(isVisible: nav.selectedTab == .about) {
                        AboutTabView(store: store)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        }
        .frame(minWidth: 660, minHeight: 560)
        .onAppear {
            mountedTabs.insert(nav.selectedTab)
            window?.title = "瞬切 KeyDeck — \(nav.selectedTab.rawValue)"
        }
        .onChange(of: nav.selectedTab) { newTab in
            mountedTabs.insert(newTab)
            window?.title = "瞬切 KeyDeck — \(newTab.rawValue)"
        }
    }

    @ViewBuilder
    private func tabContainer<Content: View>(isVisible: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .opacity(isVisible ? 1 : 0)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
    }
}

// MARK: - Native macOS Settings Card & Row Primitives

struct KDSettingsCard<Content: View>: View {
    let title: String?
    let footer: String?
    let onReset: (() -> Void)?
    @ViewBuilder let content: Content

    init(
        _ title: String? = nil,
        footer: String? = nil,
        onReset: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.footer = footer
        self.onReset = onReset
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if title != nil || onReset != nil {
                HStack(spacing: 8) {
                    if let title {
                        Text(title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let onReset {
                        Button(action: onReset) {
                            Label("恢复默认", systemImage: "arrow.counterclockwise")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("将此分组设置恢复为推荐默认值")
                    }
                }
                .padding(.horizontal, 4)
            }

            VStack(spacing: 0) {
                content
            }
            .background(
                Color(nsColor: .windowBackgroundColor),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            if let footer {
                Text(footer)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct KDToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var disabled: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(disabled ? .secondary : .primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(disabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct KDControlRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct KDSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil

    var body: some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13))
                .frame(width: 115, alignment: .leading)
            if let step {
                Slider(value: $value, in: range, step: step)
            } else {
                Slider(value: $value, in: range)
            }
            Text(valueText)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

struct KDCardDivider: View {
    var body: some View {
        Divider().padding(.leading, 14).opacity(0.65)
    }
}

import AppKit
import Foundation
import UniformTypeIdentifiers

// MARK: - iCloud Drive Configuration Sync & JSON Backup Manager

@MainActor
final class CloudSyncManager: ObservableObject {
    static let shared = CloudSyncManager()

    @Published var statusText: String = "未开启"
    @Published var lastSyncedAt: Date? = nil
    @Published var isSyncing: Bool = false

    let cloudDocsRoot: URL
    let cloudDirectory: URL
    let cloudConfigURL: URL

    var isCloudDriveAvailable: Bool {
        FileManager.default.fileExists(atPath: cloudDocsRoot.path)
    }

    private init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.cloudDocsRoot = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        self.cloudDirectory = cloudDocsRoot.appendingPathComponent("KeyDeck", isDirectory: true)
        self.cloudConfigURL = cloudDirectory.appendingPathComponent("config.json")
    }

    // MARK: - Coordinated iCloud Drive Read / Write

    func pushToCloud(_ config: AppConfig) {
        guard isCloudDriveAvailable else {
            statusText = "未检测到 iCloud Drive"
            return
        }

        isSyncing = true
        defer { isSyncing = false }

        do {
            try FileManager.default.createDirectory(at: cloudDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(config)

            var coordError: NSError?
            var writeError: Error?
            let coordinator = NSFileCoordinator(filePresenter: nil)
            coordinator.coordinate(writingItemAt: cloudConfigURL, options: .forReplacing, error: &coordError) { url in
                do {
                    try data.write(to: url, options: .atomic)
                } catch {
                    writeError = error
                }
            }

            if let err = coordError ?? writeError {
                statusText = "同步失败：\(err.localizedDescription)"
            } else {
                lastSyncedAt = Date()
                statusText = "已同步至 iCloud Drive"
            }
        } catch {
            statusText = "同步失败：\(error.localizedDescription)"
        }
    }

    func pullFromCloud() -> (config: AppConfig, fileDate: Date)? {
        guard isCloudDriveAvailable else { return nil }

        // Ask macOS bird daemon to download if it's an evicted placeholder
        try? FileManager.default.startDownloadingUbiquitousItem(at: cloudConfigURL)

        guard FileManager.default.fileExists(atPath: cloudConfigURL.path) else {
            return nil
        }

        var coordError: NSError?
        var loadedData: Data?
        var modDate: Date = .distantPast

        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: cloudConfigURL, options: [], error: &coordError) { url in
            loadedData = try? Data(contentsOf: url)
            if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let m = attrs[.modificationDate] as? Date {
                modDate = m
            }
        }

        guard coordError == nil, let data = loadedData else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(AppConfig.self, from: data) else { return nil }
        let effectiveDate = max(decoded.configUpdatedAt, modDate)
        return (decoded, effectiveDate)
    }

    /// Bidirectional smart sync: pulls newer remote config or pushes newer local config.
    func syncNow(with store: SettingsStore, preferCloudOnFirstEnable: Bool = false) {
        guard store.config.iCloudSyncEnabled else {
            statusText = "未开启"
            return
        }
        guard isCloudDriveAvailable else {
            statusText = "未检测到 iCloud Drive，请在系统设置中登录 Apple ID 并开启 iCloud 云盘"
            return
        }

        isSyncing = true
        defer { isSyncing = false }

        if let remote = pullFromCloud() {
            let localDate = store.config.configUpdatedAt
            if preferCloudOnFirstEnable || remote.fileDate.timeIntervalSince(localDate) > 1.5 {
                var merged = remote.config
                merged.iCloudSyncEnabled = true
                // Keep machine-local launchAtLogin intact
                merged.launchAtLogin = store.config.launchAtLogin
                store.applySyncedConfig(merged)
                lastSyncedAt = Date()
                statusText = "已从 iCloud Drive 拉取最新配置"
                return
            }
        }

        pushToCloud(store.config)
    }

    func revealCloudFolderInFinder() {
        try? FileManager.default.createDirectory(at: cloudDirectory, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([cloudDirectory])
    }

    // MARK: - Manual JSON Export / Import

    @discardableResult
    func exportConfigWithPanel(_ config: AppConfig) -> String? {
        let panel = NSSavePanel()
        panel.title = "导出 瞬切 KeyDeck 配置"
        panel.nameFieldStringValue = "KeyDeck-Config.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(config)
            try data.write(to: url, options: .atomic)
            return "已导出配置至 \(url.lastPathComponent)"
        } catch {
            return "导出失败：\(error.localizedDescription)"
        }
    }

    func importConfigWithPanel() -> AppConfig? {
        let panel = NSOpenPanel()
        panel.title = "导入 瞬切 KeyDeck 配置"
        panel.prompt = "导入"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.json]

        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(AppConfig.self, from: data)
    }
}

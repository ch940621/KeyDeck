import AppKit
import Foundation
import UniformTypeIdentifiers

// MARK: - iCloud Drive Configuration Sync & JSON Backup Manager (Background Coordinated I/O)

@MainActor
final class CloudSyncManager: ObservableObject {
    static let shared = CloudSyncManager()

    @Published var statusText: String = "未开启"
    @Published var lastSyncedAt: Date? = nil
    @Published var isSyncing: Bool = false

    let cloudDocsRoot: URL
    let cloudDirectory: URL
    let cloudConfigURL: URL

    private let ioQueue = DispatchQueue(label: "com.local.keydeck.icloud.io", qos: .utility)

    var isCloudDriveAvailable: Bool {
        FileManager.default.fileExists(atPath: cloudDocsRoot.path)
    }

    private init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.cloudDocsRoot = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        self.cloudDirectory = cloudDocsRoot.appendingPathComponent("KeyDeck", isDirectory: true)
        self.cloudConfigURL = cloudDirectory.appendingPathComponent("config.json")
    }

    // MARK: - Coordinated Async iCloud Drive Push

    func pushToCloud(_ config: AppConfig) {
        guard isCloudDriveAvailable else {
            statusText = "未检测到 iCloud Drive"
            return
        }

        let dirURL = cloudDirectory
        let fileURL = cloudConfigURL
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(config) else {
            statusText = "配置编码失败"
            return
        }

        isSyncing = true
        ioQueue.async {
            let errMsg = Self.coordinatedWrite(data: data, directory: dirURL, fileURL: fileURL)
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isSyncing = false
                if let errMsg {
                    self.statusText = "同步失败：\(errMsg)"
                } else {
                    self.lastSyncedAt = Date()
                    self.statusText = "已同步至 iCloud Drive"
                }
            }
        }
    }

    /// Bidirectional smart sync executed asynchronously so the UI never freezes or blocks.
    func syncNow(with store: SettingsStore, preferCloudOnFirstEnable: Bool = false) {
        guard store.config.iCloudSyncEnabled else {
            statusText = "未开启"
            return
        }
        guard isCloudDriveAvailable else {
            statusText = "未检测到 iCloud Drive，请在系统设置中登录 Apple ID 并开启 iCloud 云盘"
            return
        }

        var localSnapshot = store.config
        localSnapshot.configUpdatedAt = store.lastLocalEditDate
        let localDate = store.lastLocalEditDate
        let dirURL = cloudDirectory
        let fileURL = cloudConfigURL

        isSyncing = true
        ioQueue.async {
            if let remote = Self.coordinatedRead(fileURL: fileURL) {
                if preferCloudOnFirstEnable || remote.fileDate.timeIntervalSince(localDate) > 1.5 {
                    Task { @MainActor [weak self, weak store] in
                        guard let self = self, let store = store else { return }
                        var merged = remote.config
                        merged.iCloudSyncEnabled = true
                        merged.launchAtLogin = store.config.launchAtLogin
                        store.applySyncedConfig(merged)
                        self.isSyncing = false
                        self.lastSyncedAt = Date()
                        self.statusText = "已从 iCloud Drive 拉取最新配置"
                    }
                    return
                }
            }

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(localSnapshot) else {
                Task { @MainActor [weak self] in
                    self?.isSyncing = false
                    self?.statusText = "配置编码失败"
                }
                return
            }

            let errMsg = Self.coordinatedWrite(data: data, directory: dirURL, fileURL: fileURL)
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isSyncing = false
                if let errMsg {
                    self.statusText = "同步失败：\(errMsg)"
                } else {
                    self.lastSyncedAt = Date()
                    self.statusText = "已同步至 iCloud Drive"
                }
            }
        }
    }

    private nonisolated static func coordinatedWrite(data: Data, directory: URL, fileURL: URL) -> String? {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var coordError: NSError?
            var writeError: Error?
            let coordinator = NSFileCoordinator(filePresenter: nil)
            coordinator.coordinate(writingItemAt: fileURL, options: .forReplacing, error: &coordError) { url in
                do {
                    try data.write(to: url, options: .atomic)
                } catch {
                    writeError = error
                }
            }
            if let err = coordError ?? writeError {
                return err.localizedDescription
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private nonisolated static func coordinatedRead(fileURL: URL) -> (config: AppConfig, fileDate: Date)? {
        try? FileManager.default.startDownloadingUbiquitousItem(at: fileURL)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }

        var coordError: NSError?
        var loadedData: Data?
        var modDate: Date = .distantPast

        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(readingItemAt: fileURL, options: [], error: &coordError) { url in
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

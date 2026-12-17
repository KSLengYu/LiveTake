import Foundation
import Photos
import SwiftUI
import UIKit

enum AppTab: Hashable {
    case library
    case importHub
    case editor
    case settings
}

struct PendingImportSelection: Identifiable, Sendable {
    let id = UUID()
    let unit: DiscoveredImportUnit
    var isSelected: Bool = true

    var kindLabel: String {
        switch unit.kind {
        case .appleLivePair: return "苹果实况配对 (图+视频)"
        case .singleImage: return "图片 / 安卓实况检测"
        case .singleVideo: return "视频"
        }
    }
}

struct PendingLocalImportBatch: Identifiable, Sendable {
    let id = UUID()
    let sourceKind: MediaSourceKind
    let extractRoot: URL
    var items: [PendingImportSelection]

    var selectedCount: Int {
        items.filter(\.isSelected).count
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var selectedTab: AppTab = .library
    @Published var pendingInspectAssetID: String?
    @Published var editorTargetAssetID: String?

    @Published var googleClientID: String {
        didSet { UserDefaults.standard.set(googleClientID, forKey: Keys.googleClientID) }
    }
    @Published var saveToSystemLibrary: Bool {
        didSet { UserDefaults.standard.set(saveToSystemLibrary, forKey: Keys.saveToSystemLibrary) }
    }
    @Published var archiveToLiveTakeAlbum: Bool {
        didSet { UserDefaults.standard.set(archiveToLiveTakeAlbum, forKey: Keys.archiveToLiveTakeAlbum) }
    }
    @Published var parseTakeoutJSON: Bool {
        didSet { UserDefaults.standard.set(parseTakeoutJSON, forKey: Keys.parseTakeoutJSON) }
    }
    @Published var deviceIconStyle: DeviceIconStyle {
        didSet { UserDefaults.standard.set(deviceIconStyle.rawValue, forKey: Keys.deviceIconStyle) }
    }

    @Published private(set) var isGoogleSignedIn: Bool = false
    @Published private(set) var tokenBackend: TokenStorageBackend = .keychain
    @Published private(set) var tasks: [ImportTaskRecord] = []
    @Published var activePickerSession: PickerSession?
    @Published var pendingImportBatch: PendingLocalImportBatch?
    @Published var isScanningFiles: Bool = false
    @Published var isImporting: Bool = false
    @Published var statusBannerMessage: String?
    @Published var errorMessage: String?

    let libraryStore = PhotoLibraryStore()
    private let oauthManager = GoogleOAuthManager()
    private let pickerService = GooglePhotosPickerService()
    private var activePickerTask: Task<Void, Never>?
    private var activeImportJobTask: Task<Void, Never>?

    private enum Keys {
        static let googleClientID = "livetake.googleClientID"
        static let saveToSystemLibrary = "livetake.saveToSystemLibrary"
        static let archiveToLiveTakeAlbum = "livetake.archiveToLiveTakeAlbum"
        static let parseTakeoutJSON = "livetake.parseTakeoutJSON"
        static let taskHistory = "livetake.taskHistory"
        static let deviceIconStyle = "livetake.deviceIconStyle"
    }

    init() {
        let defaults = UserDefaults.standard
        self.googleClientID = defaults.string(forKey: Keys.googleClientID) ?? ""
        self.saveToSystemLibrary = defaults.object(forKey: Keys.saveToSystemLibrary) as? Bool ?? true
        self.archiveToLiveTakeAlbum = defaults.object(forKey: Keys.archiveToLiveTakeAlbum) as? Bool ?? true
        self.parseTakeoutJSON = defaults.object(forKey: Keys.parseTakeoutJSON) as? Bool ?? true
        if let rawStyle = defaults.string(forKey: Keys.deviceIconStyle) {
            if rawStyle == "具体设备外观" {
                self.deviceIconStyle = .deviceAppearance
            } else if let parsedStyle = DeviceIconStyle(rawValue: rawStyle) {
                self.deviceIconStyle = parsedStyle
            } else {
                self.deviceIconStyle = .brandLogo
            }
        } else {
            self.deviceIconStyle = .brandLogo
        }

        if let savedCreds = SecureTokenStore.shared.loadCredentials() {
            self.isGoogleSignedIn = true
            if self.googleClientID.isEmpty {
                self.googleClientID = savedCreds.clientId
            }
        }
        self.tokenBackend = SecureTokenStore.shared.activeBackend
        loadSavedTasks()
    }

    // MARK: - Google OAuth & Picker

    func signInWithGoogle() async {
        errorMessage = nil
        do {
            _ = try await oauthManager.signIn(clientID: googleClientID)
            isGoogleSignedIn = true
            tokenBackend = SecureTokenStore.shared.activeBackend
            statusBannerMessage = "已连接 Google Photos Picker"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func signOutGoogle() {
        oauthManager.signOut()
        isGoogleSignedIn = false
        tokenBackend = SecureTokenStore.shared.activeBackend
        statusBannerMessage = "已退出 Google 账号"
    }

    func startGooglePickerFlow() async {
        errorMessage = nil
        statusBannerMessage = nil

        if !isGoogleSignedIn {
            await signInWithGoogle()
            guard isGoogleSignedIn else { return }
        }

        do {
            let token = try await oauthManager.validAccessToken()
            let session = try await pickerService.createSession(accessToken: token)
            guard let pickerURI = session.pickerUri,
                  let pickerURL = URL(string: pickerURI) else {
                errorMessage = "Google Photos 未返回选图页面地址"
                return
            }
            activePickerSession = session
            UIApplication.shared.open(pickerURL, options: [:], completionHandler: nil)

            activePickerTask?.cancel()
            activePickerTask = Task {
                do {
                    try await pickerService.waitForSelection(
                        sessionId: session.id,
                        initialInterval: GooglePhotosPickerService.parseGoogleDuration(session.pollingConfig?.pollInterval ?? "2s") ?? 2.0
                    ) { [oauthManager] in
                        try await oauthManager.validAccessToken()
                    }
                    await MainActor.run {
                        self.activePickerSession = nil
                    }
                    await self.fetchAndDownloadPickerSession(sessionId: session.id)
                } catch is CancellationError {
                    // Cancelled by user or foreground check
                } catch {
                    await MainActor.run {
                        self.activePickerSession = nil
                        self.errorMessage = error.localizedDescription
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openActivePickerURL() {
        guard let uri = activePickerSession?.pickerUri,
              let url = URL(string: uri) else {
            return
        }
        UIApplication.shared.open(url, options: [:], completionHandler: nil)
    }

    func checkActivePickerSessionIfNeeded(manualTrigger: Bool = false) {
        guard let session = activePickerSession, !isImporting else { return }
        Task {
            do {
                let token = try await oauthManager.validAccessToken()
                let updated = try await pickerService.getSession(id: session.id, accessToken: token)
                if updated.mediaItemsSet == true {
                    activePickerTask?.cancel()
                    activePickerSession = nil
                    await fetchAndDownloadPickerSession(sessionId: session.id)
                } else if manualTrigger {
                    statusBannerMessage = "Google Photos 尚未确认选图完成，请在页面点击“完成”后再试"
                }
            } catch {
                if manualTrigger {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func cancelActivePickerSession() {
        let session = activePickerSession
        activePickerSession = nil
        activePickerTask?.cancel()
        statusBannerMessage = nil
        guard let session else { return }
        Task {
            if let token = try? await oauthManager.validAccessToken() {
                await pickerService.deleteSession(id: session.id, accessToken: token)
            }
        }
    }

    private func fetchAndDownloadPickerSession(sessionId: String) async {
        activeImportJobTask?.cancel()
        let task = Task { @MainActor in
            await self.runPickerDownloadSession(sessionId: sessionId)
        }
        activeImportJobTask = task
        await task.value
    }

    private func runPickerDownloadSession(sessionId: String) async {
        isImporting = true
        defer { isImporting = false }

        do {
            let token = try await oauthManager.validAccessToken()
            let items = try await pickerService.listAllMediaItems(sessionId: sessionId, accessToken: token)
            if items.isEmpty {
                statusBannerMessage = "未在 Google Photos 中选择任何照片"
                await pickerService.deleteSession(id: sessionId, accessToken: token)
                return
            }

            let workRoot = workingDirectoryURL()
            let archiveAlbum = archiveToLiveTakeAlbum
            let saveLib = saveToSystemLibrary

            let taskIDs: [UUID] = items.map { item in
                let record = ImportTaskRecord(
                    id: UUID(),
                    title: item.mediaFile?.filename ?? "Google 照片 \(item.id.prefix(6))",
                    source: .googlePicker,
                    detectedFormat: .stillPhoto,
                    status: .queued,
                    progress: 0.05,
                    detailMessage: "等待下载",
                    preservedEXIF: false,
                    preservedGPS: false,
                    savedAsLivePhoto: false,
                    savedAssetIdentifier: nil,
                    createdAt: Date()
                )
                insertTask(record)
                return record.id
            }

            var cancelled = false
            for (index, item) in items.enumerated() {
                if Task.isCancelled {
                    cancelled = true
                    failTask(id: taskIDs[index], message: "已手动停止")
                    continue
                }
                let tid = taskIDs[index]
                do {
                    let freshToken = try await oauthManager.validAccessToken()
                    let outcome = try await pickerService.downloadAndSaveItem(
                        item,
                        accessToken: freshToken,
                        archiveIntoLiveTakeAlbum: archiveAlbum,
                        saveToSystemLibrary: saveLib,
                        workingRoot: workRoot
                    ) { [weak self] fmt, st, prog, msg in
                        Task { @MainActor in
                            self?.updateTask(id: tid, format: fmt, status: st, progress: prog, message: msg)
                        }
                    }
                    completeTask(
                        id: tid,
                        format: outcome.format,
                        preservedEXIF: outcome.preservedEXIF,
                        preservedGPS: outcome.preservedGPS,
                        savedAsLive: outcome.savedAsLive,
                        assetID: outcome.assetID,
                        customMessage: outcome.customMessage
                    )
                } catch is CancellationError {
                    cancelled = true
                    failTask(id: tid, message: "已手动停止")
                } catch {
                    failTask(id: tid, message: error.localizedDescription)
                }
            }

            await pickerService.deleteSession(id: sessionId, accessToken: token)
            libraryStore.reloadAlbums()
            libraryStore.reloadAssets()
            statusBannerMessage = cancelled ? "已停止剩余下载任务" : "已完成 \(items.count) 项 Google Photos 导入"
        } catch is CancellationError {
            statusBannerMessage = "已停止下载"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Local / ZIP / Takeout Import (Preview + Confirm)

    func openGooglePhotosWeb() {
        if let url = URL(string: "https://photos.google.com") {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
    }

    func importLocalURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if isImporting {
            errorMessage = "当前有正在进行的导入任务，请先等待完成或点停止"
            return
        }
        errorMessage = nil
        statusBannerMessage = "正在扫描所选文件，请稍候确认…"
        Task {
            await prepareLocalImportPreview(urls: urls)
        }
    }

    private func prepareLocalImportPreview(urls: [URL]) async {
        isScanningFiles = true
        defer { isScanningFiles = false }

        if let stale = pendingImportBatch {
            try? FileManager.default.removeItem(at: stale.extractRoot)
            pendingImportBatch = nil
        }

        let workRoot = workingDirectoryURL()
        let extractRoot = workRoot.appendingPathComponent("extract_\(UUID().uuidString)")

        do {
            let discovered = try await ImportPipeline.discoverUnits(
                from: urls,
                extractionRoot: extractRoot,
                parseTakeoutJSON: parseTakeoutJSON
            )
            if discovered.units.isEmpty {
                try? FileManager.default.removeItem(at: extractRoot)
                statusBannerMessage = nil
                errorMessage = "所选文件里没有找到可识别的照片、实况或视频"
                return
            }

            let selections = discovered.units.map { PendingImportSelection(unit: $0, isSelected: true) }
            statusBannerMessage = nil
            pendingImportBatch = PendingLocalImportBatch(
                sourceKind: discovered.sourceKind,
                extractRoot: extractRoot,
                items: selections
            )
        } catch {
            try? FileManager.default.removeItem(at: extractRoot)
            statusBannerMessage = nil
            errorMessage = error.localizedDescription
        }
    }

    func togglePendingSelection(id: UUID) {
        guard var batch = pendingImportBatch,
              let idx = batch.items.firstIndex(where: { $0.id == id }) else {
            return
        }
        batch.items[idx].isSelected.toggle()
        pendingImportBatch = batch
    }

    func setAllPendingSelections(_ selected: Bool) {
        guard var batch = pendingImportBatch else { return }
        for idx in batch.items.indices {
            batch.items[idx].isSelected = selected
        }
        pendingImportBatch = batch
    }

    func cancelPendingImport() {
        if let batch = pendingImportBatch {
            try? FileManager.default.removeItem(at: batch.extractRoot)
        }
        pendingImportBatch = nil
        statusBannerMessage = "已取消导入，未写入系统相册"
    }

    func confirmPendingImport() {
        guard let batch = pendingImportBatch else { return }
        let selectedUnits = batch.items.filter(\.isSelected).map(\.unit)
        let sourceKind = batch.sourceKind
        let extractRoot = batch.extractRoot
        pendingImportBatch = nil

        guard !selectedUnits.isEmpty else {
            try? FileManager.default.removeItem(at: extractRoot)
            statusBannerMessage = "未勾选任何项目，已取消"
            return
        }

        activeImportJobTask?.cancel()
        activeImportJobTask = Task {
            await runConfirmedLocalImport(units: selectedUnits, sourceKind: sourceKind, extractRoot: extractRoot)
        }
    }

    func cancelOngoingImport() {
        activeImportJobTask?.cancel()
        for idx in tasks.indices {
            let st = tasks[idx].status
            if st == .queued || st == .downloading || st == .assembling || st == .saving {
                tasks[idx].status = .failed
                tasks[idx].progress = 0
                tasks[idx].detailMessage = "已手动停止"
            }
        }
        persistTasks()
        isImporting = false
        statusBannerMessage = "已停止当前导入任务"
    }

    private func runConfirmedLocalImport(
        units: [DiscoveredImportUnit],
        sourceKind: MediaSourceKind,
        extractRoot: URL
    ) async {
        isImporting = true
        errorMessage = nil
        statusBannerMessage = nil
        let workRoot = workingDirectoryURL()
        defer {
            try? FileManager.default.removeItem(at: extractRoot)
            isImporting = false
        }

        var mappedIDs: [(DiscoveredImportUnit, UUID)] = []
        for unit in units {
            let initialFmt: MotionFormatDetected
            switch unit.kind {
            case .appleLivePair: initialFmt = .appleLivePhoto
            case .singleImage: initialFmt = .stillPhoto
            case .singleVideo: initialFmt = .standaloneVideo
            }
            let record = ImportTaskRecord(
                id: UUID(),
                title: unit.title,
                source: sourceKind,
                detectedFormat: initialFmt,
                status: .queued,
                progress: 0.05,
                detailMessage: "等待处理",
                preservedEXIF: false,
                preservedGPS: false,
                savedAsLivePhoto: false,
                savedAssetIdentifier: nil,
                createdAt: Date()
            )
            insertTask(record)
            mappedIDs.append((unit, record.id))
        }

        let archiveAlbum = archiveToLiveTakeAlbum
        let saveLib = saveToSystemLibrary

        // Bounded concurrency (max 2) with cooperative cancellation
        var iterator = mappedIDs.makeIterator()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<2 {
                if Task.isCancelled { break }
                if let next = iterator.next() {
                    group.addTask {
                        await self.processSingleLocalUnit(
                            unit: next.0,
                            taskID: next.1,
                            archiveAlbum: archiveAlbum,
                            saveLib: saveLib,
                            workRoot: workRoot
                        )
                    }
                }
            }
            while await group.next() != nil {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                if let next = iterator.next() {
                    group.addTask {
                        await self.processSingleLocalUnit(
                            unit: next.0,
                            taskID: next.1,
                            archiveAlbum: archiveAlbum,
                            saveLib: saveLib,
                            workRoot: workRoot
                        )
                    }
                }
            }
        }

        for pair in mappedIDs {
            if let idx = tasks.firstIndex(where: { $0.id == pair.1 }),
               tasks[idx].status == .queued {
                failTask(id: pair.1, message: "已手动停止")
            }
        }

        libraryStore.reloadAlbums()
        libraryStore.reloadAssets()
        statusBannerMessage = Task.isCancelled ? "已停止导入任务" : "已处理 \(units.count) 项媒体资源"
    }

    private func processSingleLocalUnit(
        unit: DiscoveredImportUnit,
        taskID: UUID,
        archiveAlbum: Bool,
        saveLib: Bool,
        workRoot: URL
    ) async {
        if Task.isCancelled {
            failTask(id: taskID, message: "已手动停止")
            return
        }
        do {
            let outcome = try await ImportPipeline.processAndSaveUnit(
                unit,
                archiveIntoLiveTakeAlbum: archiveAlbum,
                saveToSystemLibrary: saveLib,
                workingRoot: workRoot
            ) { [weak self] fmt, st, prog, msg in
                Task { @MainActor in
                    self?.updateTask(id: taskID, format: fmt, status: st, progress: prog, message: msg)
                }
            }
            completeTask(
                id: taskID,
                format: outcome.format,
                preservedEXIF: outcome.preservedEXIF,
                preservedGPS: outcome.preservedGPS,
                savedAsLive: outcome.savedAsLive,
                assetID: outcome.assetID
            )
        } catch is CancellationError {
            failTask(id: taskID, message: "已手动停止")
        } catch {
            failTask(id: taskID, message: error.localizedDescription)
        }
    }

    // MARK: - Task Management & Cache

    func openSavedAssetInLibrary(localIdentifier: String) {
        libraryStore.reloadAssets()
        pendingInspectAssetID = localIdentifier
        selectedTab = .library
    }

    func clearCompletedHistory() {
        tasks.removeAll { $0.status == .completed || $0.status == .failed }
        persistTasks()
    }

    func clearTemporaryCache() -> String {
        let root = workingDirectoryURL()
        let size = directorySize(at: root)
        try? FileManager.default.removeItem(at: root)
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    func currentCacheSizeFormatted() -> String {
        let size = directorySize(at: workingDirectoryURL())
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    private func insertTask(_ record: ImportTaskRecord) {
        tasks.insert(record, at: 0)
        if tasks.count > 120 {
            tasks = Array(tasks.prefix(120))
        }
        persistTasks()
    }

    private func updateTask(
        id: UUID,
        format: MotionFormatDetected,
        status: ImportTaskRecord.ImportStatus,
        progress: Double,
        message: String
    ) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].detectedFormat = format
        tasks[idx].status = status
        tasks[idx].progress = progress
        tasks[idx].detailMessage = message
    }

    private func completeTask(
        id: UUID,
        format: MotionFormatDetected,
        preservedEXIF: Bool,
        preservedGPS: Bool,
        savedAsLive: Bool,
        assetID: String?,
        customMessage: String? = nil
    ) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].detectedFormat = format
        tasks[idx].status = .completed
        tasks[idx].progress = 1.0
        tasks[idx].preservedEXIF = preservedEXIF
        tasks[idx].preservedGPS = preservedGPS
        tasks[idx].savedAsLivePhoto = savedAsLive
        tasks[idx].savedAssetIdentifier = assetID
        if let customMessage, !customMessage.isEmpty {
            tasks[idx].detailMessage = customMessage
        } else {
            tasks[idx].detailMessage = savedAsLive ? "已作为原生 Live Photo 存入相册" : "已保留原图参数存入相册"
        }
        persistTasks()
    }

    private func failTask(id: UUID, message: String) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].status = .failed
        tasks[idx].progress = 0
        tasks[idx].detailMessage = message
        persistTasks()
    }

    private func persistTasks() {
        let finished = tasks.filter { $0.status == .completed || $0.status == .failed }
        if let data = try? JSONEncoder().encode(Array(finished.prefix(60))) {
            UserDefaults.standard.set(data, forKey: Keys.taskHistory)
        }
    }

    private func loadSavedTasks() {
        guard let data = UserDefaults.standard.data(forKey: Keys.taskHistory),
              let decoded = try? JSONDecoder().decode([ImportTaskRecord].self, from: data) else {
            return
        }
        tasks = decoded
    }

    func openMetadataEditor(for asset: PHAsset) {
        editorTargetAssetID = asset.localIdentifier
        selectedTab = .editor
    }

    private func workingDirectoryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("LiveTakeWork", isDirectory: true)
    }

    private func directorySize(at url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
        return total
    }
}

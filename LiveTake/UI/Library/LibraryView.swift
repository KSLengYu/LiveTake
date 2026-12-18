import SwiftUI
import Photos

struct LibraryView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        LibraryContentView(store: appState.libraryStore, sizeClass: sizeClass)
    }
}

private struct LibraryContentView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var store: PhotoLibraryStore
    let sizeClass: UserInterfaceSizeClass?

    @State private var selectedAsset: PHAsset?
    @State private var isSelecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var showBatchDeleteConfirm = false
    @State private var scrollProgress: Double = 0
    @State private var isScrubbingTimeline = false
    @State private var showTimelineBubble = false
    @State private var timelineHideTask: Task<Void, Never>?

    private var shouldShowTimelineScrubber: Bool {
        !isSelecting
            && !(store.selectedFilter == .byDevice && store.selectedDeviceName == nil)
            && store.assets.count >= 24
    }

    private var columnCount: Int {
        sizeClass == .regular ? 5 : 3
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: DesignTokens.gridSpacing), count: columnCount)
    }

    private var thumbnailPixelSize: CGFloat {
        let scale = UIScreen.main.scale
        let screenW = UIScreen.main.bounds.width
        let cellPt = (screenW - DesignTokens.gridSpacing * CGFloat(max(1, columnCount - 1))) / CGFloat(columnCount)
        return max(180, (cellPt * scale).rounded())
    }

    private var selectedAssets: [PHAsset] {
        store.assets.filter { selectedIDs.contains($0.localIdentifier) }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch store.authorizationStatus {
                case .authorized, .limited:
                    authorizedContent
                case .notDetermined:
                    permissionPromptView
                case .denied, .restricted:
                    permissionDeniedView
                @unknown default:
                    permissionPromptView
                }
            }
            .navigationTitle(currentTitle)
            .navigationBarTitleDisplayMode(.large)
            .toolbar((isSelecting || selectedAsset != nil) ? .hidden : .visible, for: .tabBar)
            .toolbar {
                if store.authorizationStatus == .authorized || store.authorizationStatus == .limited {
                    if isSelecting {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(selectedIDs.count == store.assets.count && !store.assets.isEmpty ? "全不选" : "全选") {
                                if selectedIDs.count == store.assets.count {
                                    selectedIDs.removeAll()
                                } else {
                                    selectedIDs = Set(store.assets.map(\.localIdentifier))
                                }
                            }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("取消") {
                                isSelecting = false
                                selectedIDs.removeAll()
                            }
                        }
                        ToolbarItemGroup(placement: .bottomBar) {
                            Button {
                                let targets = selectedAssets
                                Task {
                                    try? await store.setFavorite(targets, isFavorite: true)
                                    isSelecting = false
                                    selectedIDs.removeAll()
                                }
                            } label: {
                                Image(systemName: "heart")
                            }
                            .disabled(selectedIDs.isEmpty)
                            .accessibilityLabel("收藏所选照片")

                            Spacer()

                            Text(selectedIDs.isEmpty ? "选择项目" : "已选 \(selectedIDs.count) 项")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)

                            Spacer()

                            Button(role: .destructive) {
                                showBatchDeleteConfirm = true
                            } label: {
                                Image(systemName: "trash")
                            }
                            .disabled(selectedIDs.isEmpty)
                            .accessibilityLabel("删除所选照片")
                        }
                    } else {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                isSelecting = true
                                selectedIDs.removeAll()
                            } label: {
                                Image(systemName: "checkmark.circle")
                            }
                            .disabled(store.assets.isEmpty)
                            .accessibilityLabel("选择照片")
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            albumMenu
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                appState.selectedTab = .importHub
                            } label: {
                                Image(systemName: "plus")
                            }
                            .accessibilityLabel("导入照片或实况")
                        }
                    }
                }
            }
            .confirmationDialog(
                "确定从系统相册删除这 \(selectedIDs.count) 项吗？",
                isPresented: $showBatchDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("删除 \(selectedIDs.count) 项", role: .destructive) {
                    let targets = selectedAssets
                    Task {
                        try? await store.deleteAssets(targets)
                        isSelecting = false
                        selectedIDs.removeAll()
                    }
                }
                Button("取消", role: .cancel) {}
            }
            .navigationDestination(item: $selectedAsset) { asset in
                PhotoDetailView(asset: asset, store: store)
            }
            .onChange(of: appState.pendingInspectAssetID) { _, newID in
                guard let newID, let asset = store.asset(withLocalIdentifier: newID) else { return }
                selectedAsset = asset
                appState.pendingInspectAssetID = nil
            }
        }
    }

    private var currentTitle: String {
        if let albumID = store.selectedAlbumIdentifier,
           let album = store.userAlbums.first(where: { $0.localIdentifier == albumID }) {
            return album.localizedTitle ?? "相册"
        }
        return "相册"
    }

    private var authorizedContent: some View {
        GeometryReader { outerGeo in
            ScrollViewReader { scrollProxy in
                ZStack(alignment: .trailing) {
                    ScrollView {
                        VStack(spacing: 10) {
                            Picker("筛选照片类型", selection: $store.selectedFilter) {
                                ForEach(LibraryFilter.allCases) { filter in
                                    Text(filter.rawValue).tag(filter)
                                }
                            }
                            .pickerStyle(.segmented)
                            .padding(.horizontal, 16)
                            .padding(.top, 4)
                            .onChange(of: store.selectedFilter) { _, newFilter in
                                isSelecting = false
                                selectedIDs.removeAll()
                                store.selectedDeviceName = nil
                                resetTimelineScrubber()
                                if newFilter == .byDevice {
                                    store.startDeviceIndexingIfNeeded()
                                }
                                store.reloadAssets()
                            }

                            if store.selectedFilter == .byDevice && store.selectedDeviceName == nil {
                                deviceCategoriesSection
                            } else {
                                if store.selectedFilter == .byDevice, let deviceName = store.selectedDeviceName {
                                    selectedDeviceHeader(deviceName: deviceName)
                                }

                                if store.assets.isEmpty {
                                    ContentUnavailableView {
                                        Label(emptyTitle, systemImage: "photo.on.rectangle.angled")
                                    } description: {
                                        Text(emptyDescription)
                                    } actions: {
                                        Button("前往导入") {
                                            appState.selectedTab = .importHub
                                        }
                                        .buttonStyle(.borderedProminent)
                                    }
                                    .padding(.top, 48)
                                } else {
                                    let px = thumbnailPixelSize
                                    LazyVGrid(columns: columns, spacing: DesignTokens.gridSpacing) {
                                        ForEach(store.assets, id: \.localIdentifier) { asset in
                                            let id = asset.localIdentifier
                                            PhotoGridCell(
                                                asset: asset,
                                                store: store,
                                                targetPixelSize: px,
                                                isSelecting: isSelecting,
                                                isSelected: selectedIDs.contains(id)
                                            )
                                            .equatable()
                                            .id(id)
                                            .onTapGesture {
                                                if isSelecting {
                                                    if selectedIDs.contains(id) {
                                                        selectedIDs.remove(id)
                                                    } else {
                                                        selectedIDs.insert(id)
                                                    }
                                                } else {
                                                    selectedAsset = asset
                                                }
                                            }
                                            .contextMenu {
                                                Button {
                                                    selectedAsset = asset
                                                } label: {
                                                    Label("查看详情与 EXIF", systemImage: "info.circle")
                                                }
                                                Button {
                                                    Task { try? await store.toggleFavorite(asset) }
                                                } label: {
                                                    Label(asset.isFavorite ? "取消收藏" : "收藏", systemImage: asset.isFavorite ? "heart.slash" : "heart")
                                                }
                                                Button {
                                                    isSelecting = true
                                                    selectedIDs.insert(id)
                                                } label: {
                                                    Label("多选管理", systemImage: "checkmark.circle")
                                                }
                                            }
                                        }
                                    }
                                    .overlay {
                                        if isSelecting && !store.assets.isEmpty {
                                            GridDragSelectOverlay(
                                                assetIDs: store.assets.map(\.localIdentifier),
                                                columns: columnCount,
                                                spacing: DesignTokens.gridSpacing,
                                                selectedIDs: $selectedIDs
                                            )
                                        }
                                    }
                                    .onAppear {
                                        let pxSize = CGSize(width: px, height: px)
                                        store.preheatThumbnails(for: Array(store.assets.prefix(60)), targetSize: pxSize)
                                    }
                                }
                            }
                        }
                        .background(
                            GeometryReader { contentGeo in
                                Color.clear.preference(
                                    key: LibraryScrollFrameKey.self,
                                    value: contentGeo.frame(in: .named("libraryScroll"))
                                )
                            }
                        )
                    }
                    .scrollIndicators(shouldShowTimelineScrubber ? .hidden : .automatic)
                    .refreshable {
                        store.reloadAlbums()
                        if store.selectedFilter == .byDevice {
                            store.startDeviceIndexingIfNeeded(force: true)
                        }
                        store.reloadAssets()
                    }
                    .onPreferenceChange(LibraryScrollFrameKey.self) { contentFrame in
                        guard !isScrubbingTimeline && shouldShowTimelineScrubber else { return }
                        let newProgress = TimelineScrubberMath.scrollProgress(
                            contentMinY: contentFrame.minY,
                            contentHeight: contentFrame.height,
                            viewportHeight: outerGeo.size.height
                        )
                        if abs(newProgress - scrollProgress) > 0.002 {
                            scrollProgress = newProgress
                            showTimelineBubble = true
                            scheduleTimelineBubbleHide(delaySeconds: 1.4)
                        }
                    }

                    if shouldShowTimelineScrubber {
                        TimelineScrubberOverlay(
                            assets: store.assets,
                            columns: columnCount,
                            progress: $scrollProgress,
                            isScrubbing: $isScrubbingTimeline,
                            isShowingBubble: showTimelineBubble,
                            onScrubToIndex: { index in
                                guard store.assets.indices.contains(index) else { return }
                                scrollProxy.scrollTo(store.assets[index].localIdentifier, anchor: .top)
                            },
                            onScrubEnded: { finalIndex in
                                showTimelineBubble = true
                                scheduleTimelineBubbleHide(delaySeconds: 1.2)
                                guard !store.assets.isEmpty else { return }
                                let clamped = min(store.assets.count - 1, max(0, finalIndex))
                                let lower = max(0, clamped - 9)
                                let upper = min(store.assets.count, clamped + 45)
                                let px = thumbnailPixelSize
                                store.preheatThumbnails(
                                    for: Array(store.assets[lower..<upper]),
                                    targetSize: CGSize(width: px, height: px)
                                )
                            }
                        )
                    }
                }
                .coordinateSpace(name: "libraryScroll")
            }
        }
    }

    private func resetTimelineScrubber() {
        timelineHideTask?.cancel()
        timelineHideTask = nil
        scrollProgress = 0
        isScrubbingTimeline = false
        showTimelineBubble = false
    }

    private func scheduleTimelineBubbleHide(delaySeconds: Double) {
        timelineHideTask?.cancel()
        timelineHideTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard !Task.isCancelled, !isScrubbingTimeline else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                showTimelineBubble = false
            }
        }
    }

    @ViewBuilder
    private var deviceCategoriesSection: some View {
        VStack(spacing: 12) {
            if store.isIndexingDevices {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在识别拍摄设备 (\(store.deviceIndexProgress.completed)/\(store.deviceIndexProgress.total))…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                }
                .padding(.horizontal, 16)
            } else if !store.deviceBuckets.isEmpty {
                HStack {
                    Text("共 \(store.deviceBuckets.count) 类设备")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        store.startDeviceIndexingIfNeeded(force: true)
                    } label: {
                        Label("重新扫描", systemImage: "arrow.clockwise")
                            .font(.caption)
                    }
                }
                .padding(.horizontal, 16)
            }

            if store.deviceBuckets.isEmpty && !store.isIndexingDevices {
                ContentUnavailableView {
                    Label("暂无设备分类数据", systemImage: "camera.viewfinder")
                } description: {
                    Text("点击下方按钮扫描相册中的照片与视频，自动按具体相机和手机型号归类。")
                } actions: {
                    Button("开始扫描设备") {
                        store.startDeviceIndexingIfNeeded(force: true)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 40)
            } else {
                let cardColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: sizeClass == .regular ? 4 : 2)
                LazyVGrid(columns: cardColumns, spacing: 12) {
                    ForEach(store.deviceBuckets) { bucket in
                        Button {
                            isSelecting = false
                            selectedIDs.removeAll()
                            store.selectedDeviceName = bucket.device.displayName
                            resetTimelineScrubber()
                            store.reloadAssets()
                        } label: {
                            DeviceBucketCard(
                                bucket: bucket,
                                store: store,
                                iconStyle: appState.deviceIconStyle
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .onAppear {
            if store.deviceBuckets.isEmpty && !store.isIndexingDevices {
                store.startDeviceIndexingIfNeeded()
            }
        }
    }

    private func selectedDeviceHeader(deviceName: String) -> some View {
        let bucket = store.deviceBuckets.first(where: { $0.device.displayName == deviceName })
        let device = bucket?.device ?? CameraDeviceCatalog.normalize(make: nil, model: deviceName)
        return HStack(spacing: 10) {
            DeviceBadgeView(device: device, style: appState.deviceIconStyle, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(store.assets.count) 项")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer()
            Button {
                isSelecting = false
                selectedIDs.removeAll()
                store.selectedDeviceName = nil
                resetTimelineScrubber()
                store.reloadAssets()
            } label: {
                Label("全部设备", systemImage: "chevron.left")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var albumMenu: some View {
        Menu {
            Button {
                store.selectedAlbumIdentifier = nil
                store.selectedDeviceName = nil
                resetTimelineScrubber()
                store.reloadAssets()
            } label: {
                Label("所有照片", systemImage: store.selectedAlbumIdentifier == nil ? "checkmark" : "photo.stack")
            }

            if !store.userAlbums.isEmpty {
                Divider()
                ForEach(store.userAlbums, id: \.localIdentifier) { album in
                    Button {
                        store.selectedAlbumIdentifier = album.localIdentifier
                        store.selectedDeviceName = nil
                        store.selectedFilter = .all
                        resetTimelineScrubber()
                        store.reloadAssets()
                    } label: {
                        Label(
                            album.localizedTitle ?? "未命名相簿",
                            systemImage: store.selectedAlbumIdentifier == album.localIdentifier ? "checkmark" : "rectangle.stack"
                        )
                    }
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease.circle")
        }
        .accessibilityLabel("切换相簿")
    }

    private var permissionPromptView: some View {
        ContentUnavailableView {
            Label("访问系统照片图库", systemImage: "photo.badge.plus")
        } description: {
            Text("授予图库权限后，可直接在 LiveTake 中浏览实况照片、查看相机 EXIF 参数并保存 Google Photos 下载内容。")
        } actions: {
            Button("允许访问相册") {
                Task { await store.requestAccessAndLoad() }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var permissionDeniedView: some View {
        ContentUnavailableView {
            Label("相册权限未开启", systemImage: "lock.shield")
        } description: {
            Text("请在系统设置中允许 LiveTake 访问“照片”，以便读取和保存实况照片。")
        } actions: {
            Button("打开系统设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var emptyTitle: String {
        switch store.selectedFilter {
        case .importedByApp: return "暂无 LiveTake 导入内容"
        case .livePhotos: return "暂无实况照片"
        case .videos: return "暂无视频"
        case .byDevice: return "该设备暂无内容"
        case .all: return "相册暂无内容"
        }
    }

    private var emptyDescription: String {
        switch store.selectedFilter {
        case .importedByApp:
            return "从“导入”页下载 Google Photos 或导入实况压缩包后，会自动归档到这里。"
        default:
            return "试试切换筛选条件，或从“导入”页添加 Google Photos 照片。"
        }
    }
}

private struct LibraryScrollFrameKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

private struct DeviceBucketCard: View {
    let bucket: DeviceCategoryBucket
    let store: PhotoLibraryStore
    let iconStyle: DeviceIconStyle

    @State private var coverImage: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color(.secondarySystemFill)
                .aspectRatio(1.35, contentMode: .fit)
                .overlay {
                    if let coverImage {
                        Image(uiImage: coverImage)
                            .resizable()
                            .scaledToFill()
                    } else {
                        DeviceBadgeView(device: bucket.device, style: iconStyle, size: 56)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 8) {
                DeviceBadgeView(device: bucket.device, style: iconStyle, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(bucket.device.displayName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(bucket.count) 项")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(DesignTokens.secondarySurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear {
            guard coverImage == nil, let coverID = bucket.coverAssetID else { return }
            if let cached = store.cachedThumbnail(for: coverID) {
                coverImage = cached
                return
            }
            if let asset = store.asset(withLocalIdentifier: coverID) {
                store.requestThumbnail(for: asset, targetSize: CGSize(width: 320, height: 240)) { img in
                    if let img {
                        coverImage = img
                    }
                }
            }
        }
    }
}

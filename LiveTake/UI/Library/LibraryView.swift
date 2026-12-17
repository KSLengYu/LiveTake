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

    private var columnCount: Int {
        sizeClass == .regular ? 5 : 3
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: DesignTokens.gridSpacing), count: columnCount)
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
                .onChange(of: store.selectedFilter) { _, _ in
                    isSelecting = false
                    selectedIDs.removeAll()
                    store.reloadAssets()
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
                    LazyVGrid(columns: columns, spacing: DesignTokens.gridSpacing) {
                        ForEach(store.assets, id: \.localIdentifier) { asset in
                            let id = asset.localIdentifier
                            PhotoGridCell(
                                asset: asset,
                                store: store,
                                isSelecting: isSelecting,
                                isSelected: selectedIDs.contains(id)
                            )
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
                }
            }
        }
        .refreshable {
            store.reloadAlbums()
            store.reloadAssets()
        }
    }

    private var albumMenu: some View {
        Menu {
            Button {
                store.selectedAlbumIdentifier = nil
                store.reloadAssets()
            } label: {
                Label("所有照片", systemImage: store.selectedAlbumIdentifier == nil ? "checkmark" : "photo.stack")
            }

            if !store.userAlbums.isEmpty {
                Divider()
                ForEach(store.userAlbums, id: \.localIdentifier) { album in
                    Button {
                        store.selectedAlbumIdentifier = album.localIdentifier
                        store.selectedFilter = .all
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

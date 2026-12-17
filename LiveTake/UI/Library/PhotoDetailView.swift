import SwiftUI
import Photos
import AVKit

struct PhotoDetailView: View {
    let asset: PHAsset
    @ObservedObject var store: PhotoLibraryStore
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var livePhoto: PHLivePhoto?
    @State private var stillImage: UIImage?
    @State private var videoPlayer: AVPlayer?
    @State private var exifSummary: EXIFSummary?
    @State private var isPlayingLive = false
    @State private var showInspector = false
    @State private var showDeleteConfirm = false
    @State private var shareImage: UIImage?
    @State private var zoomScale: CGFloat = 1.0
    @State private var committedZoomScale: CGFloat = 1.0
    @State private var isFavorite: Bool

    init(asset: PHAsset, store: PhotoLibraryStore) {
        self.asset = asset
        self.store = store
        _isFavorite = State(initialValue: asset.isFavorite)
    }

    private var isLive: Bool {
        asset.mediaSubtypes.contains(.photoLive)
    }

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()

            GeometryReader { proxy in
                mediaStage
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
            }

            if zoomScale > 1.05 {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.85)) {
                                zoomScale = 1.0
                                committedZoomScale = 1.0
                            }
                        } label: {
                            Label("还原缩放", systemImage: "arrow.down.right.and.arrow.up.left")
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.regularMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(12)
                    }
                    Spacer()
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let exifSummary {
                Button {
                    showInspector = true
                } label: {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    DeviceBadgeView(
                                        device: exifSummary.normalizedDevice,
                                        style: appState.deviceIconStyle,
                                        size: 36
                                    )
                                    Text(exifSummary.cameraTitle)
                                        .font(.caption.weight(.medium))
                                        .lineLimit(2)
                                }
                                EXIFBadgeStrip(summary: exifSummary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            HStack(spacing: 10) {
                                DeviceBadgeView(
                                    device: exifSummary.normalizedDevice,
                                    style: appState.deviceIconStyle,
                                    size: 36
                                )
                                Text(exifSummary.cameraTitle)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                EXIFBadgeStrip(summary: exifSummary)
                            }
                        }
                    }
                    .frame(minHeight: DesignTokens.minTapTarget)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看完整相机与位置信息")
            }
        }
        .toolbar(.hidden, for: .tabBar)
        .navigationTitle(formattedHeaderDate)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 4) {
                    if isLive && livePhoto != nil {
                        Button {
                            isPlayingLive.toggle()
                        } label: {
                            Image(systemName: isPlayingLive ? "livephoto.play" : "livephoto")
                        }
                        .accessibilityLabel(isPlayingLive ? "停止播放实况" : "播放实况")
                    }

                    if asset.mediaType != .video {
                        Button {
                            appState.openMetadataEditor(for: asset)
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                        }
                        .accessibilityLabel("编辑 HEIF 与 EXIF 信息")
                    }

                    Button {
                        showInspector = true
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .accessibilityLabel("相机与 EXIF 详情")
                }
            }

            ToolbarItemGroup(placement: .bottomBar) {
                if let shareImage {
                    ShareLink(item: Image(uiImage: shareImage), preview: SharePreview("LiveTake 照片", image: Image(uiImage: shareImage))) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("分享照片")
                } else {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(.tertiary)
                }

                Spacer()

                Button {
                    Task {
                        try? await store.toggleFavorite(asset)
                        isFavorite.toggle()
                    }
                } label: {
                    Image(systemName: isFavorite ? "heart.fill" : "heart")
                        .foregroundStyle(isFavorite ? Color.accentColor : Color.primary)
                }
                .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")

                Spacer()

                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("从系统相册删除")
            }
        }
        .sheet(isPresented: $showInspector) {
            EXIFInspectorSheet(
                asset: asset,
                summary: exifSummary ?? EXIFSummary(
                    pixelWidth: asset.pixelWidth,
                    pixelHeight: asset.pixelHeight,
                    dateTaken: asset.creationDate,
                    isVideo: asset.mediaType == .video
                ),
                iconStyle: appState.deviceIconStyle,
                onEditMetadata: asset.mediaType != .video ? {
                    appState.openMetadataEditor(for: asset)
                } : nil
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .confirmationDialog("确定从系统相册删除此项目？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                Task {
                    try? await store.deleteAsset(asset)
                    dismiss()
                }
            }
            Button("取消", role: .cancel) {}
        }
        .task(id: asset.localIdentifier) {
            await loadMedia()
        }
        .onDisappear {
            videoPlayer?.pause()
        }
    }

    @ViewBuilder
    private var mediaStage: some View {
        if asset.mediaType == .video, let videoPlayer {
            VideoPlayer(player: videoPlayer)
                .ignoresSafeArea(edges: .horizontal)
        } else if isLive, let livePhoto {
            LivePhotoPlayerView(livePhoto: livePhoto, isPlaying: $isPlayingLive)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scaleEffect(zoomScale)
                .gesture(magnificationGesture)
                .simultaneousGesture(doubleTapZoomGesture)
                .overlay(alignment: .topLeading) {
                    if !isPlayingLive {
                        Label("长按播放实况", systemImage: "livephoto")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.regularMaterial, in: Capsule())
                            .padding(12)
                    }
                }
        } else if let stillImage {
            Image(uiImage: stillImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .scaleEffect(zoomScale)
                .gesture(magnificationGesture)
                .simultaneousGesture(doubleTapZoomGesture)
        } else {
            ProgressView("正在加载原图…")
        }
    }

    private var doubleTapZoomGesture: some Gesture {
        TapGesture(count: 2)
            .onEnded {
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)) {
                    if zoomScale > 1.1 {
                        zoomScale = 1.0
                        committedZoomScale = 1.0
                    } else {
                        zoomScale = 2.0
                        committedZoomScale = 2.0
                    }
                }
            }
    }

    private var magnificationGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                zoomScale = max(1.0, min(4.0, committedZoomScale * value.magnification))
            }
            .onEnded { _ in
                if zoomScale < 1.08 {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        zoomScale = 1.0
                        committedZoomScale = 1.0
                    }
                } else {
                    committedZoomScale = zoomScale
                }
            }
    }

    private var formattedHeaderDate: String {
        guard let date = exifSummary?.dateTaken ?? asset.creationDate else {
            return "照片详情"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func loadMedia() async {
        zoomScale = 1.0
        committedZoomScale = 1.0
        async let exifTask = store.inspectFullEXIF(for: asset)
        if asset.mediaType == .video {
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
                if let item {
                    Task { @MainActor in
                        self.videoPlayer = AVPlayer(playerItem: item)
                    }
                }
            }
        } else if isLive {
            let scale = UIScreen.main.scale
            let target = CGSize(width: 1400 * scale, height: 1400 * scale)
            let lp = await store.loadLivePhoto(for: asset, targetSize: target)
            self.livePhoto = lp
            let img = await store.loadFullImage(for: asset)
            self.stillImage = img
            self.shareImage = img
        } else {
            let img = await store.loadFullImage(for: asset)
            self.stillImage = img
            self.shareImage = img
        }
        self.exifSummary = await exifTask
    }
}

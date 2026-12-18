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
    @State private var shareVideoURL: URL?
    @State private var zoomScale: CGFloat = 1.0
    @State private var committedZoomScale: CGFloat = 1.0
    @State private var isFavorite: Bool
    @State private var headerDate: Date?

    init(asset: PHAsset, store: PhotoLibraryStore) {
        self.asset = asset
        self.store = store
        _isFavorite = State(initialValue: asset.isFavorite)
        _headerDate = State(initialValue: asset.creationDate)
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
            VStack(spacing: 10) {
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
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看完整相机与位置信息")
                }

                detailActionBar
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                let parts = Self.headerTitleParts(for: headerDate)
                VStack(spacing: 1) {
                    Text(parts.dateLine)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .lineLimit(1)
                    if let timeLine = parts.timeLine {
                        Text(timeLine)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                if isLive {
                    Button {
                        isPlayingLive.toggle()
                    } label: {
                        Image(systemName: isPlayingLive ? "livephoto.play" : "livephoto")
                    }
                    .disabled(livePhoto == nil)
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

    private var detailActionBar: some View {
        HStack {
            Group {
                if let shareImage {
                    ShareLink(
                        item: Image(uiImage: shareImage),
                        preview: SharePreview("LiveTake 照片", image: Image(uiImage: shareImage))
                    ) {
                        circleActionIcon("square.and.arrow.up", color: .primary)
                    }
                    .modifier(DetailCircleGlassButtonModifier(tint: .primary))
                    .accessibilityLabel("分享照片")
                } else if let shareVideoURL {
                    ShareLink(item: shareVideoURL) {
                        circleActionIcon("square.and.arrow.up", color: .primary)
                    }
                    .modifier(DetailCircleGlassButtonModifier(tint: .primary))
                    .accessibilityLabel("分享视频")
                } else {
                    Button {} label: {
                        circleActionIcon("square.and.arrow.up", color: Color.secondary.opacity(0.45))
                    }
                    .disabled(true)
                    .modifier(DetailCircleGlassButtonModifier(tint: .primary))
                    .accessibilityLabel("正在准备分享")
                }
            }

            Spacer()

            Button {
                Task {
                    try? await store.toggleFavorite(asset)
                    isFavorite.toggle()
                }
            } label: {
                circleActionIcon(
                    isFavorite ? "heart.fill" : "heart",
                    color: isFavorite ? Color.accentColor : Color.primary
                )
            }
            .modifier(DetailCircleGlassButtonModifier(tint: isFavorite ? Color.accentColor : .primary))
            .accessibilityLabel(isFavorite ? "取消收藏" : "收藏")

            Spacer()

            Button(role: .destructive) {
                showDeleteConfirm = true
            } label: {
                circleActionIcon("trash", color: .red)
            }
            .modifier(DetailCircleGlassButtonModifier(tint: .red))
            .accessibilityLabel("从系统相册删除")
        }
        .padding(.horizontal, 8)
    }

    private func circleActionIcon(_ systemName: String, color: Color) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 24, height: 24)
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

    nonisolated static func headerTitleParts(
        for date: Date?,
        calendar: Calendar = .current
    ) -> (dateLine: String, timeLine: String?) {
        guard let date else {
            return ("照片详情", nil)
        }
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        guard let year = comps.year,
              let month = comps.month,
              let day = comps.day,
              let hour = comps.hour,
              let minute = comps.minute else {
            return ("照片详情", nil)
        }
        let dateLine = "\(year)年\(month)月\(day)日"
        let timeLine = String(format: "%02d:%02d", hour, minute)
        return (dateLine, timeLine)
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
                    let urlAsset = item.asset as? AVURLAsset
                    Task { @MainActor in
                        self.videoPlayer = AVPlayer(playerItem: item)
                        self.shareVideoURL = urlAsset?.url
                    }
                }
            }
            let loadedExif = await exifTask
            if self.headerDate == nil, let dt = loadedExif.dateTaken {
                self.headerDate = dt
            }
            self.exifSummary = loadedExif
        } else if isLive {
            let scale = UIScreen.main.scale
            let target = CGSize(width: 1400 * scale, height: 1400 * scale)
            async let lpTask = store.loadLivePhoto(for: asset, targetSize: target)
            async let imgTask = store.loadFullImage(for: asset)
            let (lp, img, loadedExif) = await (lpTask, imgTask, exifTask)
            self.livePhoto = lp
            self.stillImage = img
            self.shareImage = img
            if self.headerDate == nil, let dt = loadedExif.dateTaken {
                self.headerDate = dt
            }
            self.exifSummary = loadedExif
        } else {
            async let imgTask = store.loadFullImage(for: asset)
            let (img, loadedExif) = await (imgTask, exifTask)
            self.stillImage = img
            self.shareImage = img
            if self.headerDate == nil, let dt = loadedExif.dateTaken {
                self.headerDate = dt
            }
            self.exifSummary = loadedExif
        }
    }
}

private struct DetailCircleGlassButtonModifier: ViewModifier {
    var tint: Color = .primary

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.large)
                .tint(tint)
        } else {
            content
                .buttonStyle(.plain)
                .frame(width: 46, height: 46)
                .background(.regularMaterial, in: Circle())
                .overlay(
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                )
                .contentShape(Circle())
                .shadow(color: Color.black.opacity(0.10), radius: 6, y: 2)
        }
    }
}

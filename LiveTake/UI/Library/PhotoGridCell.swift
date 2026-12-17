import SwiftUI
import Photos

struct PhotoGridCell: View, Equatable {
    let asset: PHAsset
    let store: PhotoLibraryStore
    let targetPixelSize: CGFloat
    var isSelecting: Bool = false
    var isSelected: Bool = false

    @State private var thumbnail: UIImage?
    @State private var requestID: PHImageRequestID = PHInvalidImageRequestID

    static func == (lhs: PhotoGridCell, rhs: PhotoGridCell) -> Bool {
        lhs.asset.localIdentifier == rhs.asset.localIdentifier
            && lhs.asset.isFavorite == rhs.asset.isFavorite
            && lhs.isSelecting == rhs.isSelecting
            && lhs.isSelected == rhs.isSelected
            && lhs.targetPixelSize == rhs.targetPixelSize
    }

    init(
        asset: PHAsset,
        store: PhotoLibraryStore,
        targetPixelSize: CGFloat = 240,
        isSelecting: Bool = false,
        isSelected: Bool = false
    ) {
        self.asset = asset
        self.store = store
        self.targetPixelSize = targetPixelSize
        self.isSelecting = isSelecting
        self.isSelected = isSelected
        _thumbnail = State(initialValue: store.cachedThumbnail(for: asset.localIdentifier))
    }

    private var isLive: Bool {
        asset.mediaSubtypes.contains(.photoLive)
    }

    var body: some View {
        Color(.secondarySystemFill)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .overlay {
                VStack {
                    HStack {
                        if isLive {
                            Image(systemName: "livephoto")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(3)
                                .background(Color.black.opacity(0.42), in: Circle())
                                .padding(5)
                        }
                        Spacer()
                        if asset.isFavorite {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(.white)
                                .padding(3)
                                .background(Color.black.opacity(0.42), in: Circle())
                                .padding(5)
                        }
                    }
                    Spacer()
                    HStack {
                        Spacer()
                        if isSelecting {
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? Color.accentColor : Color.white)
                                .background(
                                    Circle()
                                        .fill(isSelected ? Color.white : Color.black.opacity(0.28))
                                        .padding(2)
                                )
                                .padding(6)
                        } else if asset.mediaType == .video {
                            Text(formatDuration(asset.duration))
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .padding(4)
                        }
                    }
                }
            }
            .overlay {
                if isSelecting && isSelected {
                    Color.black.opacity(0.2)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onAppear {
                if thumbnail == nil, let cached = store.cachedThumbnail(for: asset.localIdentifier) {
                    thumbnail = cached
                    return
                }
                guard thumbnail == nil, requestID == PHInvalidImageRequestID else { return }
                let px = max(180, targetPixelSize)
                requestID = store.requestThumbnail(for: asset, targetSize: CGSize(width: px, height: px)) { img in
                    if let img {
                        self.thumbnail = img
                    }
                }
            }
            .onDisappear {
                if requestID != PHInvalidImageRequestID {
                    store.cancelThumbnailRequest(requestID)
                    requestID = PHInvalidImageRequestID
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityTitle)
            .accessibilityAddTraits(.isButton)
    }

    private var accessibilityTitle: String {
        if isLive { return "实况照片" }
        if asset.mediaType == .video { return "视频，时长 \(formatDuration(asset.duration))" }
        return "照片"
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

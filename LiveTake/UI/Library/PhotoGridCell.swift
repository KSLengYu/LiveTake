import SwiftUI
import Photos

struct PhotoGridCell: View {
    let asset: PHAsset
    @ObservedObject var store: PhotoLibraryStore
    var isSelecting: Bool = false
    var isSelected: Bool = false
    @State private var thumbnail: UIImage?

    private var isLive: Bool {
        asset.mediaSubtypes.contains(.photoLive)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomTrailing) {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.width)
                        .clipped()
                } else {
                    Rectangle()
                        .fill(Color(.secondarySystemFill))
                        .frame(width: geo.size.width, height: geo.size.width)
                }

                // Subtle corner badges
                VStack {
                    HStack {
                        if isLive {
                            Image(systemName: "livephoto")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.6), radius: 2, x: 0, y: 1)
                                .padding(5)
                        }
                        Spacer()
                        if asset.isFavorite {
                            Image(systemName: "heart.fill")
                                .font(.caption2)
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.6), radius: 2, x: 0, y: 1)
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
                                        .fill(isSelected ? Color.white : Color.black.opacity(0.25))
                                        .padding(2)
                                )
                                .shadow(color: .black.opacity(0.35), radius: 2, x: 0, y: 1)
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

                if isSelecting && isSelected {
                    Color.black.opacity(0.2)
                        .allowsHitTesting(false)
                }
            }
            .onAppear {
                guard thumbnail == nil else { return }
                let scale = UIScreen.main.scale
                let px = max(200, geo.size.width * scale)
                store.requestThumbnail(for: asset, targetSize: CGSize(width: px, height: px)) { img in
                    self.thumbnail = img
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .contentShape(Rectangle())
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

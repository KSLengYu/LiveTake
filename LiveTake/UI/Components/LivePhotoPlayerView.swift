import SwiftUI
import Photos
import PhotosUI

final class BoundedLivePhotoView: PHLivePhotoView {
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }
}

struct LivePhotoPlayerView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    @Binding var isPlaying: Bool

    func makeUIView(context: Context) -> BoundedLivePhotoView {
        let view = BoundedLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.clipsToBounds = true
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.delegate = context.coordinator
        view.livePhoto = livePhoto
        return view
    }

    func updateUIView(_ uiView: BoundedLivePhotoView, context: Context) {
        if uiView.livePhoto !== livePhoto {
            uiView.livePhoto = livePhoto
        }
        if isPlaying != context.coordinator.lastAppliedPlaying {
            context.coordinator.lastAppliedPlaying = isPlaying
            if isPlaying && !context.coordinator.currentlyPlaying {
                uiView.startPlayback(with: .full)
            } else if !isPlaying && context.coordinator.currentlyPlaying {
                uiView.stopPlayback()
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: BoundedLivePhotoView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(isPlaying: $isPlaying)
    }

    final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        @Binding var isPlaying: Bool
        var currentlyPlaying = false
        var lastAppliedPlaying = false

        init(isPlaying: Binding<Bool>) {
            _isPlaying = isPlaying
        }

        func livePhotoView(_ livePhotoView: PHLivePhotoView, willBeginPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            currentlyPlaying = true
            lastAppliedPlaying = true
            DispatchQueue.main.async {
                self.isPlaying = true
            }
        }

        func livePhotoView(_ livePhotoView: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            currentlyPlaying = false
            lastAppliedPlaying = false
            DispatchQueue.main.async {
                self.isPlaying = false
            }
        }
    }
}

import SwiftUI
import Photos
import PhotosUI

struct LivePhotoPlayerView: UIViewRepresentable {
    let livePhoto: PHLivePhoto
    @Binding var isPlaying: Bool

    func makeUIView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.contentMode = .scaleAspectFit
        view.delegate = context.coordinator
        view.livePhoto = livePhoto
        return view
    }

    func updateUIView(_ uiView: PHLivePhotoView, context: Context) {
        if uiView.livePhoto !== livePhoto {
            uiView.livePhoto = livePhoto
        }
        if isPlaying && !context.coordinator.currentlyPlaying {
            uiView.startPlayback(with: .full)
        } else if !isPlaying && context.coordinator.currentlyPlaying {
            uiView.stopPlayback()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(isPlaying: $isPlaying)
    }

    final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        @Binding var isPlaying: Bool
        var currentlyPlaying = false

        init(isPlaying: Binding<Bool>) {
            _isPlaying = isPlaying
        }

        func livePhotoView(_ livePhotoView: PHLivePhotoView, willBeginPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            currentlyPlaying = true
            DispatchQueue.main.async {
                self.isPlaying = true
            }
        }

        func livePhotoView(_ livePhotoView: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            currentlyPlaying = false
            DispatchQueue.main.async {
                self.isPlaying = false
            }
        }
    }
}

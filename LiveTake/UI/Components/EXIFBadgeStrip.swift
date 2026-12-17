import SwiftUI

struct EXIFBadgeStrip: View {
    let summary: EXIFSummary

    private var chips: [String] {
        var list: [String] = []
        if summary.isVideo {
            if let codec = summary.shortVideoCodec { list.append(codec) }
            if let res = summary.formattedResolutionTag { list.append(res) }
            if let fps = summary.formattedFrameRate { list.append(fps) }
            if let dur = summary.formattedDuration { list.append(dur) }
        } else {
            if let focal = summary.formattedFocalLength { list.append(focal) }
            if let aperture = summary.formattedAperture { list.append(aperture) }
            if let shutter = summary.formattedShutter { list.append(shutter) }
            if let iso = summary.formattedISO { list.append(iso) }
        }
        return list
    }

    var body: some View {
        if !chips.isEmpty {
            HStack(spacing: 8) {
                ForEach(chips, id: \.self) { chip in
                    Text(chip)
                        .font(.caption.monospacedDigit())
                        .fontWeight(.medium)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("拍摄参数 " + chips.joined(separator: " "))
        }
    }
}

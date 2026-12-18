import SwiftUI
import Photos
import UIKit

enum TimelineScrubberMath {
    static func rowStartIndex(forProgress progress: Double, count: Int, columns: Int) -> Int {
        guard count > 0 else { return 0 }
        let clamped = min(1.0, max(0.0, progress))
        let cols = max(1, columns)
        let totalRows = max(1, (count + cols - 1) / cols)
        let row = Int((clamped * Double(totalRows - 1)).rounded())
        return min(count - 1, max(0, row * cols))
    }

    static func assetIndex(forProgress progress: Double, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let clamped = min(1.0, max(0.0, progress))
        return min(count - 1, max(0, Int((clamped * Double(count - 1)).rounded())))
    }

    static func scrollProgress(contentMinY: CGFloat, contentHeight: CGFloat, viewportHeight: CGFloat) -> Double {
        let maxScroll = contentHeight - viewportHeight
        guard maxScroll > 1 else { return 0 }
        return min(1.0, max(0.0, Double(-contentMinY / maxScroll)))
    }

    static func formattedBubbleText(
        for date: Date?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (primary: String, secondary: String?) {
        guard let date else {
            return ("未知日期", nil)
        }
        if calendar.isDate(date, inSameDayAs: now) {
            return ("今天", timeFormatter.string(from: date))
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return ("昨天", timeFormatter.string(from: date))
        }
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        if let year = comps.year, let month = comps.month, let day = comps.day {
            return ("\(year)年\(month)月", "\(day)日")
        }
        return ("未知日期", nil)
    }

    private static let timeFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "HH:mm"
        return fmt
    }()
}

struct TimelineScrubberOverlay: View {
    let assets: [PHAsset]
    let columns: Int
    @Binding var progress: Double
    @Binding var isScrubbing: Bool
    let isShowingBubble: Bool
    let onScrubToIndex: (Int) -> Void
    let onScrubEnded: (Int) -> Void

    @State private var lastScrubbedRowStart: Int = -1
    @State private var lastHapticLabel: String = ""
    private let hapticGenerator = UISelectionFeedbackGenerator()

    var body: some View {
        GeometryReader { geo in
            let topInset: CGFloat = 14
            let bottomInset: CGFloat = 14
            let handleHeight: CGFloat = 42
            let trackSpan = max(1, geo.size.height - topInset - bottomInset - handleHeight)
            let clamped = min(1.0, max(0.0, progress))
            let handleY = topInset + CGFloat(clamped) * trackSpan

            let activeIdx = TimelineScrubberMath.assetIndex(forProgress: clamped, count: assets.count)
            let activeDate = assets.indices.contains(activeIdx) ? assets[activeIdx].creationDate : nil
            let bubble = TimelineScrubberMath.formattedBubbleText(for: activeDate)

            ZStack(alignment: .topTrailing) {
                if isScrubbing || isShowingBubble {
                    HStack(spacing: 6) {
                        Text(bubble.primary)
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                        if let secondary = bubble.secondary {
                            Text(secondary)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(0.12), radius: 8, y: 2)
                    .frame(height: handleHeight)
                    .padding(.trailing, 42)
                    .offset(y: handleY)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // Visual pill handle
                Capsule()
                    .fill(.regularMaterial)
                    .frame(width: isScrubbing ? 28 : 24, height: handleHeight)
                    .overlay {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isScrubbing ? Color.accentColor : Color.primary.opacity(0.78))
                    }
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(isScrubbing ? 0.24 : 0.14), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(0.14), radius: 4, y: 1)
                    .opacity(isScrubbing || isShowingBubble ? 1.0 : 0.65)
                    .padding(.trailing, 4)
                    .offset(y: handleY)
                    .allowsHitTesting(false)

                // Dedicated 40pt trailing drag zone
                Color.clear
                    .frame(width: 40, height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                if !isScrubbing {
                                    hapticGenerator.prepare()
                                    isScrubbing = true
                                }
                                let raw = (value.location.y - topInset - handleHeight / 2) / trackSpan
                                let newProgress = min(1.0, max(0.0, Double(raw)))
                                progress = newProgress

                                let rowStart = TimelineScrubberMath.rowStartIndex(
                                    forProgress: newProgress,
                                    count: assets.count,
                                    columns: columns
                                )
                                if rowStart != lastScrubbedRowStart {
                                    lastScrubbedRowStart = rowStart
                                    onScrubToIndex(rowStart)
                                }

                                let idx = TimelineScrubberMath.assetIndex(forProgress: newProgress, count: assets.count)
                                let date = assets.indices.contains(idx) ? assets[idx].creationDate : nil
                                let currentLabel = TimelineScrubberMath.formattedBubbleText(for: date).primary
                                if currentLabel != lastHapticLabel {
                                    lastHapticLabel = currentLabel
                                    hapticGenerator.selectionChanged()
                                }
                            }
                            .onEnded { _ in
                                let finalIdx = max(0, lastScrubbedRowStart)
                                isScrubbing = false
                                lastScrubbedRowStart = -1
                                lastHapticLabel = ""
                                onScrubEnded(finalIdx)
                            }
                    )
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
        }
    }
}

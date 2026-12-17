import SwiftUI
import UIKit

enum GridDragSelectionMath {
    static func itemIndex(
        at point: CGPoint,
        gridWidth: CGFloat,
        columns: Int,
        spacing: CGFloat,
        totalCount: Int
    ) -> Int? {
        guard columns > 0, totalCount > 0, gridWidth > 0, point.x >= 0, point.y >= 0 else {
            return nil
        }
        let totalSpacing = spacing * CGFloat(columns - 1)
        let cellSize = (gridWidth - totalSpacing) / CGFloat(columns)
        guard cellSize > 0 else { return nil }

        let stride = cellSize + spacing
        let col = min(columns - 1, max(0, Int(point.x / stride)))
        let row = max(0, Int(point.y / stride))
        let idx = row * columns + col
        guard idx >= 0 && idx < totalCount else { return nil }
        return idx
    }

    static func updatedSelection(
        initialSelection: Set<String>,
        assetIDs: [String],
        anchorIndex: Int,
        currentIndex: Int,
        targetSelected: Bool
    ) -> Set<String> {
        guard !assetIDs.isEmpty else { return initialSelection }
        let lo = max(0, min(anchorIndex, currentIndex))
        let hi = min(assetIDs.count - 1, max(anchorIndex, currentIndex))
        guard lo <= hi else { return initialSelection }

        var next = initialSelection
        for idx in lo...hi {
            let id = assetIDs[idx]
            if targetSelected {
                next.insert(id)
            } else {
                next.remove(id)
            }
        }
        return next
    }
}

struct GridDragSelectOverlay: UIViewRepresentable {
    let assetIDs: [String]
    let columns: Int
    let spacing: CGFloat
    @Binding var selectedIDs: Set<String>

    func makeUIView(context: Context) -> DragSelectOverlayView {
        let view = DragSelectOverlayView()
        view.backgroundColor = .clear
        view.onSelectionChanged = { next in
            selectedIDs = next
        }
        view.currentSelectionProvider = {
            selectedIDs
        }
        return view
    }

    func updateUIView(_ uiView: DragSelectOverlayView, context: Context) {
        uiView.assetIDs = assetIDs
        uiView.columns = columns
        uiView.spacing = spacing
        uiView.onSelectionChanged = { next in
            selectedIDs = next
        }
        uiView.currentSelectionProvider = {
            selectedIDs
        }
    }
}

final class DragSelectOverlayView: UIView, UIGestureRecognizerDelegate {
    var assetIDs: [String] = []
    var columns: Int = 3
    var spacing: CGFloat = 2
    var currentSelectionProvider: (() -> Set<String>)?
    var onSelectionChanged: ((Set<String>) -> Void)?

    private lazy var panRecognizer: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        return pan
    }()

    private lazy var tapRecognizer: UITapGestureRecognizer = {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.require(toFail: panRecognizer)
        return tap
    }()

    private var anchorIndex: Int?
    private var lastHoveredIndex: Int?
    private var initialSelection: Set<String> = []
    private var targetSelected: Bool = true

    private var displayLink: CADisplayLink?
    private var lastPanPointInWindow: CGPoint = .zero
    private let feedback = UISelectionFeedbackGenerator()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(panRecognizer)
        addGestureRecognizer(tapRecognizer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopAutoScroll()
    }

    // MARK: - Gesture Handling

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panRecognizer {
            let velocity = panRecognizer.velocity(in: self)
            // Only hijack horizontal starts; vertical pans fall through to UIScrollView
            return abs(velocity.x) > abs(velocity.y) && abs(velocity.x) > 10
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let pt = recognizer.location(in: self)
        guard let idx = GridDragSelectionMath.itemIndex(
            at: pt,
            gridWidth: bounds.width,
            columns: columns,
            spacing: spacing,
            totalCount: assetIDs.count
        ) else { return }

        var next = currentSelectionProvider?() ?? []
        let id = assetIDs[idx]
        if next.contains(id) {
            next.remove(id)
        } else {
            next.insert(id)
        }
        feedback.selectionChanged()
        onSelectionChanged?(next)
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        let localPoint = recognizer.location(in: self)
        lastPanPointInWindow = recognizer.location(in: window)

        switch recognizer.state {
        case .began:
            guard let idx = GridDragSelectionMath.itemIndex(
                at: clampedPoint(localPoint),
                gridWidth: bounds.width,
                columns: columns,
                spacing: spacing,
                totalCount: assetIDs.count
            ) else {
                recognizer.isEnabled = false
                recognizer.isEnabled = true
                return
            }

            cancelEnclosingScrollViewPan()
            let current = currentSelectionProvider?() ?? []
            initialSelection = current
            anchorIndex = idx
            lastHoveredIndex = idx
            targetSelected = !current.contains(assetIDs[idx])

            feedback.prepare()
            applySelection(currentIndex: idx)
            startAutoScroll()

        case .changed:
            updateHover(at: localPoint)

        case .ended, .cancelled, .failed:
            stopAutoScroll()
            anchorIndex = nil
            lastHoveredIndex = nil
            initialSelection = []

        default:
            break
        }
    }

    private func updateHover(at localPoint: CGPoint) {
        guard let idx = GridDragSelectionMath.itemIndex(
            at: clampedPoint(localPoint),
            gridWidth: bounds.width,
            columns: columns,
            spacing: spacing,
            totalCount: assetIDs.count
        ) else { return }
        if idx != lastHoveredIndex {
            lastHoveredIndex = idx
            feedback.selectionChanged()
            applySelection(currentIndex: idx)
        }
    }

    private func applySelection(currentIndex: Int) {
        guard let anchorIndex else { return }
        let next = GridDragSelectionMath.updatedSelection(
            initialSelection: initialSelection,
            assetIDs: assetIDs,
            anchorIndex: anchorIndex,
            currentIndex: currentIndex,
            targetSelected: targetSelected
        )
        onSelectionChanged?(next)
    }

    private func clampedPoint(_ pt: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(0, pt.x), max(0, bounds.width - 1)),
            y: min(max(0, pt.y), max(0, bounds.height - 1))
        )
    }

    // MARK: - Enclosing UIScrollView Auto-Scroll

    private func enclosingScrollView() -> UIScrollView? {
        var view: UIView? = superview
        while let current = view {
            if let sv = current as? UIScrollView {
                return sv
            }
            view = current.superview
        }
        return nil
    }

    private func cancelEnclosingScrollViewPan() {
        guard let sv = enclosingScrollView() else { return }
        sv.panGestureRecognizer.isEnabled = false
        sv.panGestureRecognizer.isEnabled = true
    }

    private func startAutoScroll() {
        stopAutoScroll()
        let link = CADisplayLink(target: self, selector: #selector(stepAutoScroll))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopAutoScroll() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func stepAutoScroll() {
        guard let sv = enclosingScrollView(), let window else { return }
        let svFrameInWindow = sv.convert(sv.bounds, to: window)
        let visibleTop = svFrameInWindow.minY + sv.adjustedContentInset.top
        let visibleBottom = svFrameInWindow.maxY - sv.adjustedContentInset.bottom
        let edgeThreshold: CGFloat = 70
        let maxSpeed: CGFloat = 14

        var deltaY: CGFloat = 0
        if lastPanPointInWindow.y < visibleTop + edgeThreshold {
            let ratio = min(1, max(0, (visibleTop + edgeThreshold - lastPanPointInWindow.y) / edgeThreshold))
            deltaY = -maxSpeed * ratio
        } else if lastPanPointInWindow.y > visibleBottom - edgeThreshold {
            let ratio = min(1, max(0, (lastPanPointInWindow.y - (visibleBottom - edgeThreshold)) / edgeThreshold))
            deltaY = maxSpeed * ratio
        }

        guard abs(deltaY) > 0.5 else { return }
        let minOffsetY = -sv.adjustedContentInset.top
        let maxOffsetY = max(minOffsetY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
        let nextY = min(maxOffsetY, max(minOffsetY, sv.contentOffset.y + deltaY))
        if abs(nextY - sv.contentOffset.y) > 0.1 {
            sv.contentOffset = CGPoint(x: sv.contentOffset.x, y: nextY)
            let localPt = convert(lastPanPointInWindow, from: window)
            updateHover(at: localPt)
        }
    }
}

import SwiftUI
import UIKit

enum ReaderPanDirection { case up, down, left, right }

/// A reader surface that can be magnified: the single page or the continuous strip.
@MainActor
protocol ReaderZoomTarget: AnyObject {
    var readerZoomScale: CGFloat { get }
    var readerMaximumZoom: CGFloat { get }
    /// `point` is in the target view's own coordinates; nil keeps the centre in place.
    func setReaderZoom(_ scale: CGFloat, around point: CGPoint?, animated: Bool)
    /// Moves the magnified view by most of a screen. Returns false at the edge.
    func panReaderZoom(_ direction: ReaderPanDirection) -> Bool
}

/// Bridges toolbar, keyboard shortcuts and the zoom badge to whichever reader is visible.
@MainActor
final class ReaderZoom: ObservableObject {
    @Published private(set) var scale: CGFloat = 1
    private weak var target: ReaderZoomTarget?

    var isZoomed: Bool { ReaderZoomSteps.isZoomed(Double(scale)) }
    var canZoomIn: Bool { target.map { scale < $0.readerMaximumZoom - 0.01 } ?? false }
    var percentage: Int { ReaderZoomSteps.percentage(Double(scale)) }

    func attach(_ target: ReaderZoomTarget) {
        guard self.target !== target else { return }
        self.target = target
        // Attachment happens during a SwiftUI update; publish afterwards.
        report(target.readerZoomScale, from: target)
    }

    private var pending: CGFloat?

    /// UIKit can report from inside a SwiftUI update (a new page resets the zoom),
    /// so publish on the next turn of the run loop, coalescing a live pinch.
    func report(_ value: CGFloat, from source: ReaderZoomTarget) {
        guard source === target else { return }
        let schedule = pending == nil
        pending = value
        guard schedule else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let value = self.pending else { return }
            self.pending = nil
            if abs(value - self.scale) > 0.004 { self.scale = value }
        }
    }

    func zoomIn() { apply { ReaderZoomSteps.zoomIn(from: $0, maximum: $1) } }
    func zoomOut() { apply { ReaderZoomSteps.zoomOut(from: $0, maximum: $1) } }
    func reset() { target?.setReaderZoom(1, around: nil, animated: true) }
    func pan(_ direction: ReaderPanDirection) -> Bool { target?.panReaderZoom(direction) ?? false }

    private func apply(_ next: (Double, Double) -> Double) {
        guard let target else { return }
        let value = next(Double(target.readerZoomScale), Double(target.readerMaximumZoom))
        target.setReaderZoom(CGFloat(value), around: nil, animated: true)
    }
}

/// Mouse wheel or two-finger trackpad scroll with ⌘, ⌥ or ⌃ held zooms around the pointer,
/// as in Preview and Safari. Plain scrolling keeps moving the page.
@MainActor
final class ScrollWheelZoomRecognizer: UIPanGestureRecognizer, UIGestureRecognizerDelegate {
    static let modifiers: UIKeyModifierFlags = [.command, .alternate, .control]
    private var lastTranslation: CGFloat = 0
    private let onZoom: (CGFloat, CGPoint) -> Void

    init(onZoom: @escaping (CGFloat, CGPoint) -> Void) {
        self.onZoom = onZoom
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(scrolled))
        allowedScrollTypesMask = .all
        // Indirect scroll events only: touches and mouse drags still pan the page.
        allowedTouchTypes = []
        delegate = self
    }

    static func wantsZoom(_ recognizer: UIGestureRecognizer) -> Bool {
        !recognizer.modifierFlags.intersection(modifiers).isEmpty
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        Self.wantsZoom(self)
    }

    @objc private func scrolled() {
        guard let view else { return }
        switch state {
        case .began: lastTranslation = 0
        case .changed:
            let translation = translation(in: view).y
            let delta = translation - lastTranslation
            lastTranslation = translation
            if delta != 0 { onZoom(delta, location(in: view)) }
        default: lastTranslation = 0
        }
    }
}

/// The floating badge shown while magnified: quick − / + and a one-tap return to the fitted page.
struct ReaderZoomBadge: View {
    @ObservedObject var zoom: ReaderZoom

    var body: some View {
        HStack(spacing: 4) {
            Button { zoom.zoomOut() } label: { Image(systemName: "minus.magnifyingglass").frame(width: 36, height: 32) }
                .accessibilityLabel(L10n.text("Riduci"))
            Text("\(zoom.percentage)%").monospacedDigit().font(.callout).frame(minWidth: 52)
                .accessibilityIdentifier("reader-zoom-level")
            Button { zoom.zoomIn() } label: { Image(systemName: "plus.magnifyingglass").frame(width: 36, height: 32) }
                .disabled(!zoom.canZoomIn).accessibilityLabel(L10n.text("Ingrandisci"))
            Divider().frame(height: 20)
            Button { zoom.reset() } label: {
                Label(L10n.text("Adatta"), systemImage: "arrow.down.right.and.arrow.up.left").font(.callout)
                    .padding(.horizontal, 8).frame(height: 32)
            }.accessibilityIdentifier("reader-zoom-reset")
                .accessibilityLabel(L10n.text("Adatta alla pagina"))
        }.buttonStyle(.plain).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.black.opacity(0.72), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
            .padding(.bottom, 12)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reader-zoom-badge")
    }
}

import SwiftUI
import UIKit

/// The curve's touch layer: UIKit recognizers over the Canvas, mapped through
/// `CurveMath` to `AppModel` actions. UIKit, not SwiftUI gestures, because
/// iOS 15's SwiftUI has no tap location (`SpatialTapGesture` is iOS 16) and a
/// UIKit pan can decline to start off a point, leaving the touch to others.
///
/// - Drag a point: ↕ gain, ↔ frequency (`.began`, `.changed`..., `.ended`).
/// - Pinch anywhere on the curve: the selected point's Q (`.began`,
///   `.changed`..., `.ended`); nothing without a selected point.
/// - Tap: select the point under the finger, or clear the selection.
/// - Double-tap off a point: add a PK filter there.
/// - Long-press a point: select it and open its menu (`showMenu`).
///
/// Haptics: a selection tick when a point is grabbed and when its gain crosses 0 dB.
struct CurveGestureSurface: UIViewRepresentable {
    let model: AppModel
    let size: CGSize
    let showMenu: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        context.coordinator.install(on: view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.model = model
        context.coordinator.size = size
        context.coordinator.showMenu = showMenu
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var model: AppModel?
        var size: CGSize = .zero
        var showMenu: (Int) -> Void = { _ in }

        private let haptics = UISelectionFeedbackGenerator()
        private let pan = UIPanGestureRecognizer()
        private let pinch = UIPinchGestureRecognizer()
        /// The point being dragged: its index, the filter and its dot at the
        /// start, and the last value sent.
        private var drag: (index: Int, filter: EQFilter, origin: CGPoint, last: CurveValue)?
        /// The point being pinched: its index, its Q at the start and the last Q sent.
        private var pinchState: (index: Int, startQ: Double, last: Double)?

        func install(on view: UIView) {
            pan.maximumNumberOfTouches = 1
            pan.addTarget(self, action: #selector(handlePan(_:)))
            pinch.addTarget(self, action: #selector(handlePinch(_:)))

            let doubleTap = UITapGestureRecognizer(
                target: self, action: #selector(handleDoubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            let longPress = UILongPressGestureRecognizer(
                target: self, action: #selector(handleLongPress(_:)))

            for recognizer in [pan, pinch, doubleTap, tap, longPress] as [UIGestureRecognizer] {
                recognizer.delegate = self
                view.addGestureRecognizer(recognizer)
            }
        }

        private func hitIndex(at location: CGPoint) -> Int? {
            guard let model else { return nil }
            return CurveMath.filterIndex(
                at: location, filters: model.selectedLayerFilters, in: size)
        }

        private func select(_ index: Int) {
            model?.selectedFilterIndex = index
            haptics.selectionChanged()
        }

        // MARK: UIGestureRecognizerDelegate

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch)
            -> Bool
        {
            if recognizer === pan { haptics.prepare() }  // the grab tick is then on time
            return true
        }

        /// A pan starts only with one finger, on a point (two fingers are a
        /// pinch); a pinch only with a point selected.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            if recognizer === pan {
                return pan.numberOfTouches <= 1 && hitIndex(at: panStart()) != nil
            }
            if recognizer === pinch { return model?.selectedFilter != nil }
            return true
        }

        /// Where the pan's finger went down: its location less its translation.
        /// Derived from the pan alone, so another finger can't move it.
        private func panStart() -> CGPoint {
            let location = pan.location(in: pan.view)
            let translation = pan.translation(in: pan.view)
            return CGPoint(x: location.x - translation.x, y: location.y - translation.y)
        }

        // MARK: Actions

        @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
            guard let model else { return }
            switch recognizer.state {
            case .began:
                guard let index = hitIndex(at: panStart()) else { return }
                let filter = model.selectedLayerFilters[index]
                select(index)
                let start = CurveValue(freq: filter.freq, gain: filter.gain)
                drag = (index, filter, CurveMath.point(of: filter, in: size), start)
                model.movePoint(index, freq: start.freq, gain: start.gain, phase: .began)
            case .changed:
                guard let current = drag else { return }
                let moved = recognizer.translation(in: recognizer.view)
                let value = CurveMath.dragged(
                    current.filter, from: current.origin,
                    by: CGSize(width: moved.x, height: moved.y), in: size)
                if CurveMath.crossesZero(from: current.last.gain, to: value.gain) {
                    haptics.selectionChanged()
                }
                drag?.last = value
                model.movePoint(current.index, freq: value.freq, gain: value.gain, phase: .changed)
            case .ended, .cancelled, .failed:
                guard let current = drag else { return }
                drag = nil
                model.movePoint(
                    current.index, freq: current.last.freq, gain: current.last.gain, phase: .ended)
            default:
                break
            }
        }

        @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            guard let model else { return }
            switch recognizer.state {
            case .began:
                guard let index = model.selectedFilterIndex, let filter = model.selectedFilter
                else { return }
                pinchState = (index, filter.q, filter.q)
                model.setQ(index, q: filter.q, phase: .began)
            case .changed:
                guard let current = pinchState else { return }
                let q = CurveMath.pinchedQ(from: current.startQ, scale: Double(recognizer.scale))
                pinchState?.last = q
                model.setQ(current.index, q: q, phase: .changed)
            case .ended, .cancelled, .failed:
                guard let current = pinchState else { return }
                pinchState = nil
                model.setQ(current.index, q: current.last, phase: .ended)
            default:
                break
            }
        }

        @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            if let index = hitIndex(at: recognizer.location(in: recognizer.view)) {
                select(index)
            } else {
                model?.selectedFilterIndex = nil
            }
        }

        @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            let location = recognizer.location(in: recognizer.view)
            guard hitIndex(at: location) == nil else { return }
            let value = CurveMath.value(at: location, in: size)
            model?.addPoint(at: value.freq, gain: value.gain)
        }

        @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began,
                let index = hitIndex(at: recognizer.location(in: recognizer.view))
            else { return }
            select(index)
            showMenu(index)
        }
    }
}

#if os(iOS)
import SwiftUI
import UIKit

/// A finger on a chart: rest it a moment, then slide to read values; lifting it ends with nil. A swipe that starts
/// on the chart scrolls the page. UIKit's long press, because it gives way to the scroll view's pan: SwiftUI's drag,
/// alone or after a long press, held the page still.
private struct ChartHold: UIGestureRecognizerRepresentable {
    let onMove: (CGPoint?) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = 0.3
        hold.allowableMovement = 8
        return hold
    }

    func handleUIGestureRecognizerAction(_ hold: UILongPressGestureRecognizer, context: Context) {
        switch hold.state {
        case .began:
            UISelectionFeedbackGenerator().selectionChanged()
            onMove(context.converter.localLocation)
        case .changed:
            onMove(context.converter.localLocation)
        case .ended, .cancelled, .failed:
            onMove(nil)
        default:
            break
        }
    }
}

extension View {
    /// Touch and hold, then slide, over a chart; `onMove` hears where the finger is, then nil. Never blocks scrolling.
    func chartHold(onMove: @escaping (CGPoint?) -> Void) -> some View {
        gesture(ChartHold(onMove: onMove))
    }
}
#endif

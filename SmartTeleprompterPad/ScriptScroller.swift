import SwiftUI
import TeleprompterCore
import UIKit

struct ScriptScroller: UIViewRepresentable {
    var text: String
    var fraction: Double
    var locked: Bool
    var onDragEnd: (Double, Double, Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onDragEnd: onDragEnd)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scroll = UIScrollView()
        scroll.backgroundColor = .black
        scroll.delegate = context.coordinator
        scroll.alwaysBounceVertical = true
        let label = UILabel()
        label.numberOfLines = 0
        label.textColor = .white
        label.tag = 1
        scroll.addSubview(label)
        return scroll
    }

    func updateUIView(_ scroll: UIScrollView, context: Context) {
        context.coordinator.onDragEnd = onDragEnd
        guard let label = scroll.viewWithTag(1) as? UILabel else {
            return
        }
        label.text = text
        label.font = .systemFont(ofSize: 64, weight: .semibold)
        scroll.isScrollEnabled = !locked
        let width = max(scroll.bounds.width - 48, 1)
        label.preferredMaxLayoutWidth = width
        let size = label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        label.frame = CGRect(x: 24, y: 24, width: width, height: size.height)
        scroll.contentSize = CGSize(width: scroll.bounds.width, height: size.height + 80)
        guard !context.coordinator.dragging, let fraction = try? PromptFraction(fraction) else {
            return
        }
        let offset = PromptLayout.offsetY(
            fraction: fraction,
            contentHeight: scroll.contentSize.height,
            viewportHeight: scroll.bounds.height
        )
        scroll.contentOffset.y = offset
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onDragEnd: (Double, Double, Double) -> Void
        var dragging = false
        private var startY: Double = 0

        init(onDragEnd: @escaping (Double, Double, Double) -> Void) {
            self.onDragEnd = onDragEnd
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            dragging = true
            startY = scrollView.contentOffset.y
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                finish(scrollView)
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            finish(scrollView)
        }

        private func finish(_ scrollView: UIScrollView) {
            let delta = scrollView.contentOffset.y - startY
            dragging = false
            onDragEnd(delta, scrollView.contentSize.height, scrollView.bounds.height)
        }
    }
}

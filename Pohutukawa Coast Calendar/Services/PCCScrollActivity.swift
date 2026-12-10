import Combine
import SwiftUI
import UIKit

/// Build 24 (10 Dec, Isaac 3:25pm): hide the floating notification bell while the person scrolls, and bring it back
/// when scrolling stops or they scroll back up.
///
/// How it hears about scrolling without touching every screen: once at launch it wraps `UIScrollView.didMoveToWindow`
/// (a UIKit method, done with the Objective-C runtime) so every scroll view / list in the app is watched as it appears.
/// Each watched scroll view's pan gesture tells us the finger is moving; its content offset tells us the direction.
/// Only vertical scrolling of the page counts (not sideways chip rows, not the pull-down bounce at the top).
final class PCCScrollActivity: ObservableObject {
    static let shared = PCCScrollActivity()

    @Published private(set) var bellHidden = false

    private var installed = false
    fileprivate static var scrollViewOwnsDidMoveToWindow = false
    private var observed = NSHashTable<UIScrollView>.weakObjects()
    private var lastOffsets: [ObjectIdentifier: CGFloat] = [:]
    private var idleTimer: Timer?
    private let idleDelay: TimeInterval = 0.45
    private let minimumStep: CGFloat = 1.5

    private init() {}

    func install() {
        guard !installed else { return }
        installed = true
        let selector = #selector(UIView.didMoveToWindow)
        guard let replacement = class_getInstanceMethod(UIScrollView.self, #selector(UIScrollView.pcc_didMoveToWindow)),
              let inherited = class_getInstanceMethod(UIScrollView.self, selector) else { return }
        // Only swap if UIScrollView has its OWN didMoveToWindow. Otherwise the lookup returns UIView's, and swapping that
        // would reroute every view in the app. If it is inherited, add our version to UIScrollView only.
        var own = false
        var count: UInt32 = 0
        if let list = class_copyMethodList(UIScrollView.self, &count) {
            for index in 0..<Int(count) where method_getName(list[index]) == selector { own = true }
            free(list)
        }
        Self.scrollViewOwnsDidMoveToWindow = own
        if own {
            method_exchangeImplementations(inherited, replacement)
        } else {
            class_addMethod(UIScrollView.self, selector, method_getImplementation(replacement), method_getTypeEncoding(replacement))
        }
    }

    fileprivate func scrollViewAppeared(_ scrollView: UIScrollView) {
        guard !observed.contains(scrollView) else { return }
        observed.add(scrollView)
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(handlePan(_:)))
    }

    @objc private func handlePan(_ pan: UIPanGestureRecognizer) {
        guard let scrollView = pan.view as? UIScrollView else { return }
        // Sideways rows (topic chips, photo strips) never hide the bell.
        guard scrollView.contentSize.height > scrollView.bounds.height + 1 || scrollView.alwaysBounceVertical else {
            if pan.state == .ended || pan.state == .cancelled { scheduleShow() }
            return
        }
        let key = ObjectIdentifier(scrollView)
        let offset = scrollView.contentOffset.y + scrollView.adjustedContentInset.top

        switch pan.state {
        case .began:
            lastOffsets[key] = offset
            idleTimer?.invalidate()
        case .changed:
            let previous = lastOffsets[key] ?? offset
            let delta = offset - previous
            lastOffsets[key] = offset
            guard abs(delta) >= minimumStep else { return }
            if offset <= 0 {
                setHidden(false) // at the very top, the bell is always there
            } else if delta > 0 {
                setHidden(true)  // scrolling down the page
            } else {
                setHidden(false) // scrolling back up
            }
        case .ended, .cancelled, .failed:
            lastOffsets[key] = nil
            scheduleShow()
        default:
            break
        }
    }

    private func scheduleShow() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: idleDelay, repeats: false) { [weak self] _ in
            self?.setHidden(false)
        }
    }

    private func setHidden(_ hidden: Bool) {
        guard bellHidden != hidden else { return }
        bellHidden = hidden
    }
}

private extension UIScrollView {
    @objc func pcc_didMoveToWindow() {
        // Swapped: this calls the original. Added: this calls UIView's implementation through super.
        if PCCScrollActivity.scrollViewOwnsDidMoveToWindow {
            pcc_didMoveToWindow()
        } else {
            super.didMoveToWindow()
        }
        if window != nil { PCCScrollActivity.shared.scrollViewAppeared(self) }
    }
}

/// Fades and lifts the floating bell out of the way while the page scrolls.
struct PCCBellScrollHider: ViewModifier {
    @ObservedObject private var activity = PCCScrollActivity.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(activity.bellHidden ? 0 : 1)
            .offset(y: activity.bellHidden && !reduceMotion ? -14 : 0)
            .allowsHitTesting(!activity.bellHidden)
            .accessibilityHidden(activity.bellHidden)
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 0.9), value: activity.bellHidden)
    }
}

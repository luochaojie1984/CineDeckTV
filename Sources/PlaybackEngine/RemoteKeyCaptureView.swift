import SwiftUI
import UIKit

/// Only directional key timing and the indirect touchpad need UIKit.
/// SwiftUI owns Select, Play/Pause, Back, and the single visible focus target.
struct RemoteKeyCaptureView: UIViewControllerRepresentable {
    var isCaptureEnabled: Bool
    var enableTouchpadScrub: Bool
    var onShortPress: (Bool) -> Void
    var onLongPressBegan: (Bool) -> Void
    var onLongPressEnded: () -> Void
    var onTouchpadPanBegan: () -> Void
    var onTouchpadPanChanged: (CGFloat, CGFloat) -> Void
    var onTouchpadPanEnded: () -> Void
    var onInteractionCancelled: () -> Void

    func makeUIViewController(context: Context) -> KeyCaptureViewController {
        let vc = KeyCaptureViewController()
        vc.coordinator = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: KeyCaptureViewController, context: Context) {
        context.coordinator.parent = self
        vc.sync()
    }

    static func dismantleUIViewController(_ vc: KeyCaptureViewController, coordinator: Coordinator) {
        vc.detach()
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor final class Coordinator {
        var parent: RemoteKeyCaptureView
        init(_ parent: RemoteKeyCaptureView) { self.parent = parent }
    }

    @MainActor final class KeyCaptureViewController: UIViewController {
        weak var coordinator: Coordinator?
        private var enabled = false
        private var inputEpoch: UInt64 = 0
        private var longPressWorkItem: DispatchWorkItem?
        private var pressedDirection: Bool?
        private var didTriggerLongPress = false
        private let longPressDelay: TimeInterval = 0.18
        private var isTouchpadScrubbing = false
        private var lastPanX: CGFloat = 0
        private let panActivationDeadzone: CGFloat = 48
        private var gestures: [UIGestureRecognizer] = []

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            sync()
        }

        override func viewWillDisappear(_ animated: Bool) {
            detach()
            super.viewWillDisappear(animated)
        }

        func detach() {
            let interrupted = didTriggerLongPress || isTouchpadScrubbing
            enabled = false
            resetPress()
            isTouchpadScrubbing = false
            for gesture in gestures { gesture.view?.removeGestureRecognizer(gesture) }
            gestures.removeAll()
            if interrupted {
                let epoch = inputEpoch
                let owner = coordinator
                Task { @MainActor [weak self] in
                    guard self == nil || self?.inputEpoch == epoch else { return }
                    owner?.parent.onInteractionCancelled()
                }
            }
        }

        func sync() {
            guard let input = coordinator?.parent, input.isCaptureEnabled,
                  isViewLoaded, view.window != nil, let host = parent?.view else {
                if enabled { detach() }
                return
            }
            if gestures.first?.view !== host {
                detach()
                enabled = true
                for direction in [UIPress.PressType.leftArrow, .rightArrow] {
                    let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleArrow(_:)))
                    hold.allowedPressTypes = [NSNumber(value: direction.rawValue)]
                    hold.allowedTouchTypes = []
                    // The existing 180 ms timer distinguishes a tap from a hold.
                    hold.minimumPressDuration = 0
                    host.addGestureRecognizer(hold)
                    gestures.append(hold)
                }
                let pan = UIPanGestureRecognizer(target: self, action: #selector(handleTouchpadPan(_:)))
                pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
                pan.allowedPressTypes = []
                pan.cancelsTouchesInView = false
                host.addGestureRecognizer(pan)
                gestures.append(pan)
            }
            gestures.last?.isEnabled = input.enableTouchpadScrub
        }

        @objc private func handleArrow(_ gesture: UILongPressGestureRecognizer) {
            guard enabled, !isTouchpadScrubbing else { return }
            let forward = gesture === gestures.last(where: { $0 is UILongPressGestureRecognizer })
            switch gesture.state {
            case .began: beginPress(forward: forward)
            case .ended, .failed, .cancelled:
                if pressedDirection == forward { endPress(cancelled: gesture.state != .ended) }
            default: break
            }
        }

        @objc private func handleTouchpadPan(_ gesture: UIPanGestureRecognizer) {
            guard let captureView = gesture.view, enabled,
                  (coordinator?.parent.enableTouchpadScrub == true || isTouchpadScrubbing),
                  pressedDirection == nil else {
                return
            }

            switch gesture.state {
            case .began:
                isTouchpadScrubbing = false
                lastPanX = 0

            case .changed:
                let translation = gesture.translation(in: captureView)
                let velocity = gesture.velocity(in: captureView)

                if !isTouchpadScrubbing {
                    // 48pt 横向死区 + 水平主方向判定，杜绝拇指轻放误触暂停
                    if abs(translation.x) >= panActivationDeadzone && abs(translation.x) > abs(translation.y) * 1.4 {
                        inputEpoch &+= 1
                        isTouchpadScrubbing = true
                        lastPanX = translation.x
                        coordinator?.parent.onTouchpadPanBegan()
                    }
                } else {
                    let dx = translation.x - lastPanX
                    lastPanX = translation.x
                    if abs(dx) > 0.25 {
                        coordinator?.parent.onTouchpadPanChanged(dx, velocity.x)
                    }
                }

            case .ended, .cancelled, .failed:
                if isTouchpadScrubbing {
                    isTouchpadScrubbing = false
                    if gesture.state == .ended { coordinator?.parent.onTouchpadPanEnded() }
                    else { coordinator?.parent.onInteractionCancelled() }
                }

            default:
                break
            }
        }

        private func beginPress(forward: Bool) {
            guard !isTouchpadScrubbing, pressedDirection != forward else { return }
            if pressedDirection != nil { endPress(cancelled: true) }
            inputEpoch &+= 1
            let epoch = inputEpoch
            pressedDirection = forward
            didTriggerLongPress = false
            longPressWorkItem?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.enabled, self.inputEpoch == epoch, self.pressedDirection == forward else { return }
                self.didTriggerLongPress = true
                self.coordinator?.parent.onLongPressBegan(forward)
            }
            longPressWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + longPressDelay, execute: work)
        }

        private func endPress(cancelled: Bool = false) {
            guard let forward = pressedDirection else { return }
            let held = didTriggerLongPress
            resetPress()
            if held {
                if cancelled { coordinator?.parent.onInteractionCancelled() }
                else { coordinator?.parent.onLongPressEnded() }
            } else if !cancelled {
                coordinator?.parent.onShortPress(forward)
            }
        }

        private func resetPress() {
            inputEpoch &+= 1
            longPressWorkItem?.cancel()
            longPressWorkItem = nil
            pressedDirection = nil
            didTriggerLongPress = false
        }
    }
}

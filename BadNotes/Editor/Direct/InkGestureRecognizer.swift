//
//  InkGestureRecognizer.swift
//  BadNotes
//
//  펜슬(설정하면 손가락도) 하나만 따라가는 인식기. 획 단위로 시작/이동/끝을 알려 줌.
//  손가락은 기본적으로 안 받아서 스크롤·확대는 스크롤뷰가 그대로 처리함.
//

import UIKit
import UIKit.UIGestureRecognizerSubclass

final class InkGestureRecognizer: UIGestureRecognizer {
    /// false를 돌려주면 이 터치는 무시 (페이지 밖 등)
    var onBegan: ((UITouch, UIEvent) -> Bool)?
    /// A touch beginning on a photo can still become a tap until it moves.
    var waitForMovement: ((UITouch) -> Bool)?
    var onMoved: ((UITouch, UIEvent) -> Void)?
    /// 마지막 값: 취소됐는지
    var onEnded: ((UITouch, UIEvent?, Bool) -> Void)?
    private var tracked: UITouch?
    private var waitingAt: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let tracked {
            if tracked.type != .pencil {
                // 손가락으로 쓰는 중에 손가락이 하나 더 오면 스크롤/확대하려는 것 → 그리던 획은 버림
                finish(tracked, event: event, cancelled: true)
            } else {
                for touch in touches { ignore(touch, for: event) }
            }
            return
        }
        guard touches.count == 1, let touch = touches.first else {
            state = .failed
            return
        }
        tracked = touch
        if waitForMovement?(touch) == true {
            waitingAt = touch.location(in: nil)
        } else if onBegan?(touch, event) == true {
            state = .began
        } else {
            state = .failed
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        if let start = waitingAt {
            let point = tracked.location(in: nil)
            guard hypot(point.x - start.x, point.y - start.y) >= 6 else { return }
            waitingAt = nil
            guard onBegan?(tracked, event) == true else { state = .failed; return }
            state = .began
        }
        onMoved?(tracked, event)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        finish(tracked, event: event, cancelled: false)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let tracked, touches.contains(tracked) else { return }
        finish(tracked, event: event, cancelled: true)
    }

    private func finish(_ touch: UITouch, event: UIEvent, cancelled: Bool) {
        self.tracked = nil
        if waitingAt != nil {
            waitingAt = nil
            state = .failed
            return
        }
        onEnded?(touch, event, cancelled)
        state = cancelled ? .cancelled : .ended
    }

    override func reset() {
        super.reset()
        tracked = nil
        waitingAt = nil
    }
}

//
//  PencilFeedback.swift
//  BadNotes
//
//  Apple Pencil Pro 손맛: 젤이 벽에 부딪히거나 합쳐질 때 펜슬이 톡 울림.
//  (UICanvasFeedbackGenerator는 펜슬 프로·트랙패드를 쓰는 중일 때만 실제로 울림)
//

import UIKit

@MainActor
enum PencilFeedback {
    private static var lastBump: CFTimeInterval = 0

    /// 젤이 벽에 부딪힘. 너무 자주 울리지 않게 0.25초 간격
    static func bump(in view: UIView, at point: CGPoint) {
        let now = CACurrentMediaTime()
        guard now - lastBump > 0.25, view.window != nil else { return }
        lastBump = now
        UICanvasFeedbackGenerator(view: view).alignmentOccurred(at: point)
    }

    /// 젤 둘이 합쳐짐
    static func merge(in view: UIView, at point: CGPoint) {
        guard view.window != nil else { return }
        UICanvasFeedbackGenerator(view: view).pathCompleted(at: point)
        lastBump = CACurrentMediaTime()
    }
}

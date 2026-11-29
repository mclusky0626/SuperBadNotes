//
//  GlassLens.swift
//  BadNotes
//
//  유리 돋보기: 페이지 위에 떠 있는 둥근 Liquid Glass 렌즈. 끌고 다니면 그 아래가 크게 보임.
//  화면을 찍지 않고(유리가 검게 찍힘) 페이지를 직접 그려서 확대함 (GlassScene.capture).
//

import UIKit

final class GlassLensView: UIView {
    static let diameter: CGFloat = 190
    /// 확대 배율
    var magnification: CGFloat = 2.2
    var onMove: (() -> Void)?
    var onClose: (() -> Void)?

    private let rim = UIVisualEffectView(effect: UIGlassEffect(style: .clear))
    private let imageView = UIImageView()
    private let shine = CAGradientLayer()
    private let edge = CAGradientLayer()

    init() {
        let d = Self.diameter, ring: CGFloat = 9
        super.init(frame: CGRect(x: 0, y: 0, width: d + ring * 2, height: d + ring * 2))
        backgroundColor = .clear
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 6)

        rim.frame = bounds
        rim.cornerConfiguration = .capsule()
        rim.isUserInteractionEnabled = false
        addSubview(rim)

        imageView.frame = bounds.insetBy(dx: ring, dy: ring)
        imageView.layer.cornerRadius = d / 2
        imageView.clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        imageView.backgroundColor = .white
        addSubview(imageView)

        // 볼록한 유리 느낌: 위쪽 반사광 + 가장자리로 갈수록 살짝 어두워짐
        shine.type = .radial
        shine.colors = [UIColor.white.withAlphaComponent(0.42).cgColor, UIColor.white.withAlphaComponent(0).cgColor]
        shine.startPoint = CGPoint(x: 0.35, y: 0.22)
        shine.endPoint = CGPoint(x: 0.85, y: 0.72)
        shine.frame = imageView.bounds
        imageView.layer.addSublayer(shine)
        edge.type = .radial
        edge.colors = [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(0).cgColor,
                       UIColor.black.withAlphaComponent(0.16).cgColor]
        edge.locations = [0, 0.78, 1]
        edge.startPoint = CGPoint(x: 0.5, y: 0.5)
        edge.endPoint = CGPoint(x: 1, y: 1)
        edge.frame = imageView.bounds
        imageView.layer.addSublayer(edge)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        addGestureRecognizer(pan)
        let twice = UITapGestureRecognizer(target: self, action: #selector(close))
        twice.numberOfTapsRequired = 2
        addGestureRecognizer(twice)
        isAccessibilityElement = true
        accessibilityLabel = "유리 돋보기. 끌어서 옮기고 두 번 탭하면 닫힘"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 둥근 모양 안만 터치를 받음
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        hypot(point.x - bounds.midX, point.y - bounds.midY) <= bounds.width / 2
    }

    /// 렌즈 안쪽(확대 화면) 영역, 슈퍼뷰 좌표
    var viewport: CGRect { convert(imageView.frame, to: superview) }

    func show(_ image: UIImage?) {
        UIView.transition(with: imageView, duration: 0.08, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.imageView.image = image
        }
    }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        guard let superview else { return }
        let move = gesture.translation(in: superview)
        gesture.setTranslation(.zero, in: superview)
        let r = bounds.width / 2
        center = CGPoint(x: min(max(r, center.x + move.x), superview.bounds.width - r),
                         y: min(max(r, center.y + move.y), superview.bounds.height - r))
        switch gesture.state {
        case .began: UIView.animate(withDuration: 0.18) { self.transform = CGAffineTransform(scaleX: 1.06, y: 1.06) }
        case .ended, .cancelled: UIView.animate(withDuration: 0.3, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0) {
            self.transform = .identity
        }
        default: break
        }
        onMove?()
    }

    @objc private func close() { onClose?() }
}

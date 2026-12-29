import SwiftUI

/// 连接中旋转、失败时静止的细圆环，围在主播头像外。
struct OrbitalRing: View {
  let active: Bool
  let color: Color

  var body: some View {
    ZStack {
      Circle()
        .stroke(Color.white.opacity(0.1), lineWidth: 2)
      if active {
        SpinningArc(color: UIColor(color))
      } else {
        Circle()
          .stroke(color, lineWidth: 2)
      }
    }
  }
}

/// 旋转交给系统渲染进程，换线或准备播放占用主线程时也不会停顿。
private struct SpinningArc: UIViewRepresentable {
  let color: UIColor

  func makeUIView(context: Context) -> ArcView { ArcView() }
  func updateUIView(_ view: ArcView, context: Context) { view.arc.strokeColor = color.cgColor }

  final class ArcView: UIView {
    let arc = CAShapeLayer()

    override init(frame: CGRect) {
      super.init(frame: frame)
      isUserInteractionEnabled = false
      arc.fillColor = nil
      arc.lineWidth = 2
      arc.lineCap = .round
      arc.strokeEnd = 0.34
      layer.addSublayer(arc)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
      super.layoutSubviews()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      arc.bounds = bounds
      arc.position = CGPoint(x: bounds.midX, y: bounds.midY)
      arc.path = UIBezierPath(ovalIn: bounds).cgPath
      CATransaction.commit()
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      guard window != nil, arc.animation(forKey: "spin") == nil else { return }
      let spin = CABasicAnimation(keyPath: "transform.rotation.z")
      spin.fromValue = 0
      spin.toValue = 2 * Double.pi
      spin.duration = 1.05
      spin.repeatCount = .infinity
      spin.isRemovedOnCompletion = false  // 从后台回来继续转
      arc.add(spin, forKey: "spin")
    }
  }
}

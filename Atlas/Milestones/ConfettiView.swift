import SwiftUI
import UIKit

// MARK: - ConfettiView
//
// CAEmitterLayer confetti burst. Respects Reduce Motion (emits nothing when it
// is on — the overlay shows a static badge reveal instead). birthRate is capped
// for smooth 60fps on older devices per the skill's performance guidance.

struct ConfettiConfiguration: Sendable {
    var colors: [Color] = [
        Theme.accent,
        Theme.accentLifting,
        Color(hex: "FF9F0A"),
        Theme.readinessYellow,
        Theme.accentStretching,
        Theme.textPrimary,
    ]
    var duration: TimeInterval = 2.5
    var birthRate: Float = 64
    /// Test/override hook; nil defers to the live accessibility setting.
    var reduceMotionOverride: Bool?

    var shouldAnimate: Bool {
        if let reduceMotionOverride { return !reduceMotionOverride }
        return !UIAccessibility.isReduceMotionEnabled
    }
}

struct ConfettiView: UIViewRepresentable {
    @Binding var isEmitting: Bool
    var configuration = ConfettiConfiguration()

    func makeUIView(context: Context) -> ConfettiUIView {
        ConfettiUIView(configuration: configuration)
    }

    func updateUIView(_ uiView: ConfettiUIView, context: Context) {
        if isEmitting {
            uiView.startEmitting()
            DispatchQueue.main.asyncAfter(deadline: .now() + configuration.duration) {
                uiView.stopEmitting()
                isEmitting = false
            }
        } else {
            uiView.stopEmitting()
        }
    }
}

final class ConfettiUIView: UIView {
    private let emitterLayer = CAEmitterLayer()
    private let configuration: ConfettiConfiguration

    init(configuration: ConfettiConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        setupEmitter()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        emitterLayer.frame = bounds
        emitterLayer.emitterPosition = CGPoint(x: bounds.midX, y: -20)
        emitterLayer.emitterSize = CGSize(width: bounds.width, height: 1)
    }

    private func setupEmitter() {
        emitterLayer.emitterShape = .line
        emitterLayer.birthRate = 0
        let uiColors = configuration.colors.map { UIColor($0) }
        let shapes: [ConfettiShape] = [.rectangle, .circle]
        emitterLayer.emitterCells = uiColors.flatMap { color in
            shapes.map { makeCell(color: color, shape: $0) }
        }
        layer.addSublayer(emitterLayer)
    }

    private enum ConfettiShape { case rectangle, circle }

    private func makeCell(color: UIColor, shape: ConfettiShape) -> CAEmitterCell {
        let cell = CAEmitterCell()
        let size = CGSize(width: 9, height: 9)
        let renderer = UIGraphicsImageRenderer(size: size)
        cell.contents = renderer.image { ctx in
            color.setFill()
            switch shape {
            case .circle:
                ctx.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
            case .rectangle:
                ctx.fill(CGRect(origin: .zero, size: CGSize(width: size.width, height: size.height * 0.6)))
            }
        }.cgImage

        cell.birthRate = configuration.birthRate / Float(configuration.colors.count * 2)
        cell.lifetime = 3.5
        cell.lifetimeRange = 1.0
        cell.velocity = 240
        cell.velocityRange = 80
        cell.emissionLongitude = .pi          // downward
        cell.emissionRange = .pi / 4
        cell.spin = 3.0
        cell.spinRange = 6.0
        cell.scale = 0.7
        cell.scaleRange = 0.3
        cell.scaleSpeed = -0.05
        cell.yAcceleration = 220              // gravity
        cell.alphaSpeed = -0.3
        return cell
    }

    func startEmitting() {
        guard configuration.shouldAnimate else { return }
        emitterLayer.birthRate = 1
    }

    func stopEmitting() {
        emitterLayer.birthRate = 0
    }
}

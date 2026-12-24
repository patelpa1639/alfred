import AppKit
import Combine
import SwiftUI

/// Alfred's mark: flat rings spreading from the tip of a white pointer, cut to a circle. The same
/// drawing as the app icon.
///
/// It is made of Core Animation layers, so its movements run in the window server and cost the app
/// nothing, and a still mark costs nothing at all. Only the listening rings need the app: they read
/// the voice level (about 20 times a second) straight from `VoiceMeterState`, so no SwiftUI view is
/// redrawn for it.
struct AlfredMark: NSViewRepresentable {
    enum Palette: CaseIterable {
        /// Resting, listening, thinking and working.
        case blue
        /// Waiting for the user, or paused.
        case amber
        /// An error, or a screen recording.
        case red
        /// Not listening: the same blue, dimmed. Gray looked muted or broken.
        case softBlue

        /// From the outside in — Alfred's FieldSignal obsidian-emerald palette.
        fileprivate var colors: [UInt32] {
            switch self {
            case .blue: return [0x064E3B, 0x059669, 0x10B981, 0x34D399]
            case .amber: return [0xB45309, 0xD97706, 0xF59E0B, 0xFCD34D]
            case .red: return [0x7F1D1D, 0xB91C1C, 0xEF4444, 0xFCA5A5]
            case .softBlue: return [0x0D2620, 0x143D32, 0x1D5C4B, 0x36856F]
            }
        }
    }

    enum Motion {
        case still
        /// The rings grow with the voice.
        case voice
        /// The rings grow and shrink slowly.
        case breathing
        /// The pointer makes a small tap.
        case tapping
        /// The rings fade in and out gently.
        case pulsing
    }

    var size: CGFloat = 30
    var palette: Palette = .blue
    var motion: Motion = .still
    var showsPointer = true
    /// Below 1 the mark fades as one picture. SwiftUI's `opacity` would fade each ring by itself, so the
    /// rings would show through the pointer.
    var strength: Float = 1

    /// What the working bar shows for each state.
    static func look(phase: JarvisPhase, isRecording: Bool, isError: Bool, isPaused: Bool) -> (palette: Palette, motion: Motion) {
        if isError { return (.red, .still) }
        if isRecording { return (.red, .breathing) }
        if isPaused { return (.amber, .still) }
        switch phase {
        case .listening: return (.blue, .voice)
        case .thinking: return (.blue, .breathing)
        case .acting: return (.blue, .tapping)
        case .confirming: return (.amber, .pulsing)
        default: return (.blue, .still)
        }
    }

    func makeNSView(context: Context) -> AlfredMarkView {
        AlfredMarkView(size: size, showsPointer: showsPointer)
    }

    func updateNSView(_ view: AlfredMarkView, context: Context) {
        view.show(palette, motion: context.environment.accessibilityReduceMotion ? .still : motion, strength: strength)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AlfredMarkView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }
}

final class AlfredMarkView: NSView {
    /// The drawing is laid out on a 26-point square, centered for Alfred's radar core & "A" crest.
    private static let side: CGFloat = 26
    private static let tip: CGFloat = 13.0
    private static let radii: [CGFloat] = [11.6, 8.6, 5.6]

    private let disc = CALayer()
    /// From the outside in.
    private let rings = radii.map { _ in CALayer() }
    private let pointer = CAShapeLayer()
    private var palette: AlfredMark.Palette?
    private var motion = AlfredMark.Motion.still
    private var voice: AnyCancellable?

    init(size: CGFloat, showsPointer: Bool) {
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        wantsLayer = true
        let scale = size / Self.side
        let center = CGPoint(x: Self.tip * scale, y: Self.tip * scale)

        disc.frame = bounds
        disc.cornerRadius = size / 2
        disc.masksToBounds = true
        disc.allowsGroupOpacity = true
        layer?.addSublayer(disc)
        for (ring, radius) in zip(rings, Self.radii) {
            ring.bounds = CGRect(x: 0, y: 0, width: radius * 2 * scale, height: radius * 2 * scale)
            ring.cornerRadius = radius * scale
            ring.position = center
            disc.addSublayer(ring)
        }

        guard showsPointer else { return }
        // Crisp geometric "A" / signal chevron crest centered in the orb.
        let s = 12.2 * scale
        let path = CGMutablePath()
        // Outer chevron legs
        path.move(to: CGPoint(x: -0.38 * s, y: 0.36 * s))
        path.addLine(to: CGPoint(x: 0.0, y: -0.42 * s))
        path.addLine(to: CGPoint(x: 0.38 * s, y: 0.36 * s))
        // Signal crossbar
        path.move(to: CGPoint(x: -0.21 * s, y: 0.11 * s))
        path.addLine(to: CGPoint(x: 0.21 * s, y: 0.11 * s))
        pointer.path = path
        pointer.fillColor = nil
        pointer.strokeColor = .white
        pointer.lineWidth = 2.05 * scale
        pointer.lineCap = .round
        pointer.lineJoin = .round
        pointer.position = center
        disc.addSublayer(pointer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }

    /// Clicks belong to the button or bar around the mark.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        pointer.contentsScale = window?.backingScaleFactor ?? 2
    }

    /// Animations are dropped while a layer is in no window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        startMotion()
    }

    func show(_ palette: AlfredMark.Palette, motion: AlfredMark.Motion, strength: Float = 1) {
        if strength != disc.opacity {
            Self.change(seconds: self.palette == nil ? 0 : 0.2) { disc.opacity = strength }
        }
        if palette != self.palette {
            let isFirst = self.palette == nil
            self.palette = palette
            Self.change(seconds: isFirst ? 0 : 0.2) {
                for (layer, hex) in zip([disc] + rings, palette.colors) {
                    layer.backgroundColor = CGColor(
                        srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
                        green: CGFloat(hex >> 8 & 0xFF) / 255,
                        blue: CGFloat(hex & 0xFF) / 255,
                        alpha: 1
                    )
                }
            }
        }
        if motion != self.motion {
            self.motion = motion
            startMotion()
        }
    }

    private func startMotion() {
        voice = nil
        (rings + [pointer]).forEach { $0.removeAllAnimations() }
        if motion != .voice { setRingScales([1, 1, 1], seconds: 0.2) }
        guard window != nil else { return }

        switch motion {
        case .still:
            break
        case .voice:
            voice = VoiceMeterState.shared.$level.sink { [weak self] level in
                let v = CGFloat(level)
                self?.setRingScales([0.88 + v * 0.22, 0.78 + v * 0.42, 0.65 + v * 0.75], seconds: 0.12)
            }
        case .breathing:
            animateRings("transform.scale", from: 0.76, to: 1.16, seconds: 1.5, stagger: 0.4)
        case .pulsing:
            animateRings("opacity", from: 0.35, to: 1, seconds: 1.3, stagger: 0.3)
        case .tapping:
            let point = bounds.width / Self.side
            let tap = CAKeyframeAnimation(keyPath: "transform")
            tap.keyTimes = [0, 0.46, 0.58, 0.68, 0.8, 1]
            tap.values = [
                CATransform3DIdentity,
                CATransform3DIdentity,
                CATransform3DMakeTranslation(1.4 * point, 1.4 * point, 0),
                CATransform3DScale(CATransform3DMakeTranslation(-1.6 * point, -1.6 * point, 0), 0.93, 0.93, 1),
                CATransform3DIdentity,
                CATransform3DIdentity
            ]
            tap.timingFunctions = Array(repeating: CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1), count: 5)
            tap.duration = 1.7
            tap.repeatCount = .infinity
            pointer.add(tap, forKey: "motion")
        }
    }

    /// The same back-and-forth on every ring, each a little ahead of the one inside it.
    private func animateRings(_ keyPath: String, from: CGFloat, to: CGFloat, seconds: Double, stagger: Double) {
        for (index, ring) in rings.reversed().enumerated() {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = from
            animation.toValue = to
            animation.duration = seconds
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animation.timeOffset = stagger * Double(index)
            ring.add(animation, forKey: "motion")
        }
    }

    private func setRingScales(_ scales: [CGFloat], seconds: Double) {
        Self.change(seconds: window == nil ? 0 : seconds) {
            for (ring, scale) in zip(rings, scales) { ring.transform = CATransform3DMakeScale(scale, scale, 1) }
        }
    }

    private static func change(seconds: Double, _ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(seconds)
        CATransaction.setDisableActions(seconds == 0)
        body()
        CATransaction.commit()
    }
}

extension AlfredMark {
    /// Alfred's monochrome template mark for the macOS menu bar: geometric "A" chevron + top signal arc.
    static let menuBarImage: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: bounds.width / 100, y: bounds.height / 100)
            context.setLineJoin(.round)
            context.setLineCap(.round)
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))

            // Geometric "A" chevron
            context.setLineWidth(11.5)
            context.move(to: CGPoint(x: 20, y: 84))
            context.addLine(to: CGPoint(x: 50, y: 24))
            context.addLine(to: CGPoint(x: 80, y: 84))
            context.strokePath()

            // Crossbar
            context.setLineWidth(9.5)
            context.move(to: CGPoint(x: 33, y: 63))
            context.addLine(to: CGPoint(x: 67, y: 63))
            context.strokePath()

            // Top signal pulse arc
            context.setLineWidth(8.5)
            context.addArc(
                center: CGPoint(x: 50, y: 26),
                radius: 17,
                startAngle: 215 * .pi / 180,
                endAngle: 325 * .pi / 180,
                clockwise: false
            )
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Alfred"
        return image
    }()
}

import AppKit

// Eight poses on a 20-point grid. The far limbs trail the near ones by half a cycle.
final class Runner: NSView {
    private let sprite = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        sprite.frame = bounds
        sprite.magnificationFilter = .nearest
        sprite.contents = Self.frames[0]
        sprite.shadowColor = NSColor.white.cgColor
        sprite.shadowOpacity = 0.30
        sprite.shadowRadius = 2
        sprite.shadowOffset = .zero
        layer?.addSublayer(sprite)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func updateMotion() {
        let animate = !isHidden && window?.occlusionState.contains(.visible) == true
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && !UserDefaults.standard.bool(forKey: "reading")
        guard animate else {
            sprite.removeAnimation(forKey: "stride")
            return
        }
        guard sprite.animation(forKey: "stride") == nil else { return }
        let cycle = CAKeyframeAnimation(keyPath: "contents")
        cycle.values = Self.frames
        cycle.calculationMode = .discrete
        cycle.duration = 0.76
        cycle.repeatCount = .infinity
        sprite.add(cycle, forKey: "stride")
    }

    private static let frames: [CGImage] = {
        // Knee, ankle, elbow and hand in each phase of a rightward stride.
        typealias Joint = (Int, Int)
        let legs: [(Joint, Joint)] = [
            ((13,12),(16,16)), ((12,14),(13,18)), ((10,15),(9,18)), ((7,14),(4,17)),
            ((6,13),(2,12)), ((7,14),(3,11)), ((10,14),(5,14)), ((13,12),(9,16)),
        ]
        let arms: [(Joint, Joint)] = [
            ((6,6),(4,9)), ((7,8),(6,11)), ((9,10),(12,10)), ((12,9),(15,7)),
            ((14,8),(16,5)), ((13,9),(16,7)), ((10,10),(13,9)), ((7,8),(8,11)),
        ]
        return (0..<8).map { i in
            let c = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 80,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.translateBy(x: 0, y: 20)
            c.scaleBy(x: 1, y: -1)
            let bob = [0,1,1,0][i % 4]
            func block(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
                c.fill(CGRect(x: x, y: y, width: w, height: h))
            }
            func limb(_ a: Joint, _ b: Joint) {
                let steps = max(abs(b.0 - a.0), abs(b.1 - a.1))
                for n in 0...steps {
                    block(a.0 + (b.0 - a.0) * n / steps, a.1 + (b.1 - a.1) * n / steps, 2, 2)
                }
            }
            for phase in [(i + 4) % 8, i] {
                c.setFillColor(gray: phase == i ? 0.88 : 0.56, alpha: 1)
                let (knee, foot) = legs[phase]
                let (elbow, hand) = arms[phase]
                limb((9,10 + bob), knee)
                limb(knee, foot)
                block(foot.0, foot.1 + 1, 3, 1)
                limb((10,5 + bob), elbow)
                limb(elbow, hand)
            }
            block(11,1 + bob,4,4)
            block(10,5 + bob,4,3)
            block(9,7 + bob,4,3)
            block(8,9 + bob,4,3)
            return c.makeImage()!
        }
    }()
}

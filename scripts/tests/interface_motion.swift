import Foundation

@main
struct MotionChecks {
    static func main() {
        for level in InterfaceMotion.allCases {
            for flags in 0..<32 {
                let actual = level.resolved(reload: flags & 1 != 0, active: flags & 2 != 0,
                                            lowPower: flags & 4 != 0, reduced: flags & 8 != 0,
                                            playing: flags & 16 != 0)
                precondition(actual == (flags == 3 ? level : .off))
            }
            precondition(level.delay(-1) == 0)
            precondition(level.delay(4000) == level.delay(4))
            precondition(level.delay(4) <= 0.15)
            precondition((level.delay(1) > 0) == (level == .full))
        }
        let sizes: [(Double, Double)] = [(320, 412), (390, 654), (430, 751), (568, 180), (620, 250),
                     (750, 255), (850, 340), (1024, 716)]
        for (width, height) in sizes {
            for large in [false, true] {
                let size = CGSize(width: width, height: height)
                let layout = LaunchLayout(size: size, accessibilityText: large)
                precondition(layout.wide == (height < width && width > 570 && height < 480 && !large))
                precondition(layout.diameter >= 110 && layout.diameter <= 224)
                let available = size.width - 44 - layout.diameter
                precondition(layout.wide ? available >= 300 : available >= 0)
            }
        }
        print("Interface motion passed for 96 policy combinations, bounded stagger and 16 launch layouts")
    }
}

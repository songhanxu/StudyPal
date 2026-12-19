import SwiftUI

struct SplashView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var started = false
    let onFinished: () -> Void
    @State private var progress: CGFloat = 0
    @State private var textIn = false

    var body: some View {
        ZStack {
            Color("LaunchBackground")
            // Keep the book aligned with LaunchScreen.storyboard regardless of text size.
            BookFlipMark(progress: progress)
                .frame(width: 140, height: 176)
                .overlay(alignment: .top) {
                    VStack(spacing: 6) {
                        Text("学伴")
                            .font(.system(size: 30, weight: .semibold))
                            .tracking(6)
                        Text("懂你的 AI 学习教练")
                            .font(.subheadline)
                            .opacity(0.85)
                    }
                    .fixedSize()
                    .foregroundStyle(.white)
                    .opacity(textIn ? 1 : 0)
                    .offset(y: textIn ? 164 : 172)
                }
                .offset(y: -58)
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("学伴，懂你的 AI 学习教练")
        .onChange(of: scenePhase, initial: true) { _, phase in
            // The system launch screen can still cover the first SwiftUI frame.
            guard phase == .active, !started else { return }
            started = true
            play()
        }
    }

    private func play() {
        guard !reduceMotion else {
            textIn = true
            onFinished()
            return
        }
        withAnimation(.linear(duration: 1.6), completionCriteria: .logicallyComplete) {
            progress = 1
        } completion: {
            onFinished()
        }
        withAnimation(.easeOut(duration: 0.5).delay(0.95)) { textIn = true }
    }
}

private struct BookFlipMark: View, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { context, size in
            // StudyIcon.png 的书形边界为 (207, 327) 到 (817, 775)。
            let scale = min(size.width / 650, size.height / 816)
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -512, y: -551)

            drawPage(in: &context, angle: .pi)
            drawPage(in: &context, angle: 0)
            for start: CGFloat in [0, 0.40] {
                let t = (progress - start) / 0.60
                guard t > 0, t < 1 else { continue }
                let eased = t * t * (3 - 2 * t)
                drawPage(in: &context, angle: .pi * eased)
            }
        }
    }

    private func drawPage(in context: inout GraphicsContext, angle: CGFloat) {
        // 以书脊为轴，外缘随翻转抬起，靠近书脊的部分略微先行。
        let lift = sin(angle)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let u = x / 282
            let turn = angle + 0.34 * lift * (1 - u)
            return CGPoint(x: 512 + x * cos(turn),
                           y: y - lift * u * (112 + (550 - y) * 0.22))
        }

        var page = Path()
        page.move(to: point(0, 414))
        page.addQuadCurve(to: point(282, 359), control: point(128, 326))
        page.addLine(to: point(282, 700))
        page.addQuadCurve(to: point(0, 752), control: point(128, 671))
        page.closeSubpath()
        context.fill(page, with: .color(Color("LaunchBackground")))
        context.fill(page, with: .color(.white.opacity(0.25 * lift)))
        context.stroke(page, with: .color(.white),
                       style: StrokeStyle(lineWidth: 46 - 24 * lift, lineJoin: .round))

        var lines = Path()
        for y: CGFloat in [480, 552] {
            lines.move(to: point(62, y))
            lines.addQuadCurve(to: point(212, y), control: point(137, y))
        }
        context.stroke(lines, with: .color(.white),
                       style: StrokeStyle(lineWidth: 24 - 12 * lift, lineCap: .round))
    }
}

import SwiftUI

struct CapturingBody: View {
    var reduceMotion: Bool

    private var title: String { Copy.t("正在抓取当前页", "Capturing the current page") }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)
            VStack(spacing: 12) {
                StatusMark(tone: .capture, spinning: true, reduceMotion: reduceMotion)
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Palette.run)
                Text(Copy.t("正在获取网页地址、正文和截图。", "Getting the address, page text and screenshot."))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                meter
            }
            .frame(maxWidth: 280)
            Spacer(minLength: 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private var meter: some View {
        let freeze = reduceMotion || ProcessInfo.processInfo.arguments.contains("--preview")
        ZStack(alignment: .leading) {
            Capsule()
                .fill(Palette.panel2)
                .frame(width: 88, height: 3)
            if freeze {
                Capsule()
                    .fill(Palette.text)
                    .frame(width: 36, height: 3)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30, paused: false)) { timeline in
                    let t = timeline.date.timeIntervalSinceReferenceDate
                    let phase = t.truncatingRemainder(dividingBy: 1.15) / 1.15
                    let x = 52 * (0.5 - 0.5 * cos(phase * .pi * 2))
                    Capsule()
                        .fill(Palette.text)
                        .frame(width: 36, height: 3)
                        .offset(x: x)
                }
                .frame(width: 88, height: 3)
            }
        }
        .accessibilityHidden(true)
    }
}

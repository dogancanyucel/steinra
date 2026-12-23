import AppKit
import SwiftUI
import PulseCore

/// The frame History's charts share: dashed value lines with their labels on the trailing side, time labels under the
/// plot, and the marks `content` draws in the plot's size. Shapes and text only — Swift Charts took about 40 MB of
/// graphics memory on every redraw (T55, 2026-11-20; `LiveDrawingTests`).
///
/// Laid out left to right in every language, as Swift Charts drew a time axis: the marks and the labels share one
/// coordinate space, and a mirrored axis would put the newest reading on the left. The labels' own text keeps its
/// direction.
struct PlotFrame<Marks: View>: View {
    @Environment(\.pulseTheme) private var theme
    let from: Double, to: Double
    /// From 0 up; the last is the top of the scale (`ChartAxis.values`).
    let values: [Double]
    let times: [Double]
    let valueText: (Double) -> String
    let timeText: (Double) -> String
    @ViewBuilder let marks: (CGSize) -> Marks

    private let labelGap: CGFloat = 6, timeHeight: CGFloat = 16
    /// As wide as the widest value label, as Windows draws it: a unit spelled out was cut (Georgian's "20 გიგაბაიტი" takes 67 pt, T206).
    private var labelWidth: CGFloat {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        return max(44, (values.map { (valueText($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0).rounded(.up) + 2)
    }
    /// A time label's box (wider than any label) and how near an end its tick may sit before the label turns to it.
    private let labelBox: CGFloat = 120, edgeRoom: CGFloat = 30

    var body: some View {
        let labelWidth = labelWidth
        GeometryReader { geo in
            let plot = CGSize(width: max(geo.size.width - labelWidth - labelGap, 1), height: max(geo.size.height - timeHeight, 1))
            let top = max(values.last ?? 1, 0.0001)
            ZStack(alignment: .topLeading) {
                ValueLines(fractions: values.map { $0 / top })
                    .stroke(theme.track, style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    .frame(width: plot.width, height: plot.height)
                marks(plot).frame(width: plot.width, height: plot.height)
                ForEach(values, id: \.self) { v in
                    Text(valueText(v)).font(.system(size: 10)).monospacedDigit().foregroundStyle(theme.dim).lineLimit(1)
                        .frame(width: labelWidth, alignment: .leading)
                        .position(x: plot.width + labelGap + labelWidth / 2, y: plot.height * (1 - v / top))
                }
                ForEach(times, id: \.self) { t in
                    let x = plot.width * (t - from) / max(to - from, 1)
                    // A label is centred on its tick, except near an end of the axis, where it starts or ends at the
                    // tick: centred, "Oct 17" at the axis's start spilled past the card's edge.
                    let edge = min(edgeRoom, plot.width / 4)
                    let align: Alignment = x < edge ? .leading : x > plot.width - edge ? .trailing : .center
                    let shift: CGFloat = align == .leading ? labelBox / 2 : align == .trailing ? -labelBox / 2 : 0
                    Text(timeText(t)).font(.system(size: 10)).monospacedDigit().foregroundStyle(theme.dim).lineLimit(1).fixedSize()
                        .frame(width: labelBox, alignment: align)
                        .position(x: x + shift, y: plot.height + timeHeight / 2 + 1)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// Horizontal lines across the plot at the given heights (0 is the foot, 1 the top).
private struct ValueLines: Shape {
    let fractions: [Double]
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for f in fractions {
            let y = rect.maxY - f * rect.height
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}

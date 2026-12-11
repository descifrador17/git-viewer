import GitViewerCore
import SwiftUI

/// One row of the commit graph. Edges run to the row's top and bottom edges so rows join up.
struct GraphCell: View {
    let row: GraphRow
    let hollow: Bool   // merges and the uncommitted row

    static let laneWidth: CGFloat = 12
    static let palette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .yellow, .red]

    static func x(_ lane: Int) -> CGFloat { CGFloat(lane) * laneWidth + 8 }
    static func color(_ i: Int) -> Color { palette[i % palette.count] }

    var body: some View {
        Canvas { ctx, size in
            let mid = size.height / 2
            for e in row.edges {
                var p = Path()
                let (y0, y1) = e.half == .top ? (CGFloat(0), mid) : (mid, size.height)
                let (x0, x1) = (Self.x(e.from), Self.x(e.to))
                p.move(to: CGPoint(x: x0, y: y0))
                if x0 == x1 {
                    p.addLine(to: CGPoint(x: x1, y: y1))
                } else {
                    let dy = (y1 - y0) / 2
                    p.addCurve(to: CGPoint(x: x1, y: y1), control1: CGPoint(x: x0, y: y0 + dy), control2: CGPoint(x: x1, y: y1 - dy))
                }
                ctx.stroke(p, with: .color(Self.color(e.color)), lineWidth: 2)
            }
            let r: CGFloat = 4
            let dot = Path(ellipseIn: CGRect(x: Self.x(row.column) - r, y: mid - r, width: r * 2, height: r * 2))
            ctx.fill(dot, with: .color(hollow ? Color(nsColor: .windowBackgroundColor) : Self.color(row.color)))
            ctx.stroke(dot, with: .color(Self.color(row.color)), lineWidth: 2)
        }
    }
}

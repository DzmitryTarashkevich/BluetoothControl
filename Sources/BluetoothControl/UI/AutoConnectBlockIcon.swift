import SwiftUI

/// Stop sign with an open hand, sized to remain legible in the menu.
struct AutoConnectBlockIcon: View {
    var size: CGFloat = 17

    var body: some View {
        ZStack {
            StopOctagon()
                .stroke(style: StrokeStyle(lineWidth: size * 0.065, lineJoin: .round))
            Image(systemName: "hand.raised.fill")
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.69, height: size * 0.69)
                .offset(x: size / 36)
        }
        .frame(width: size, height: size)
    }
}

private struct StopOctagon: Shape {
    func path(in rect: CGRect) -> Path {
        let inset = rect.width * 0.033
        let bounds = rect.insetBy(dx: inset, dy: inset)
        let cut = bounds.width * 0.29
        var path = Path()
        path.move(to: CGPoint(x: bounds.minX + cut, y: bounds.minY))
        path.addLine(to: CGPoint(x: bounds.maxX - cut, y: bounds.minY))
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.minY + cut))
        path.addLine(to: CGPoint(x: bounds.maxX, y: bounds.maxY - cut))
        path.addLine(to: CGPoint(x: bounds.maxX - cut, y: bounds.maxY))
        path.addLine(to: CGPoint(x: bounds.minX + cut, y: bounds.maxY))
        path.addLine(to: CGPoint(x: bounds.minX, y: bounds.maxY - cut))
        path.addLine(to: CGPoint(x: bounds.minX, y: bounds.minY + cut))
        path.closeSubpath()
        return path
    }
}

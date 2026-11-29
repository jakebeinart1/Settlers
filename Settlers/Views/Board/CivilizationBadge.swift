import SwiftUI

/// The empire's painted landmark stays visible at both tiers. Every city flies
/// the same gold pennant so its tier is recognizable even on a fitted board.
struct CivilizationBadge: View {
    let civilization: Civilization
    let isCity: Bool
    let size: CGFloat

    var body: some View {
        landmark
            .frame(width: size, height: size)
            .overlay(alignment: .topTrailing) {
                if isCity {
                    PennantGlyph()
                        .fill(CatanTheme.cityPennantGold)
                        .overlay(PennantGlyph().stroke(.black, style: StrokeStyle(
                            lineWidth: max(0.8, size * 0.033), lineJoin: .round)))
                        .frame(width: size * 0.44, height: size * 0.44)
                        .offset(x: size * 0.035, y: -size * 0.06)
                }
            }
    }

    @ViewBuilder
    private var landmark: some View {
        if let imageName = civilization.paintedPieceImageName(isCity: isCity) {
            Image(imageName).resizable().scaledToFit()
        } else {
            vectorBadge
        }
    }

    private var vectorBadge: some View {
        let shape = civilization.pieceShape()
        let strokeWidth = max(1, size * 0.045)
        return ZStack {
            if let backing = civilization.backingFill() {
                backing
                    .fill(civilization.accentColor)
                    .overlay(backing.stroke(.black, lineWidth: strokeWidth))
            }
            shape
                .fill(civilization.accentColor)
                .overlay(shape.stroke(.black, lineWidth: strokeWidth))
            civilization.etchDetail()
                .stroke(.black, lineWidth: strokeWidth * 0.7)
        }
    }
}

/// The civilization's board piece presented as a compact heraldic mark.
///
/// HUDs previously paired an ownership-color dot with an unrelated SF Symbol
/// (sun, bolt, crown), while the map used painted settlements. A player then
/// had to learn two logo systems for the same opponent. This crest reuses the
/// exact settlement artwork from `CivilizationBadge`; the dark seal and exact
/// accent ring only give that irregular transparent art a reliable footprint
/// on light, dark and textured surfaces.
struct CivilizationCrest: View {
    let civilization: Civilization
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.42))
            Circle()
                .strokeBorder(Color.black.opacity(0.9), lineWidth: max(1, size * 0.11))
            Circle()
                .inset(by: max(1, size * 0.055))
                .strokeBorder(civilization.accentColor, lineWidth: max(1, size * 0.075))
            CivilizationBadge(
                civilization: civilization,
                isCity: false,
                size: size * 0.72
            )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A broad swallowtail and a single outlined mast stay legible at icon size.
struct PennantGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.73, y: rect.minY + rect.height * 0.30))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.60))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.16, y: rect.minY + rect.height * 0.60))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.16, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}

import CatanEngine
import SwiftUI

/// The picture above each walkthrough card, drawn from the game's own art -
/// the same tile paintings, resource cards and civilization pieces a player
/// meets on the board - so "this is a settlement" points at the actual thing.
///
/// Pieces are shown as Rome's, the default civilization, rather than the
/// player's own: this screen opens from the menu, before any game has chosen.
///
/// Resources, landmarks, number tokens and the robber reuse the gameplay
/// renderers so the walkthrough stays current when the board art changes.
struct HowToPlayIllustration: View {
    let kind: HowToPlayContent.Illustration

    private static let showcaseCivilization = Civilization.rome
    private static let gold = SettingsChrome.ornamentGold

    var body: some View {
        switch kind {
        case .terrain: terrain
        case .settlement: piece(isCity: false, size: 110)
        case .city: piece(isCity: true, size: 130)
        case .road: road
        case .dice: dice
        case .robber: robber
        case .cards: cards
        case .trade: trade
        case .victory: victory
        }
    }

    private var terrain: some View {
        HStack(spacing: 6) {
            ForEach(Resource.allCases, id: \.self) { resource in
                VStack(spacing: 6) {
                    HexTile(imageName: CatanTheme.textureImageName(for: .resource(resource)))
                        .frame(width: 56, height: 64)
                    ResourceIcon(resource: resource, size: 24)
                    Text(resource.rawValue.capitalized)
                        .font(.system(size: 11, weight: .semibold, design: .serif))
                }
            }
        }
    }

    private func piece(isCity: Bool, size: CGFloat) -> some View {
        CivilizationBadge(civilization: Self.showcaseCivilization, isCity: isCity, size: size)
            .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
    }

    private var road: some View {
        HStack(spacing: -6) {
            piece(isCity: false, size: 60)
            // The board's road: the civilization's accent over a near-black
            // border (`BoardView.roadViews`), in the same civilization as the
            // settlement beside it.
            Capsule()
                .fill(Self.showcaseCivilization.accentColor)
                .padding(3)
                .background(Capsule().fill(Color.black.opacity(0.9)))
                .frame(width: 110, height: 18)
                .shadow(color: .black.opacity(0.4), radius: 1.2, y: 1)
                .rotationEffect(.degrees(-20))
            Circle()
                .stroke(Self.gold, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                .frame(width: 40, height: 40)
        }
    }

    private var dice: some View {
        HStack(spacing: 14) {
            GameView.DieFaceView(value: 3, size: 56)
            GameView.DieFaceView(value: 5, size: 56)
            Text("=")
                .font(.system(size: 40, weight: .bold, design: .serif))
                .foregroundStyle(.white.opacity(0.6))
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                TileDrawing.drawNumberToken(8, at: center, size: 80, in: context)
            }
            .frame(width: 64, height: 64)
        }
    }

    private var robber: some View {
        ZStack {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let geometry = HexGeometry(origin: center, size: size.height / 2)
                let tile = Tile(coordinate: HexCoordinate(q: 0, r: 0), kind: .resource(.grain), numberToken: 9)
                TileDrawing.drawTile(tile, geometry: geometry, in: context)
                TileDrawing.drawRobber(at: tile.coordinate, number: tile.numberToken, geometry: geometry, in: context)
            }
            .frame(width: 120, height: 138)
            HStack(spacing: 4) {
                GameView.DieFaceView(value: 3, size: 30)
                GameView.DieFaceView(value: 4, size: 30)
            }
            .offset(x: 84, y: -52)
        }
    }

    private var cards: some View {
        HStack(spacing: -4) {
            devCard(.knight, tilt: -10)
            devCard(.roadBuilding, tilt: 0)
            devCard(.victoryPoint, tilt: 10)
        }
    }

    /// Drawn as `DevCardPopupView`'s hand tile draws a card.
    private func devCard(_ type: DevCardType, tilt: Double) -> some View {
        VStack(spacing: 8) {
            Image(systemName: DevCardStyle.icon(for: type)).font(.system(size: 30))
            Text(DevCardStyle.shortName(for: type))
                .font(.system(size: 12, weight: .bold, design: .serif))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(.white)
        .frame(width: 84, height: 112)
        .background {
            // Opaque underneath so the overlapping cards do not show through
            // each other; the tint on top is the hand tile's own.
            RoundedRectangle(cornerRadius: 11).fill(SettingsChrome.plaqueFill)
            RoundedRectangle(cornerRadius: 11).fill(DevCardStyle.color(for: type).opacity(0.48).gradient)
        }
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.28), lineWidth: 1))
        .rotationEffect(.degrees(tilt))
    }

    private var trade: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { _ in ResourceIcon(resource: .wool, size: 44) }
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Self.gold)
            ResourceIcon(resource: .ore, size: 44)
        }
    }

    private var victory: some View {
        ZStack {
            Image(systemName: "star.fill")
                .font(.system(size: 130))
                .foregroundStyle(Self.gold)
            Text("\(Ruleset.forMode(.classic).defaultVictoryPointTarget)")
                .font(.system(size: 38, weight: .black, design: .serif))
                .foregroundStyle(.black)
                .offset(y: 6)
        }
    }
}

/// One tile as the board draws it (`TileDrawing`): a sand frame, and the
/// painting clipped to a hexagon inset to 86% inside it.
private struct HexTile: View {
    let imageName: String

    var body: some View {
        ZStack {
            HexagonShape().fill(CatanTheme.desert)
            HexagonShape().stroke(Color.black.opacity(0.18), lineWidth: 1)
            Image(imageName)
                .resizable().scaledToFill()
                .clipShape(HexagonShape())
                .overlay(HexagonShape().stroke(Color.black.opacity(0.22), lineWidth: 1))
                .scaleEffect(0.86)
        }
    }
}

/// How often each total of two dice comes up: a bar per total, its height the
/// number of the 36 combinations that roll it, matching the dots on the tokens.
/// Bars take the board token's colours (6 and 8 red, the rest dark); 7 is the
/// robber's and pays nobody, so it is drawn as the robber's dark disc.
struct RollOddsChart: View {
    private static let totals = Array(2...12)
    private static let barUnit: CGFloat = 14

    /// `DiceOdds.pips` is zero for 7 because no hex carries it; the dice still
    /// roll it six ways, and the chart is about the dice.
    private static func ways(_ total: Int) -> Int { total == 7 ? 6 : DiceOdds.pips(for: total) }

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Self.totals, id: \.self) { bar($0) }
            }
            Text("Ways to roll each total, out of 36")
                .font(.system(size: 12, design: .serif))
                .foregroundStyle(.white.opacity(0.7))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Chart: 7 rolls 6 ways in 36, 6 and 8 five, 5 and 9 four, 4 and 10 three, 3 and 11 two, 2 and 12 one")
    }

    private func bar(_ total: Int) -> some View {
        let ways = Self.ways(total)
        let hot = total == 6 || total == 8
        return VStack(spacing: 3) {
            Text("\(ways)")
                .font(.system(size: 11, weight: .bold, design: .serif))
                .foregroundStyle(.white.opacity(0.8))
            RoundedRectangle(cornerRadius: 3)
                .fill(total == 7 ? Color.black.opacity(0.75) : (hot ? CatanTheme.hotNumber : CatanTheme.numberTokenBackground))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(CatanTheme.numberTokenEdge, lineWidth: 1))
                .frame(height: CGFloat(ways) * Self.barUnit)
            Text("\(total)")
                .font(.system(size: 13, weight: .bold, design: .serif))
                .foregroundStyle(hot ? CatanTheme.hotNumber : .white)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A pointy-top hexagon filling its frame.
private struct HexagonShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.25))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.75))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.75))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.25))
            path.closeSubpath()
        }
    }
}

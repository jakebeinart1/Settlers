import CatanEngine
import SwiftUI
import Testing
@testable import Settlers

/// Count runs of ink on a phone-scale raster. Counting model values alone would
/// miss a garrison or robber painted across the outermost dot.
@MainActor
struct BoardTokenArtworkTests {
    private let scale: CGFloat = 3
    private let hexSize: CGFloat = 24
    private let center = CGPoint(x: 24, y: 24)

    @Test func fittedVastCityShortcutsKeepTheirFullTargetAndResolveNearestSettlement() {
        let board = BoardGenerator.standard(.vast)
        let geometry = HexGeometry(origin: center, size: 23)
        let corners = board.corners(of: .init(q: 0, r: 0))
        let first = corners[0], other = corners[2]
        let a = geometry.vertexPosition(first, board: board)
        let b = geometry.vertexPosition(other, board: board)
        #expect(VertexTapTarget.touchDiameter == 44)
        for candidates in [[first, other], [other, first]] {
            for (fraction, expected) in [(0.48, first), (0.52, other)] {
                let touch = CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
                #expect(BoardDropTargetResolver.nearestCity(to: touch, among: candidates, board: board, geometry: geometry) == expected)
            }
        }
    }

    @Test(arguments: [2, 3, 4, 5, 6, 8, 9, 10, 11, 12])
    func ordinaryHarvestAndBlockedTokensDisplayEveryPip(_ number: Int) throws {
        let coordinate = HexCoordinate(q: 0, r: 0)
        let geometry = HexGeometry(origin: center, size: hexSize)
        let radius = hexSize * 0.35
        for blocked in [false, true] {
            let tile = Tile(coordinate: coordinate, kind: blocked ? .resource(.lumber) : .resourceChoice, numberToken: number)
            let garrison = TileDrawing.GarrisonMark(strength: 4, ownerColor: .blue)
            let view = Canvas { context, _ in
                if blocked {
                    TileDrawing.drawTile(tile, geometry: geometry, garrison: garrison, in: context)
                    TileDrawing.drawRobber(at: coordinate, number: number, garrison: garrison, geometry: geometry, in: context)
                } else {
                    NavalArtwork.drawResourceChoice(tile, geometry: geometry, in: context)
                }
            }.frame(width: center.x * 2, height: center.y * 2)
            let image = try render(view)
            let row = try greenChannel(in: image, at: center.y + radius * 0.53,
                                       from: center.x - radius * 0.73, to: center.x + radius * 0.73)
            let dots = row.map { blocked ? $0 > 160 : $0 < 115 }
            let runs = zip(dots, [false] + dots).filter { $0 && !$1 }.count
            #expect(runs == DiceOdds.pips(for: number), "Number \\(number), blocked \\(blocked)")
            if blocked {
                let mask = TileDrawing.robberBadgeFrame(at: coordinate, number: number, geometry: geometry)
                let hood = try greenChannel(in: image, at: mask.midY - mask.height * 0.15,
                                            from: mask.midX - mask.width * 0.19, to: mask.midX + mask.width * 0.19)
                #expect(hood.contains { $0 > 200 }, "The dark robber piece must carry its light mask")
            }
        }
    }

    @Test(arguments: Civilization.allCases)
    func everyPaintedCityFliesAPennantAboveItsLandmark(_ civilization: Civilization) throws {
        let size: CGFloat = 26
        let padding: CGFloat = 4
        for isCity in [false, true] {
            let image = try render(CivilizationBadge(civilization: civilization, isCity: isCity, size: size)
                .padding(padding).background(Color.black))
            // Above the art's bounds, only a city's gold flag can paint here.
            let flag = try greenChannel(in: image, at: padding - size * 0.025,
                                        from: padding + size * 0.68, to: padding + size * 0.86)
            #expect(flag.contains { $0 > 110 } == isCity)
        }
    }

    private func render<V: View>(_ view: V) throws -> CGImage {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        return try #require(renderer.cgImage)
    }

    /// A one-pixel-high crop keeps the top-origin sample independent of the
    /// renderer's colour layout and Core Graphics' bottom-origin coordinates.
    private func greenChannel(in image: CGImage, at y: CGFloat, from minX: CGFloat, to maxX: CGFloat) throws -> [UInt8] {
        let first = Int(ceil(minX * scale))
        let width = Int(floor(maxX * scale)) - first + 1
        let row = try #require(image.cropping(to: CGRect(x: first, y: Int(floor(y * scale)), width: width, height: 1)))
        var rgba = [UInt8](repeating: 0, count: width * 4)
        try rgba.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(data: bytes.baseAddress, width: width, height: 1,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(row, in: CGRect(x: 0, y: 0, width: width, height: 1))
        }
        return stride(from: 1, to: rgba.count, by: 4).map { rgba[$0] }
    }
}

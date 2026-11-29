import SwiftUI
import CatanEngine

/// Read-only spatial semantics for inspect mode.
///
/// The board's ordinary accessibility elements are commands: build here or
/// move the robber here. Mandatory discard must remove those actions without
/// turning the position into one generic, content-free "Game board" element.
/// These markers preserve the tile, port, road and building facts at their
/// actual screen locations while exposing no action and accepting no touch.
struct BoardInspectionSemantics: View {
    let state: GameState
    let geometry: HexGeometry
    let boardCenter: CGPoint
    let playerIdentity: (PlayerID) -> PlayerIdentity

    private var visibleBoard: Board { state.mode == .naval ? Naval.visibleBoard(in: state) : state.board }

    var body: some View {
        ZStack {
            ForEach(visibleBoard.tiles.filter { $0.kind != .fog }, id: \.coordinate) { tile in
                marker(
                    at: geometry.center(of: tile.coordinate),
                    label: tileLabel(tile),
                    identifier: AccessibilityID.Board.inspectionTile(tile.coordinate)
                )
            }

            let portPoints = TileDrawing.portIconPoints(board: visibleBoard, geometry: geometry, boardCenter: boardCenter)
            ForEach(Array(visibleBoard.ports.enumerated()), id: \.offset) { index, port in
                marker(
                    at: portPoints[index],
                    label: Self.portLabel(port),
                    identifier: AccessibilityID.Board.inspectionPort(index)
                )
            }

            ForEach(state.players, id: \.id) { player in
                ForEach(player.settlements.sorted(), id: \.self) { vertex in
                    buildingMarker(vertex, player: player.id, kind: "Settlement")
                }
                ForEach(player.cities.sorted(), id: \.self) { vertex in
                    buildingMarker(vertex, player: player.id, kind: "City")
                }
                ForEach(player.roads.sorted(), id: \.self) { edge in
                    marker(
                        at: geometry.edgeMidpoint(edge, board: state.board),
                        label: "\(playerIdentity(player.id).displayName) road",
                        identifier: AccessibilityID.Board.inspectionRoad(edge)
                    )
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func buildingMarker(_ vertex: VertexID, player: PlayerID, kind: String) -> some View {
        marker(
            at: geometry.vertexPosition(vertex, board: state.board),
            label: "\(playerIdentity(player).displayName) \(kind.lowercased())",
            identifier: AccessibilityID.Board.inspectionBuilding(vertex)
        )
    }

    private func marker(at point: CGPoint, label: String, identifier: String) -> some View {
        Color.white.opacity(0.001)
            .frame(width: 44, height: 44)
            .position(point)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityIdentifier(identifier)
            .accessibilityRespondsToUserInteraction(false)
    }

    private func tileLabel(_ tile: Tile) -> String {
        let robber = tile.coordinate == state.board.robberTile ? ", blocked by the robber" : ""
        let description = tile.boardAccessibilityDescription
        return description.prefix(1).uppercased() + description.dropFirst() + robber
    }

    static func portLabel(_ port: CatanEngine.Port) -> String {
        switch port.kind {
        case .generic:
            return "Three for one port"
        case .resource(let resource):
            return "Two \(resource.rawValue) for one port"
        }
    }
}

extension Tile {
    /// Announce the same public odds that the dots show. Fog and desert carry no token.
    var boardAccessibilityDescription: String {
        let name = switch kind {
        case .resource(let resource): resource.rawValue
        case .desert: "desert"
        case .sea: "sea"
        case .resourceChoice: "resource choice"
        case .fog: "unexplored territory"
        }
        guard kind.produces, let numberToken else { return "\(name) tile" }
        let ways = DiceOdds.pips(for: numberToken)
        return "\(name) tile, number \(numberToken), \(ways) \(ways == 1 ? "chance" : "chances") in 36"
    }
}

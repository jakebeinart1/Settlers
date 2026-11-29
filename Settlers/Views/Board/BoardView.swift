import SwiftUI
import CatanEngine

/// The fitted hex-board renderer for canonical pieces and uncommitted spatial
/// proposals.
///
/// `BoardDecisionPresentation` is the complete rendering contract: this view
/// never reconstructs legality and never emits a `GameMove`. Taps, drags,
/// VoiceOver activation, and UI automation all send one typed `BoardTarget`
/// through `onSelectTarget`; confirmation remains outside the board. The layer
/// order is deliberate and load-bearing: legal-target hints sit below committed
/// pieces, while unmistakably provisional previews sit above them.
public struct BoardView: View {
    public let state: GameState
    public let playerIdentity: (PlayerID) -> PlayerIdentity
    public let decision: BoardDecisionPresentation?
    public let onSelectTarget: (BoardTarget) -> Void
    /// False during inspect-only mandatory decisions. The board stays visible,
    /// but vertex, edge and tile command targets leave both hit testing and
    /// the accessibility tree. Non-mutating camera gestures can remain on the
    /// board container independently when the board gains them.
    public let allowsGameCommands: Bool
    /// Only the active seat's affordable city moves. Empty on inspection and replay boards.
    public let cityUpgradeVertices: [VertexID]
    /// Tiles matching the most recent dice roll, briefly outlined right
    /// after a roll - purely a visual cue for where production came from,
    /// distinct from a board decision's legal robber destinations. Both can
    /// technically be present, though a mandatory robber move follows a 7,
    /// which has no producing tiles to highlight.
    public let rollHighlightTiles: Set<HexCoordinate>
    /// Replay scrubbing selects a complete historical frame. Live insertion
    /// and discovery animations would briefly show a different board from its
    /// score and caption, so replay opts out while retaining its camera pose.
    public let animatesStateChanges: Bool
    /// Movie frames use the fitted world with no nonfunctional navigation UI.
    /// Live and interactive replay retain their existing camera controls.
    var showsNavigationControls = true
    /// Victory cutscene only; see `BoardViewSpotlight.swift`.
    var spotlight: BoardSpotlight?

    @Environment(\.accessibilityReduceMotion) var reduceMotion

    // The two below are the camera's state. They are internal rather than
    // private because everything that READS them lives in
    // `BoardViewCamera.swift`; `@State` has to be declared on the type itself,
    // so the storage cannot move to the extension with its behaviour.
    //
    // There is deliberately NO stored fit here. A stored fit is what the
    // previous version of this file had, and it is what made the board's size
    // depend on the session's history rather than on the frame - see
    // `solvedFit` for the full account.

    /// Zoom/pan on top of the solved fit. Reset by the recenter control and
    /// by a new board.
    @State var camera: BoardCamera = .fitted

    /// An explicit World excursion remembers the user's local pose, never a
    /// fitted geometry or a container measurement. Return restores that pose.
    @State var navalReturnCamera: BoardCamera?

    /// The camera each gesture started from. A gesture's value is cumulative
    /// from its own start, so it must compose with the camera as it was when
    /// the fingers went down, not with the camera as it was one frame ago -
    /// composing with the latter squares the magnification every frame.
    @State var gestureAnchor: BoardCamera?

    @State var retiringMist: Set<HexCoordinate> = []
    @State var mistProgress: CGFloat = 1
    /// Captured drag ownership and cancellation-reset finger feedback. Kept
    /// apart from the pinch anchor so piece drags cannot pan the camera.
    @State var boardDrag: BoardGestureRouter?
    @GestureState var boardDragLocation: CGPoint?

    public init(
        state: GameState,
        playerIdentity: @escaping (PlayerID) -> PlayerIdentity = CatanTheme.playerIdentity,
        decision: BoardDecisionPresentation?,
        onSelectTarget: @escaping (BoardTarget) -> Void,
        allowsGameCommands: Bool = true,
        cityUpgradeVertices: [VertexID] = [],
        rollHighlightTiles: Set<HexCoordinate> = [],
        animatesStateChanges: Bool = true
    ) {
        self.state = state
        self.playerIdentity = playerIdentity
        self.decision = decision
        self.onSelectTarget = onSelectTarget
        self.allowsGameCommands = allowsGameCommands
        self.cityUpgradeVertices = cityUpgradeVertices
        self.rollHighlightTiles = rollHighlightTiles
        self.animatesStateChanges = animatesStateChanges
        board = state.mode == .naval ? Naval.visibleBoard(in: state) : state.board
        _camera = State(initialValue: state.mode == .naval ? Self.navalHomeCamera : .fitted)
    }

    /// Built once per view. A computed property rebuilt the naval world on
    /// every read - three times per road edge per frame - which was ~65% of
    /// the main thread in a naval match and timed out the full-match UI test.
    let board: Board

    func staticWorldOverview() -> Self {
        var overview = self
        overview.showsNavigationControls = false
        overview._camera = State(initialValue: .fitted)
        return overview
    }

    /// Production is public presentation. Reading the authoritative naval
    /// world here used to disclose unreached islands through their roll rings.
    static func productionHighlights(in state: GameState, forRoll roll: Int) -> Set<HexCoordinate> {
        let visible = Naval.visibleBoard(in: state)
        return Set(visible.tiles.filter {
            $0.kind.produces && $0.numberToken == roll && $0.coordinate != state.board.robberTile
        }.map(\.coordinate))
    }

    public var body: some View {
        GeometryReader { proxy in
            // A plain cosmetic margin, and nothing more. It used to be 16pt
            // standing in for the port badges' overhang, because
            // `fittedGeometry` measured only the tile corners and something had
            // to cover what was drawn outside them. That guess is now
            // redundant: the fit measures the badges and reserves the vertex
            // rings itself, so leaving 16 here reserved the same space a second
            // time and visibly shrank the board.
            let viewport = worldViewport(in: proxy.size)
            let fit = applicableFit(for: board, in: viewport)
            let center = CGPoint(x: viewport.width / 2, y: viewport.height / 2)
            let geometry = camera.applied(to: fit.geometry, containerCenter: center)
            let boardCenter = Self.boardCenter(for: board, geometry: geometry)
            let ownership = Ownership(players: state.players)
            let lens = spotlightLens(fit: fit, container: viewport)

            ZStack {
                boardCanvas(geometry: geometry, boardCenter: boardCenter)

                if state.mode == .naval {
                    NavalMistLayer(
                        hidden: board.tiles.filter { $0.kind == .fog }.map(\.coordinate),
                        retiring: retiringMist, geometry: geometry, progress: mistProgress,
                        drifts: !reduceMotion
                    )
                    if let decision, decision.intent == .sailShip || decision.intent == .buildShip {
                        NavalSailingRangeLayer(decision: decision, geometry: geometry, playerIdentity: playerIdentity)
                    }
                    NavalHarborLayer(board: board, geometry: geometry, boardCenter: boardCenter,
                                     exposesSemantics: allowsGameCommands)
                }

                if !allowsGameCommands {
                    BoardInspectionSemantics(
                        state: state,
                        geometry: geometry,
                        boardCenter: boardCenter,
                        playerIdentity: playerIdentity
                    )
                }

                // Interactive target layers remain below every canonical
                // piece. This prevents a road glow from repainting a
                // settlement at their shared vertex while hit testing still
                // falls through the non-interactive piece layers above it.
                if allowsGameCommands, let decision {
                    BoardDecisionTargetLayer(
                        board: board,
                        decision: decision,
                        geometry: geometry,
                        onSelectTarget: onSelectTarget
                    )
                } else if allowsGameCommands {
                    cityUpgradeTargets(geometry: geometry)
                }

                roadViews(geometry: geometry)

                if let decision, !decision.selectedEdges.isEmpty {
                    stagedRoadPreview(for: decision, geometry: geometry)
                }

                // Drawn as its own layer, above roads (which the base tile
                // `Canvas` sits behind - a rolled tile's own ring used to be
                // drawn as part of that same `Canvas`, so any road crossing
                // near the tile's edge could visually cut into it) but below
                // buildings, so the ring never covers a settlement/city sitting
                // right on the tile's corner.
                if !rollHighlightTiles.isEmpty {
                    Canvas { context, _ in
                        // A stale or malformed highlight list must never
                        // outline fog above the opaque mist layer.
                        for tile in board.tiles where tile.kind.produces
                            && tile.coordinate != state.board.robberTile
                            && rollHighlightTiles.contains(tile.coordinate) {
                            // Inset slightly (matches the resource-fill hex,
                            // not the full manila frame) so the ring sits
                            // cleanly within the tile's own fill rather than
                            // straddling the ambiguous seam with its
                            // neighbors.
                            let path = TileDrawing.hexPath(for: tile.coordinate, geometry: geometry, scale: 0.93)
                            context.stroke(path, with: .color(.white), lineWidth: 6)
                        }
                    }
                    .allowsHitTesting(false)
                }

                if let spotlight, !spotlight.edges.isEmpty { spotlightRoads(spotlight, geometry: geometry) }

                buildingViews(geometry: geometry, ownership: ownership)

                if let spotlight { spotlightLayer(spotlight, geometry: geometry) }

                if let naval = state.naval {
                    NavalShipLayer(
                        state: state, ships: naval.ships, decision: decision,
                        geometry: geometry, containerSize: viewport, playerIdentity: playerIdentity,
                        allowsGameCommands: allowsGameCommands, onSelectTarget: onSelectTarget,
                        onFocus: { focusNavalShip($0.coordinate, fit: fit, container: viewport) }
                    )
                    .animation(animatesStateChanges && !reduceMotion ? .easeInOut(duration: 0.32) : nil, value: naval.ships)
                    navalShipPreview(geometry: geometry)
                }

                if let decision {
                    cityUpgradeGuides(for: decision, geometry: geometry)
                    stagedBuildingPreview(for: decision, geometry: geometry)
                    stagedRobberPreview(for: decision, geometry: geometry)
                    robberMarkerSemantics(for: decision, geometry: geometry)
                }

                if allowsGameCommands, let decision, !decision.intent.usesMaritimePieces {
                    BoardDecisionCradleLayer(
                        board: board,
                        decision: decision,
                        geometry: geometry,
                        containerSize: viewport,
                        civilization: playerIdentity(decision.actor).civilization,
                        onSelectTarget: onSelectTarget
                    )
                }

                #if DEBUG
                if state.mode == .naval { navalCameraReferenceMarkers(geometry: geometry) }
                qaNavalRoadJunctionMarkers(geometry: geometry)
                qaProductionHighlightMarkers(geometry: geometry)
                qaPublicProjectionMarker
                #endif
                robberDragFeedback
            }
            .frame(width: viewport.width, height: viewport.height)
            .scaleEffect(lens.zoom)
            .offset(lens.pan)
            .coordinateSpace(name: BoardDecisionCoordinateSpace.name)
            // THE VIEWPORT. Everything the board draws is cut off at this
            // view's own bounds, and nothing may be drawn outside them.
            //
            // Without this the board clipped *inconsistently*, which read as
            // a rendering bug rather than a layout one: tiles, ports and the
            // robber are drawn into a `Canvas`, which clips to its own frame
            // for free, while settlements, cities and roads are ordinary
            // SwiftUI views placed with `.position(...)` and `Path.fill`,
            // which are NOT bounded by the frame they sit in. At the resting
            // fit nothing reaches the edge so both look the same; as soon as
            // the player pinched in, the hexes stopped cleanly at the top of
            // the board while pieces kept going, floating over the bot HUD
            // and the sky above it.
            //
            // It has to be here rather than on `GameView.boardArea`, which
            // already clips: that container is TALLER than this view by
            // `topChipInset` (the room reserved for the dice and bank chips),
            // so its clip left exactly that band for pieces to escape into.
            // The viewport a player perceives is the board's own rectangle.
            .clipped()
            // Canvas projects the new camera immediately. Interpolating only
            // SwiftUI piece positions detached buildings from their roads
            // during naval focus (seen in the capture-proposal recording).
            // Camera changes must project every layer together; actual ship
            // moves and proposal changes still animate at a steady camera.
            .animation(nil, value: state.mode == .naval ? camera : nil)
            .animation(animatesStateChanges && !reduceMotion ? .spring() : nil, value: BoardSnapshot(state: state))
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82), value: decision)
            // Camera gestures are non-mutating, so unlike every target layer
            // above they stay live during inspect-only decisions - looking
            // around the board is exactly what an inspect-only mode is for.
            .simultaneousGesture(pinch(fit: fit, container: viewport, center: center))
            .simultaneousGesture(routedDrag(fit: fit, container: viewport, geometry: geometry))
            .onChange(of: boardDragLocation) { _, location in
                if location == nil { boardDrag = nil }
            }
            .onChange(of: gestureAnchor != nil) { _, isPinching in
                if isPinching { boardDrag?.cancel() }
            }
            .onChange(of: allowsGameCommands) { _, isEnabled in
                if !isEnabled { boardDrag?.cancel() }
            }
            .onChange(of: decision) {
                if boardDrag?.origin == .robber { boardDrag?.cancel() }
            }
            // Camera math and piece drags use the map viewport, excluding the
            // fixed maritime navigation strip in the outer board frame.
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
            // Bottom-LEADING, not trailing: the bottom-right corner already
            // belongs to the drag cradle, which is centered 35pt in from both
            // edges (`BoardDecisionCradleLayer.Layout.cradleEdgeInset`) and so
            // occupies exactly the corner a trailing recenter button would.
            // The two are visible at the same time - a decision is precisely
            // when you most want to pan around before committing a piece.
            .overlay(alignment: .bottomLeading) {
                if showsNavigationControls, state.mode == .naval {
                    navalNavigation(fit: fit, container: viewport)
                } else if showsNavigationControls, !camera.isFitted {
                    recenterButton
                        .padding(8)
                        .transition(.opacity.combined(with: .scale))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: camera.isFitted)
            // The camera is the only thing that may move the board, so it is
            // the only thing reset here. The FIT is not state at all any
            // more - see `solvedFit` - so there is nothing to recompute when
            // the container or the board changes.
            .onChange(of: proxy.size) {
                camera = camera.clamped(fittedBounds: fit.bounds, container: viewport, maximumZoom: cameraMaximumZoom)
            }
            .onChange(of: board.tiles.map(\.coordinate)) {
                navalReturnCamera = nil
                camera = showsNavigationControls && state.mode == .naval ? Self.navalHomeCamera : .fitted
            }
            .onChange(of: decision?.selectedShip) { _, selected in
                guard let selected, let ship = state.naval?.ships.first(where: { $0.id == selected }) else { return }
                focusNavalShip(ship.coordinate, fit: fit, container: viewport)
            }
            .onChange(of: state.naval?.revealed) { before, after in
                withdrawMist(newlyRevealed: (after ?? []).subtracting(before ?? []))
            }
            .onAppear { beginNavalOpening() }
            .task(id: retiringMist) { await animateMistWithdrawal() }
        }
    }

    // MARK: - Board decision layers

    #if DEBUG
    /// A leaf sibling observes the exact board Canvas consumes. It does not
    /// become an accessibility ancestor of placement or inspection controls,
    /// and it never reads unrevealed authoritative terrain in a Naval match.
    private var qaPublicProjectionMarker: some View {
        let fog = board.tiles.filter { $0.kind == .fog }.count
        let sea = board.tiles.filter { $0.kind == .sea }.count
        let choices = board.tiles.filter { $0.kind == .resourceChoice }.count
        let genericPorts = board.ports.filter { $0.kind == .generic }.count
        let projection = "mode=\(state.mode.rawValue);variant=\(state.variant.rawValue);tiles=\(board.tiles.count);"
            + "fog=\(fog);sea=\(sea);choices=\(choices);ports=\(board.ports.count);genericPorts=\(genericPorts)"
        return Color.white.opacity(0.001)
            .frame(width: 1, height: 1)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("board.public-projection")
            .accessibilityLabel("Rendered public board")
            .accessibilityValue(projection)
            .accessibilityRespondsToUserInteraction(false)
            .allowsHitTesting(false)
    }
    #endif

    private func boardCanvas(geometry: HexGeometry, boardCenter: CGPoint) -> some View {
        Canvas { context, _ in
            drawTiles(geometry: geometry, in: context)
            drawRobberTargeting(geometry: geometry, in: context)
            if state.mode != .naval { drawPorts(geometry: geometry, boardCenter: boardCenter, in: context) }
            drawCanonicalRobber(geometry: geometry, in: context)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Game board")
        .accessibilityIdentifier(AccessibilityID.Board.surface)
    }

    private func drawPorts(geometry: HexGeometry, boardCenter: CGPoint, in context: GraphicsContext) {
        let points = TileDrawing.portIconPoints(board: board, geometry: geometry, boardCenter: boardCenter)
        for (index, port) in board.ports.enumerated() {
            TileDrawing.drawPort(port, at: points[index], geometry: geometry, board: board, in: context)
        }
    }

    /// Tiles are completed before any target outline. Drawing highlights in
    /// the tile loop lets a later neighbor repaint half of an earlier ring.
    private func drawTiles(geometry: HexGeometry, in context: GraphicsContext) {
        let visibleBoard = board
        for tile in visibleBoard.tiles {
            switch tile.kind {
            case .sea, .fog:
                NavalArtwork.drawSea(tile, geometry: geometry, visibleBoard: visibleBoard, in: context)
            case .resourceChoice:
                NavalArtwork.drawResourceChoice(tile, geometry: geometry, in: context)
            case .resource, .desert:
                TileDrawing.drawTile(tile, geometry: geometry, garrison: garrisonMark(at: tile.coordinate), in: context)
            }
        }
    }

    /// Conquest only; a standard game has no garrisons, so this is always nil there.
    private func garrisonMark(at hex: HexCoordinate) -> TileDrawing.GarrisonMark? {
        guard let garrison = state.garrisons[hex] else { return nil }
        return .init(strength: garrison.strength,
                     ownerColor: garrison.owner.map { playerIdentity($0).civilization.accentColor })
    }

    private func drawRobberTargeting(geometry: HexGeometry, in context: GraphicsContext) {
        guard let decision, decision.intent.targetsTiles, decision.intent != .sailShip else { return }
        let legalTiles = Set(decision.legalTiles)
        for tile in board.tiles {
            let path = TileDrawing.hexPath(for: tile.coordinate, geometry: geometry)
            if tile.coordinate == decision.selectedTile {
                context.fill(path, with: .color(CatanTheme.cityPennantGold.opacity(0.1)))
                context.stroke(path, with: .color(CatanTheme.cityPennantGold), lineWidth: 5)
            } else if legalTiles.contains(tile.coordinate) {
                context.stroke(path, with: .color(CatanTheme.cityPennantGold.opacity(0.92)), lineWidth: 3)
            } else {
                context.fill(path, with: .color(.black.opacity(0.24)))
            }
        }
    }

    private func drawCanonicalRobber(geometry: HexGeometry, in context: GraphicsContext) {
        let number = board.tiles.first { $0.coordinate == board.robberTile }?.numberToken
        let isDraggingRobber = boardDrag?.origin == .robber && boardDrag?.isCancelled == false && boardDragLocation != nil
        let lifted = decision?.intent.isRobber == true && (decision?.selectedTile != nil || isDraggingRobber)
        TileDrawing.drawRobber(at: board.robberTile, number: number, position: lifted ? .origin : .committed,
                               garrison: garrisonMark(at: board.robberTile), geometry: geometry, in: context)
    }

    @ViewBuilder
    private func stagedBuildingPreview(
        for decision: BoardDecisionPresentation,
        geometry: HexGeometry
    ) -> some View {
        if let vertex = decision.selectedVertex,
           let isCity = stagedBuildingIsCity(for: decision.intent) {
            let civilization = playerIdentity(decision.actor).civilization
            let correction = civilization.pieceSizeCorrection(isCity: isCity)
            let size = geometry.size * (isCity ? 0.98 : 0.78) * correction
            ProvisionalBuildingBadge(
                civilization: civilization,
                isCity: isCity,
                size: size,
                accessibilityLabel: isCity ? "Staged city preview" : "Staged settlement preview"
            )
            .position(geometry.vertexPosition(vertex, board: board))
        }
    }

    /// City targets are the one legal vertex target that necessarily already
    /// contains a canonical piece. The ordinary target ring belongs below
    /// pieces (otherwise road hints recolor settlements), so a separate
    /// outline is drawn above eligible settlements. It surrounds the artwork
    /// without covering it and makes "choose a highlighted settlement" true
    /// on screen rather than merely true to accessibility.
    @ViewBuilder
    private func cityUpgradeGuides(
        for decision: BoardDecisionPresentation,
        geometry: HexGeometry
    ) -> some View {
        if decision.intent == .buildCity {
            ForEach(decision.legalVertices, id: \.self) { vertex in
                let isSelected = decision.selectedVertex == vertex
                ZStack {
                    Circle()
                        .strokeBorder(Color.black.opacity(0.9), lineWidth: isSelected ? 6 : 5)
                    Circle()
                        .strokeBorder(
                            CatanTheme.cityPennantGold.opacity(isSelected ? 1 : 0.9),
                            lineWidth: isSelected ? 3.5 : 2.5
                        )
                }
                .frame(width: geometry.size * 0.92, height: geometry.size * 0.92)
                .shadow(color: CatanTheme.cityPennantGold.opacity(0.45), radius: 2)
                .position(geometry.vertexPosition(vertex, board: board))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private func stagedBuildingIsCity(for intent: BoardDecisionIntent) -> Bool? {
        switch intent {
        case .initialSettlement, .buildSettlement: false
        case .buildCity: true
        default: nil
        }
    }

    @ViewBuilder
    private func stagedRobberPreview(
        for decision: BoardDecisionPresentation,
        geometry: HexGeometry
    ) -> some View {
        if decision.intent.isRobber, let tile = decision.selectedTile {
            Canvas { context, _ in
                let number = board.tiles.first { $0.coordinate == tile }?.numberToken
                TileDrawing.drawRobber(at: tile, number: number, position: .preview,
                                       garrison: garrisonMark(at: tile), geometry: geometry, in: context)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func robberMarkerSemantics(
        for decision: BoardDecisionPresentation,
        geometry: HexGeometry
    ) -> some View {
        if decision.intent.isRobber {
            boardMarker(
                position: geometry.center(of: board.robberTile),
                identifier: AccessibilityID.Board.robberOrigin,
                label: "Current robber territory",
                value: "Origin; the robber has not moved"
            )
            .accessibilityHint(allowsGameCommands
                ? "Drag this robber to a highlighted territory, or tap a highlighted territory. Confirm in the board action dock."
                : "Board inspection only.")
            if let selectedTile = decision.selectedTile {
                boardMarker(
                    position: geometry.center(of: selectedTile),
                    identifier: AccessibilityID.Board.stagedRobberPreview,
                    label: "Staged robber destination",
                    value: "Proposed; not yet moved"
                )
            }
        }
    }

    private func boardMarker(position: CGPoint, identifier: String, label: String, value: String) -> some View {
        Circle()
            .fill(Color.white.opacity(0.001))
            .frame(width: 44, height: 44)
            .position(position)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier(identifier)
            .accessibilityLabel(label)
            .accessibilityValue(value)
    }

    // MARK: - Pieces

    private func cityUpgradeTargets(geometry: HexGeometry) -> some View {
        ForEach(cityUpgradeVertices, id: \.self) { vertex in
            VertexTapTarget(
                position: geometry.vertexPosition(vertex, board: board),
                accessibilityIdentifier: AccessibilityID.Board.vertex(vertex),
                accessibilityLabel: "Upgrade settlement to city",
                accessibilityValue: "3 ore and 2 grain",
                accessibilityHint: "Previews the upgrade for confirmation.",
                onTap: { onSelectTarget(.vertex(vertex)) },
                onTapAtPoint: { point in
                    if let tapped = BoardDropTargetResolver.nearestCity(to: point, among: cityUpgradeVertices,
                                                                        board: board, geometry: geometry) {
                        onSelectTarget(.vertex(tapped))
                    }
                }
            )
        }
    }

    @ViewBuilder
    private func buildingViews(geometry: HexGeometry, ownership: Ownership) -> some View {
        ForEach(sortedVertices, id: \.self) { vertex in
            if let owner = ownership.owner(ofSettlementOrCity: vertex) {
                let position = geometry.vertexPosition(vertex, board: board)
                // Settlements bumped up from 0.48, then again from 0.58 -
                // pieces read as too small on the actual board, especially
                // once `CivilizationBadge` added the etched detail/pennant
                // (which need real size to stay legible). Cities nudged up
                // too, so the settlement -> city size jump stays clearly
                // noticeable rather than shrinking once settlements got
                // closer to their old size.
                let civilization = playerIdentity(owner.player).civilization
                let size = geometry.size * (owner.isCity ? 0.87 : 0.68) * civilization.pieceSizeCorrection(isCity: owner.isCity)
                CivilizationBadge(civilization: civilization, isCity: owner.isCity, size: size)
                    // A small grounding shadow - pieces sat perfectly flat
                    // against the tile texture before, with nothing to
                    // separate them from the board underneath.
                    .shadow(color: .black.opacity(0.45), radius: 1.5, x: 0, y: size * 0.05)
                    .position(position)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Tried using each civilization's actual wall/path artwork here too,
    /// rotated to each edge's angle - it doesn't work: those source pieces
    /// are each a different, mostly-square aspect ratio, and force-fitting
    /// one into a long thin rotated bar just shows a cropped, misaligned
    /// slice of it rather than a coherent road. A flat civilization-colored
    /// bar reads far more cleanly at this size and angle range.
    ///
    /// Drawn per *player* rather than per edge: a player's whole network is
    /// one path stroked once (`roadNetworkPath`), so two segments sharing a
    /// vertex merge into one shape and the black border only ever traces the
    /// *outside* of the network, never a seam at an internal joint. Same
    /// two-layer trick `TileDrawing.drawTile` uses for the manila gap between
    /// tiles: a wide black stroke first, then a narrower colored stroke on
    /// top leaves a uniform border ring around the true outline.
    /// Rendered in ascending road-count order, so whoever has more roads
    /// draws *last* (on top) wherever two different players' networks
    /// happen to touch the same vertex - a player with two roads meeting
    /// there (part of a longer connected chain) reads better sitting over
    /// a neighbor with just one isolated segment there than the reverse.
    /// A per-player approximation rather than tracking it per contested
    /// vertex (which the whole-network-per-player stroke doesn't cleanly
    /// support) - fine in practice since draw
    /// order only matters at all where two players' roads actually meet.
    @ViewBuilder
    private func roadViews(geometry: HexGeometry) -> some View {
        ForEach(state.players.sorted { $0.roads.count < $1.roads.count }, id: \.id) { player in
            if !player.roads.isEmpty {
                // Border margin bumped from a fixed 0.07 addition (barely
                // visible at typical board scale) to a
                // proportionally bigger, near-opaque ring - it needs to
                // read unmistakably as a border around the whole connected
                // shape, not just a faint edge.
                let network = roadNetworkPath(for: player.roads, geometry: geometry)

                ZStack {
                    network.stroke(.black.opacity(0.9), style: roadStroke(width: geometry.size * 0.30))
                    network.stroke(playerIdentity(player.id).civilization.accentColor,
                                   style: roadStroke(width: geometry.size * 0.20))
                }
                // Same small grounding shadow as `CivilizationBadge` -
                // consistent depth cue across every piece on the board.
                .shadow(color: .black.opacity(0.4), radius: 1.2, x: 0, y: geometry.size * 0.015)
                .allowsHitTesting(false)
            }
        }
    }

    /// A visibly provisional road. Road Building retains the coordinator's
    /// ordered edge array and adds numbered seals; the set is stroked as one
    /// path so there is no seam where the two previews meet.
    private func stagedRoadPreview(
        for decision: BoardDecisionPresentation,
        geometry: HexGeometry
    ) -> some View {
        let network = roadNetworkPath(for: Set(decision.selectedEdges), geometry: geometry)
        return ZStack {
            network.stroke(CatanTheme.cityPennantGold.opacity(0.98), style: roadStroke(width: geometry.size * 0.32))
            network.stroke(playerIdentity(decision.actor).civilization.accentColor.opacity(0.72),
                           style: roadStroke(width: geometry.size * 0.20))
            if decision.intent == .roadBuilding {
                ForEach(Array(decision.selectedEdges.enumerated()), id: \.element) { index, edge in
                    BoardRoadOrderBadge(ordinal: index + 1)
                        .position(geometry.edgeMidpoint(edge, board: board))
                }
            }
        }
        .shadow(color: CatanTheme.cityPennantGold.opacity(0.55), radius: 3)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(
            decision.selectedEdges.count == 1 ? "Staged road preview" : "Two staged road previews"
        )
        .accessibilityValue("Proposed, not yet built")
        .accessibilityIdentifier(AccessibilityID.Board.stagedRoadPreview)
    }

    /// Every edge in `edges` as one open polyline, one subpath per edge.
    ///
    /// Stroked with round caps and joins this draws exactly what the old
    /// `Path.union` of rounded bars plus a circle at every vertex drew - a
    /// capsule per edge, merged into one seamless shape, since a single stroke
    /// paints its covered area once however many subpaths overlap. The union
    /// was rebuilt for every player on every board render and cost grew with
    /// the square of a network's size: measured 13ms at 20 roads and 91ms at
    /// 60, per path, two paths per player, re-run on every bot move and every
    /// pan or pinch frame. That is the late-game lag on a Vast board.
    func roadNetworkPath(for edges: Set<EdgeID>, geometry: HexGeometry) -> Path {
        var path = Path()
        for edge in edges {
            let (a, b) = board.vertices(of: edge)
            path.move(to: geometry.vertexPosition(a, board: board))
            path.addLine(to: geometry.vertexPosition(b, board: board))
        }
        return path
    }

    func roadStroke(width: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
    }

    // MARK: - Stable ordering

    private var sortedVertices: [VertexID] {
        board.onBoardVertices.sorted()
    }

    // MARK: - Geometry fitting

    /// Sizes and centers a `HexGeometry` so **everything drawn on the board**
    /// fits within `rect`, inset by `padding` on all sides.
    ///
    /// ## What "everything" means, and why it used to be wrong
    /// This measured the tile corners only. But ports are drawn *offshore* -
    /// pushed out past the shoreline along their edge's normal - so the board
    /// was scaled so the hexes fitted exactly and the port badges hung over the
    /// edges and were clipped, worst at the top and bottom where the margin is
    /// tightest. The fix is to measure what is actually drawn rather than to
    /// shrink the board by a guessed percentage: a fixed 10% would be wrong on
    /// the next screen size, and right here only by luck.
    ///
    /// Two extents are added to the tile bounds:
    ///
    /// - **Ports**, measured in hex-size units through the same
    ///   `TileDrawing.portIconPoints` the renderer uses, so the two cannot drift.
    /// - **Vertex placement rings**, which are a *fixed point size* rather than
    ///   a multiple of the hex, so they cannot go into the scale calculation -
    ///   they come off the available space instead.
    /// Cosmetic margin left around the board, in points.
    ///
    /// A `static` so `BoardFitTests` can assert against the value that actually
    /// ships. When the test hardcoded its own 4, it proved a property of a
    /// number it supplied itself: changing the shipped value to 0 left every
    /// assertion passing while the real board clipped.
    ///
    /// 6 rather than the old 4: at 4 the outermost port badge sits about five
    /// points off the screen edge, which is not clipped but reads as clipped.
    ///
    /// 6 is also the CEILING, and the reason is not taste. Placement rings are
    /// a fixed point size while port badges scale with the board, so shrinking
    /// the board closes the gap between them, and
    /// `BoardFitTests.portBadgesDoNotCollideWithPlacementRings` is what that
    /// gap is guarded by. Measured on its own 402x300 fixture, the clearance
    /// between the closest badge/ring pair is 0.21pt at padding 4, 0.06pt at 6,
    /// and NEGATIVE from 7 up - a badge sitting on a ring, which is the exact
    /// unreadable overlap that guard exists for. So there is no more cosmetic
    /// margin available here without making the rings smaller or moving the
    /// badges further offshore; do not raise this number expecting the tests
    /// to be the thing that is wrong.
    static let boardPadding: CGFloat = 6

    /// Everything drawn on the board, measured in hex-size units (the extent
    /// at `size == 1`), with each tile corner additionally expanded by
    /// `ringInUnits`. `nil` for a board with nothing on it.
    ///
    /// Extracted so the fit and the camera's pan clamp measure the board with
    /// one piece of code rather than two. A second copy of this walk is
    /// exactly the drift this file's other comments are about: the clamp
    /// would let you drag a port badge off screen the moment either copy
    /// learned about something the other did not.
    static func unitContentBounds(for board: Board, ringInUnits: CGFloat) -> CGRect? {
        let probe = HexGeometry(origin: .zero, size: 1)
        var minX = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude

        for tile in board.tiles {
            for index in 0..<6 {
                let corner = probe.corner(of: tile.coordinate, index: index)
                minX = min(minX, corner.x - ringInUnits)
                maxX = max(maxX, corner.x + ringInUnits)
                minY = min(minY, corner.y - ringInUnits)
                maxY = max(maxY, corner.y + ringInUnits)
            }
        }

        guard maxX > minX, maxY > minY else { return nil }

        // Port badges, at the same unit scale. `portIconPoints` needs a board
        // centre; at size 1 that is the mean of the tile centres, exactly as
        // `boardCenter(for:geometry:)` computes it at real scale.
        let probeCenters = board.tiles.map { probe.center(of: $0.coordinate) }
        let probeCenter = CGPoint(
            x: probeCenters.map(\.x).reduce(0, +) / CGFloat(max(probeCenters.count, 1)),
            y: probeCenters.map(\.y).reduce(0, +) / CGFloat(max(probeCenters.count, 1)))
        let badge = TileDrawing.portFrameRadiusFactor
        for icon in TileDrawing.portIconPoints(board: board, geometry: probe, boardCenter: probeCenter) {
            minX = min(minX, icon.x - badge)
            maxX = max(maxX, icon.x + badge)
            minY = min(minY, icon.y - badge)
            maxY = max(maxY, icon.y + badge)
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Everything drawn on the board, in container points, as `geometry`
    /// would draw it. The extent the camera's pan clamp holds on screen.
    static func contentBounds(for board: Board, geometry: HexGeometry) -> CGRect {
        let ringInUnits = geometry.size > 0 ? TileDrawing.vertexRingRadius / geometry.size : 0
        guard let unit = unitContentBounds(for: board, ringInUnits: ringInUnits) else {
            return CGRect(origin: geometry.origin, size: .zero)
        }
        return CGRect(
            x: geometry.origin.x + unit.minX * geometry.size,
            y: geometry.origin.y + unit.minY * geometry.size,
            width: unit.width * geometry.size,
            height: unit.height * geometry.size)
    }

    static func fittedGeometry(for board: Board, in rect: CGRect, padding: CGFloat) -> HexGeometry {
        guard let plain = unitContentBounds(for: board, ringInUnits: 0) else {
            return HexGeometry(origin: CGPoint(x: rect.midX, y: rect.midY), size: 20)
        }

        let availableWidth = max(rect.width - padding * 2, 1)
        let availableHeight = max(rect.height - padding * 2, 1)

        // Vertex placement rings are a FIXED point size, so they cannot go into
        // a scale computed in hex-size units - their extent in those units
        // depends on the very size being solved for. Two passes settle it:
        // solve ignoring them, convert the ring to units at that size, fold it
        // into the tile bounds, solve again.
        //
        // Folding rather than reserving matters. Reserving a flat 11pt on every
        // side, as this first did, takes it even on the sides where a port
        // badge already sticks out four times further and the ring is nowhere
        // near the outer edge - which is board size given away for nothing. The
        // ring only ever binds on a stretch of coast with no port on it.
        func fit(_ bounds: CGRect) -> CGFloat {
            min(availableWidth / bounds.width, availableHeight / bounds.height)
        }

        let firstPass = fit(plain)
        let ringInUnits = firstPass > 0 ? TileDrawing.vertexRingRadius / firstPass : 0
        let bounds = Self.unitContentBounds(for: board, ringInUnits: ringInUnits) ?? plain
        let size = fit(bounds)

        let boardCenterX = bounds.midX * size
        let boardCenterY = bounds.midY * size
        let origin = CGPoint(x: rect.midX - boardCenterX, y: rect.midY - boardCenterY)
        return HexGeometry(origin: origin, size: size)
    }

    static func boardCenter(for board: Board, geometry: HexGeometry) -> CGPoint {
        let centers = board.tiles.map { geometry.center(of: $0.coordinate) }
        guard !centers.isEmpty else { return .zero }
        let x = centers.map(\.x).reduce(0, +) / CGFloat(centers.count)
        let y = centers.map(\.y).reduce(0, +) / CGFloat(centers.count)
        return CGPoint(x: x, y: y)
    }
}

// MARK: - Ownership lookup

/// A settlement/city owner plus which of the two it is.
private struct BuildingOwner {
    let player: PlayerID
    let isCity: Bool
}

/// Precomputed vertex -> owner lookup, built once per render from
/// `state.players` rather than re-scanning all players per vertex. Roads no
/// longer need an equivalent lookup here - `roadViews` reads `player.roads`
/// directly, once per player, to build each player's road network path.
private struct Ownership {
    private let buildings: [VertexID: BuildingOwner]

    init(players: [Player]) {
        var buildings: [VertexID: BuildingOwner] = [:]
        for player in players {
            for vertex in player.settlements {
                buildings[vertex] = BuildingOwner(player: player.id, isCity: false)
            }
            for vertex in player.cities {
                buildings[vertex] = BuildingOwner(player: player.id, isCity: true)
            }
        }
        self.buildings = buildings
    }

    func owner(ofSettlementOrCity vertex: VertexID) -> BuildingOwner? {
        buildings[vertex]
    }
}

// MARK: - Animation trigger

/// A lightweight `Equatable` snapshot of everything `BoardView` renders that
/// can change turn-to-turn, used purely to drive `.animation(_:value:)` -
/// `GameState` itself isn't `Equatable` (it carries bank counts, dev card
/// decks, etc. that don't affect the board), so this narrows to just the
/// pieces and robber position.
private struct BoardSnapshot: Equatable {
    let robberTile: HexCoordinate
    let settlements: [Set<VertexID>]
    let cities: [Set<VertexID>]
    let roads: [Set<EdgeID>]

    init(state: GameState) {
        robberTile = state.board.robberTile
        settlements = state.players.map(\.settlements)
        cities = state.players.map(\.cities)
        roads = state.players.map(\.roads)
    }
}

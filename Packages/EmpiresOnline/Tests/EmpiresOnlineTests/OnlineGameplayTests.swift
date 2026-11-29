import CatanEngine
@testable import EmpiresOnline
import Foundation
import Testing

struct OnlineGameplayTests {
    private let host = PlayerID(index: 0)
    private let guest = PlayerID(index: 1)
    private let other = PlayerID(index: 2)

    @Test func purchaseReceiptNamesTheOriginalCardOnlyToItsBuyerAfterRestart() throws {
        var state = seededState()
        state.phase = .mainTurn(playerIndex: host.index)
        deal([.ore: 2, .grain: 2, .wool: 2], to: host, in: &state)
        state.devCardDeck = [.monopoly, .knight]
        let date = Date()
        let accounts = [UUID(), UUID(), UUID()]
        let configuration = OnlineConfiguration(pace: .asynchronous, mode: .classic, rules: .standard, aiSeats: [nil, nil, nil])
        var room = StoredOnlineRoom(id: UUID(), code: "23456789AB", createdAt: date, hostID: accounts[0],
                                    configuration: configuration, seats: accounts.map { StoredOnlineSeat(role: .human, accountID: $0) })
        room.status = .playing
        room.commit(try restored(state), at: date)
        var database = OnlineDatabase(rooms: [room.id: room])
        let decision = try #require(room.decisions.first?.action.id)
        let command = OnlineCommand(decisionID: decision, revision: room.revision, move: .buyDevCard)
        let request = OnlineRequest.submit(matchID: room.id, command: command)
        guard case .match(let first) = try database.handleChange(request, account: accounts[0], at: date) else {
            Issue.record("Expected purchase acknowledgement")
            return
        }
        #expect(first.purchasedDevCard == .monopoly)
        let another = OnlineCommand(decisionID: decision, revision: first.revision, move: .buyDevCard)
        _ = try database.handleChange(.submit(matchID: room.id, command: another), account: accounts[0], at: date)
        database = try JSONDecoder().decode(OnlineDatabase.self, from: JSONEncoder().encode(database))
        guard case .match(let retry) = try database.handleChange(request, account: accounts[0], at: date) else {
            Issue.record("Expected replay acknowledgement")
            return
        }
        #expect(retry.purchasedDevCard == .monopoly)
        #expect(retry.revision == first.revision + 1)
        #expect(retry.gameplay?.devCards == [.monopoly, .knight])
        #expect(try database.view(room.id, for: accounts[0], at: date).purchasedDevCard == nil)
        #expect(try database.view(room.id, for: accounts[1], at: date).purchasedDevCard == nil)
        #expect(throws: OnlineError.conflict) { try database.handleChange(request, account: accounts[1], at: date) }
    }

    @Test func actorScopeProtectsSetupAndTracksSnakeRound() throws {
        var game = try makeGame()
        for seat in [host, guest, other] {
            #expect(game.actors == [seat])
            #expect(game.turnOwner == seat)
            #expect(game.deadlineKind == .setup)
            #expect(game.actionScope == "settlement")
            let move = try #require(game.view(for: seat).legalMoves.first)
            let wrongSeat = seat == host ? guest : host
            #expect(game.view(for: wrongSeat).legalMoves.isEmpty)
            #expect(throws: OnlineGameplayError.notActing) { try game.apply(move, by: wrongSeat) }
            try game.apply(move, by: seat)
            #expect(game.actionScope == "road")
            #expect(game.turnGeneration == seat.index)
            try game.resolveTimeout(for: seat)
        }
        #expect(game.actors == [other])
        #expect(game.actionScope == "settlement")
        #expect(game.turnGeneration == 3)
        game = try reopened(game)
        #expect(game.turnGeneration == 3)
        #expect(game.actors == [other])
    }

    @Test func exactCardsAndHiddenPointsStayWithTheirSeat() throws {
        var state = seededState(variant: .conquest)
        state.phase = .mainTurn(playerIndex: host.index)
        deal([.brick: 2], to: host, in: &state)
        deal([.ore: 3], to: guest, in: &state)
        state.players[guest.index].devCards = [.victoryPoint]
        state.armyHands[guest] = [4]
        let game = try restored(state)
        let hostView = game.view(for: host)
        let guestView = game.view(for: guest)
        #expect(hostView.resources == [.brick: 2])
        #expect(hostView.devCards.isEmpty && hostView.armyCards.isEmpty)
        #expect(hostView.players[guest.index].resourceCount == 3)
        #expect(hostView.players[guest.index].devCardCount == 1)
        #expect(hostView.players[guest.index].armyCardCount == 1)
        #expect(hostView.players[guest.index].victoryPoints == 0)
        #expect(guestView.devCards == [.victoryPoint] && guestView.armyCards == [4])
        #expect(guestView.players[guest.index].victoryPoints == 1)
        let wire = try JSONEncoder().encode(hostView)
        let payload = try #require(try JSONSerialization.jsonObject(with: wire) as? [String: Any])
        #expect(payload["rng"] == nil && payload["devCardDeck"] == nil && payload["armyDeck"] == nil)
        #expect(payload["boardPresentationState"] == nil && payload["checkpoint"] == nil)
        #expect(hostView.boardPresentationState.players[guest.index].resources.isEmpty)
    }

    @Test func fogRemainsMaskedThroughRenderingAndRoundTrip() throws {
        let game = try makeGame(mode: .naval)
        let view = try reopened(game).view(for: host)
        #expect(view.board.tiles.contains { $0.kind == .fog })
        #expect(view.board.tiles.filter { $0.kind == .fog }.allSatisfy { $0.numberToken == nil })
        #expect(view.boardPresentationState.naval?.islandByHex.isEmpty == true)
        #expect(view.boardPresentationState.naval?.colonizedIslands.isEmpty == true)
        #expect(view.boardPresentationState.board == view.board)
        #expect(Naval.visibleBoard(in: view.boardPresentationState) == view.board)
    }

    @Test func directedTradeSurvivesRestartAndExpiresForNamedResponder() throws {
        var state = seededState()
        state.phase = .mainTurn(playerIndex: host.index)
        deal([.brick: 2], to: host, in: &state)
        deal([.ore: 2], to: guest, in: &state)
        var game = try restored(state)
        let offer = TradeOffer(from: host, recipient: guest, give: [.brick: 1], want: [.ore: 1])
        try game.apply(.proposeTrade(offer), by: host)
        game = try reopened(game)
        #expect(game.turnOwner == host)
        #expect(game.actors == [guest] && game.deadlineKind == .trade)
        #expect(game.view(for: host).tradeOffer == offer)
        #expect(game.view(for: guest).tradeOffer == offer)
        #expect(game.view(for: other).tradeOffer == nil)
        #expect(game.view(for: other).legalMoves.isEmpty)
        let accept = GameMove.respondToTrade(offerID: offer.id, accept: true)
        #expect(throws: OnlineGameplayError.notActing) { try game.apply(accept, by: other) }
        try game.resolveTimeout(for: guest)
        #expect(game.view(for: host).resources == [.brick: 2])
        #expect(game.actors == [host] && game.turnGeneration == 0)
        #expect(game.view(for: guest).tradeOffer == nil)
    }

    @Test func unfundedRecipientNeverReceivesAnOfferAndAnotherSeatCanAccept() throws {
        var state = seededState()
        state.phase = .mainTurn(playerIndex: host.index)
        deal([.brick: 1], to: host, in: &state)
        deal([.ore: 1, .grain: 1], to: guest, in: &state)
        deal([.ore: 2], to: other, in: &state)
        var game = try restored(state)
        let unfunded = TradeOffer(from: host, recipient: guest, give: [.brick: 1], want: [.ore: 2])
        #expect(throws: OnlineGameplayError.recipientCannotSupply) { try game.apply(.proposeTrade(unfunded), by: host) }
        #expect(game.actors == [host] && game.view(for: guest).tradeOffer == nil)
        let funded = TradeOffer(from: host, recipient: other, give: [.brick: 1], want: [.ore: 2])
        try game.apply(.proposeTrade(funded), by: host)
        try game.apply(.respondToTrade(offerID: funded.id, accept: true), by: other)
        #expect(game.view(for: host).resources[.ore] == 2)
        #expect(game.view(for: other).resources[.brick] == 1)
        #expect(game.view(for: guest).resources == [.ore: 1, .grain: 1])
    }

    @Test func offTurnDiscardsHaveStableScopeAndRejectHostileQuantities() throws {
        var state = seededState()
        state.phase = .discarding(pending: [host, guest])
        state.robberMoverIndex = other.index
        deal([.brick: 8], to: host, in: &state)
        deal([.ore: 8], to: guest, in: &state)
        var game = try restored(state)
        #expect(game.acceptsIndependentResponses && game.actionScope == "discard")
        #expect(game.turnOwner == other && game.actors == [host, guest])
        #expect(game.view(for: host).discardCount == 4)
        #expect(game.view(for: host).legalMoves.isEmpty)
        #expect(game.view(for: other).discardCount == nil)
        let malicious = GameMove.discard([.brick: Int.max, .ore: Int.max])
        #expect(throws: OnlineGameplayError.illegalMove) { try game.apply(malicious, by: host) }
        let observedStock = game.view(for: other).bank
        try game.apply(.discard([.ore: 4]), by: guest)
        #expect(game.view(for: other).bank == observedStock)
        #expect(game.actors == [host] && game.actionScope == "discard")
        try game.resolveTimeout(for: host)
        #expect(game.actors == [other] && game.actionScope == "robber")
        #expect(game.view(for: host).resources == [.brick: 4])
    }

    @Test func bankDraftAvailabilityKeepsBulkTradesAndHidesStock() throws {
        var state = seededState()
        state.phase = .mainTurn(playerIndex: host.index)
        deal([.brick: 8], to: host, in: &state)
        deal([.ore: 5], to: guest, in: &state)
        var game = try restored(state)
        let view = game.view(for: host)
        let payload = try JSONDecoder().decode(OnlineGameplayView.self, from: JSONEncoder().encode(view))
        #expect(payload.bank[.ore] == state.rules.bankPerResource)
        #expect(game.view(for: guest).bank.isEmpty)
        let give: [Resource: Int] = [.brick: 8]
        let get: [Resource: Int] = [.ore: 2]
        #expect(Trading.bankTradeProblem(give: give, get: get, by: host, state: view.boardPresentationState) == nil)
        try game.apply(.bankTrade(give: give, get: get), by: host)
        #expect(game.view(for: host).resources[.ore] == 2)
    }

    @Test func unavailableBankQuantityRejectsTheTradeWithoutChargingIt() throws {
        var state = seededState()
        state.phase = .mainTurn(playerIndex: host.index)
        deal([.brick: 8], to: host, in: &state)
        deal([.ore: state.rules.bankPerResource - 1], to: guest, in: &state)
        var game = try restored(state)
        #expect(throws: OnlineGameplayError.bankStockUnavailable) {
            try game.apply(.bankTrade(give: [.brick: 8], get: [.ore: 2]), by: host)
        }
        #expect(game.view(for: host).resources == [.brick: 8])
    }

    @Test func replacingASeatPreservesProgressAndBotCanActAfterRestart() throws {
        var game = try makeGame()
        let settlement = try #require(game.view(for: host).legalMoves.first)
        try game.apply(settlement, by: host)
        try game.replaceWithBot(host)
        game = try reopened(game)
        #expect(throws: OnlineGameplayError.unexpectedBot) { try game.advanceBot(for: guest) }
        try game.advanceBot(for: host)
        #expect(game.actors == [guest] && game.turnGeneration == 1)
        let player = game.view(for: guest).players[host.index]
        #expect(player.settlements.count == 1 && player.roads.count == 1)
    }

    @Test func replacingAnExternalSeatAboveTheBotCapRemainsRestorable() throws {
        var state = seededState()
        state.phase = .mainTurn(playerIndex: host.index)
        deal([.brick: 1], to: host, in: &state)
        deal([.ore: 1], to: guest, in: &state)
        var session = GameSession(state: state, policies: [:], policySeed: 7)
        for _ in 0...GameSession.actionLimit(in: state) {
            let offer = TradeOffer(from: host, recipient: guest, give: [.brick: 1], want: [.ore: 1])
            try session.applyExternal(.proposeTrade(offer), by: host)
            try session.applyExternal(.respondToTrade(offerID: offer.id, accept: false), by: guest)
        }
        var game = try restored(session)
        try game.replaceWithBot(host)
        game = try reopened(game)
        try game.advanceBot(for: host)
        #expect(game.turnOwner == guest && game.turnGeneration == 1)
    }

    private func makeGame(mode: GameMode = .classic) throws -> OnlineGameplay {
        let configuration = OnlineConfiguration(pace: .timedLive, mode: mode, rules: .standard,
                                                aiSeats: [nil, nil, nil])
        let seats = (0..<3).map {
            OnlineSeat(role: .human, name: "Player \($0)", civilization: nil, ready: true, isYou: false)
        }
        return try OnlineGameplay(configuration: configuration, seats: seats)
    }

    @Test func cpuProposesOnlyWhenEnabledAndAddressesOneFundedSeat() throws {
        var state = seededState()
        state.phase = .mainTurn(playerIndex: other.index)
        deal([.brick: 1, .grain: 1, .wool: 3], to: other, in: &state)
        deal([.lumber: 2], to: guest, in: &state)
        for setting in [true, false] {
            var game = try restored(state, allowsAITradeOffers: setting)
            try game.replaceWithBot(other)
            game = try reopened(game)
            try game.advanceBot(for: other)
            if setting {
                let offer = try #require(game.view(for: guest).tradeOffer)
                #expect(offer.from == other && offer.recipient == guest)
                #expect(game.actors == [guest] && game.view(for: host).tradeOffer == nil)
                try game.apply(.respondToTrade(offerID: offer.id, accept: false), by: guest)
                #expect(game.actors == [other])
            } else {
                #expect(game.view(for: guest).tradeOffer == nil && game.turnOwner == host)
            }
        }
    }

    @Test func computerAnswersHumanOfferWhenComputerProposalsAreOff() throws {
        var state = seededState()
        state.phase = .mainTurn(playerIndex: host.index)
        deal([.lumber: 2], to: host, in: &state)
        deal([.brick: 1, .grain: 1, .wool: 3], to: other, in: &state)
        var game = try restored(state, allowsAITradeOffers: false)
        try game.replaceWithBot(other)
        let offer = TradeOffer(from: host, recipient: other, give: [.lumber: 1], want: [.wool: 1])
        try game.apply(.proposeTrade(offer), by: host)
        game = try reopened(game)
        try game.advanceBot(for: other)
        #expect(game.actors == [host] && game.view(for: host).tradeOffer == nil)
        #expect(game.view(for: host).resources[.wool] == 1)
    }

    @Test func cpuContinuesItsTurnWhenNobodyCanFundItsPreferredOffer() throws {
        var state = seededState()
        state.phase = .mainTurn(playerIndex: other.index)
        deal([.brick: 1, .grain: 1, .wool: 3], to: other, in: &state)
        var game = try restored(state, allowsAITradeOffers: true)
        try game.replaceWithBot(other)
        try game.advanceBot(for: other)
        #expect(game.turnOwner == host && game.actors == [host])
        #expect(game.view(for: guest).tradeOffer == nil && game.view(for: host).tradeOffer == nil)
    }

    private func seededState(variant: GameVariant = .standard) -> GameState {
        GameSetup.newGame(board: BoardGenerator.standard(), seed: 3, playerCount: 3, variant: variant)
    }

    private func deal(_ cards: [Resource: Int], to seat: PlayerID, in state: inout GameState) {
        for (resource, amount) in cards {
            state.players[seat.index].resources[resource, default: 0] += amount
            state.bank[resource, default: 0] -= amount
        }
    }

    private func restored(_ state: GameState, allowsAITradeOffers: Bool? = nil) throws -> OnlineGameplay {
        try restored(GameSession(state: state, policies: [:], policySeed: 7), allowsAITradeOffers: allowsAITradeOffers)
    }

    private func restored(_ session: GameSession, allowsAITradeOffers: Bool? = nil) throws -> OnlineGameplay {
        let fixture = CheckpointFixture(checkpoint: session.checkpoint, allowsAITradeOffers: allowsAITradeOffers)
        return try JSONDecoder().decode(OnlineGameplay.self, from: JSONEncoder().encode(fixture))
    }

    private func reopened(_ gameplay: OnlineGameplay) throws -> OnlineGameplay {
        try JSONDecoder().decode(OnlineGameplay.self, from: JSONEncoder().encode(gameplay))
    }
}

private struct CheckpointFixture: Encodable {
    let version = 1
    let rulesVersion = RulesEngine.currentRulesVersion
    let roles: [OnlineSeatRole] = [.human, .human, .human]
    let turnGeneration = 0
    let checkpoint: GameSession.Checkpoint
    let allowsAITradeOffers: Bool?
}

import Foundation
import Testing
import CatanEngine
import EmpiresOnline
@testable import Settlers

@MainActor
struct OnlinePlayModelRecoveryTests {
    @Test(arguments: [false, true])
    func reconnectSettlesPendingMoveWithoutLeavingAnotherMatch(rejected: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try await RecoveryFixture(directory: directory, commitBeforeDisconnect: !rejected)
        defer { fixture.clearStorage() }
        let model = fixture.model

        await model.restore()
        let original = try await fixture.loseFirstSubmission()
        if rejected { try await fixture.advanceFromOtherDevice(using: original) }
        #expect(await model.run(.view(matchID: fixture.other.id)))
        let other = try #require(model.match)
        let otherMove = try #require(other.gameplay?.legalMoves.first)

        await model.submit(otherMove, in: other)
        #expect(try fixture.storage.read(OnlineStorageKey.submission) != nil)
        #expect(await fixture.transport.attempts == [original])
        #expect(model.isConfirmingMoveInAnotherMatch)

        await model.refresh()
        #expect(await fixture.transport.attempts == [original, original])
        #expect(model.match?.id == other.id)
        #expect(!model.hasPendingSubmission)
        #expect(try fixture.storage.read(OnlineStorageKey.submission) == nil)
        #expect(try await fixture.firstRevision() == fixture.first.revision + 1)

        await model.submit(otherMove, in: try #require(model.match))
        #expect(model.match?.revision == other.revision + 1)
    }

    @Test func reconnectPublishesConfirmedMoveInItsMatch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try await RecoveryFixture(directory: directory, commitBeforeDisconnect: true)
        defer { fixture.clearStorage() }

        await fixture.model.restore()
        let original = try await fixture.loseFirstSubmission()
        await fixture.model.refresh()

        #expect(await fixture.transport.attempts == [original, original])
        #expect(fixture.model.match?.id == fixture.first.id)
        #expect(fixture.model.match?.revision == fixture.first.revision + 1)
        #expect(!fixture.model.hasPendingSubmission)
    }

    @Test func unreadPurchaseRestoresOnlyForItsMatchAndAccount() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try await RecoveryFixture(directory: directory, commitBeforeDisconnect: true)
        defer { fixture.clearStorage() }
        let model = fixture.model
        await model.restore()
        let account = try #require(model.account)
        let key = OnlineStorageKey.cardReveals(for: account.id)
        defer { try? fixture.storage.remove(key) }
        try fixture.storage.write(JSONEncoder().encode([fixture.first.id: DevCardType.monopoly]), key: key)

        let transport = fixture.transport
        let resumed = OnlinePlayModel(storage: fixture.storage) { try await transport.send($0, bearer: $1) }
        await resumed.restore()
        #expect(await resumed.run(.view(matchID: fixture.other.id)))
        #expect(resumed.purchasedCard(in: fixture.other) == nil)
        #expect(resumed.purchasedCard(in: fixture.first) == nil)
        #expect(await resumed.run(.view(matchID: fixture.first.id)))
        #expect(resumed.purchasedCard(in: fixture.first) == .monopoly)
        await resumed.refresh()
        #expect(resumed.purchasedCard(in: fixture.first) == .monopoly)
        await resumed.signOut()
        await resumed.recover(using: fixture.guest)
        #expect(await resumed.run(.view(matchID: fixture.first.id)))
        #expect(resumed.purchasedCard(in: try #require(resumed.match)) == nil)
        await resumed.signOut()
        await resumed.recover(using: fixture.host)
        #expect(await resumed.run(.view(matchID: fixture.first.id)))
        resumed.dismissPurchasedCard(in: fixture.first)
        #expect(resumed.purchasedCard(in: fixture.first) == nil)
        #expect(try fixture.storage.read(key) == nil)
    }

    @Test(arguments: [false, true])
    func rejectedTradeRetainsItsDraftInTheOriginalDecision(interrupted: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try await RecoveryFixture(directory: directory, commitBeforeDisconnect: false)
        defer { fixture.clearStorage() }
        var model = fixture.model
        await model.restore()
        let key = OnlineStorageKey.rejectedOffers(for: try #require(model.account).id)
        defer { try? fixture.storage.remove(key) }
        let (position, offer) = try await fixture.unfundedTrade()
        await fixture.transport.setFirstSubmissionDisconnect(interrupted)
        await model.submit(.proposeTrade(offer), in: position)
        if interrupted {
            #expect(model.hasPendingSubmission)
            let inFlight = try #require(try fixture.storage.read(OnlineStorageKey.submission))
            #expect(await model.run(.view(matchID: fixture.other.id)))
            await model.retrySubmission()
            #expect(model.match?.id == fixture.other.id)
            #expect(model.rejectedOffer(in: fixture.other) == nil)
            #expect(model.rejectedOffer(in: position) == nil)
            #expect(try fixture.storage.read(key) != nil)
            #expect(try fixture.storage.read(OnlineStorageKey.submission) == nil)
            // Simulate termination after the rejection write but before the
            // pending command was removed. Restore must avoid a third send.
            try fixture.storage.write(inFlight, key: OnlineStorageKey.submission)
            model = fixture.freshModel()
            await model.restore()
            #expect(!model.hasPendingSubmission)
            #expect(await model.run(.view(matchID: fixture.other.id)))
            #expect(model.rejectedOffer(in: fixture.other) == nil)
            #expect(await model.run(.view(matchID: position.id)))
        } else {
            await fixture.transport.disconnectNextView()
            await model.refresh()
            #expect(model.isOffline)
        }
        #expect(!model.hasPendingSubmission)
        #expect(try fixture.storage.read(OnlineStorageKey.submission) == nil)
        #expect(model.rejectedOffer(in: try #require(model.match)) == offer)
        let attempts = await fixture.transport.attempts
        #expect(attempts.count == (interrupted ? 2 : 1))
        #expect(attempts.first == attempts.last)
        #expect(model.message == nil)
        await model.refresh()
        if interrupted {
            let endTurn = OnlineCommand(decisionID: try #require(position.pending.first).id,
                                        revision: position.revision, move: .endTurn)
            _ = try await fixture.authority.handle(.submit(matchID: position.id, command: endTurn), bearer: fixture.host)
            await model.refresh()
        } else {
            await model.signOut()
            await model.recover(using: fixture.guest)
            model = fixture.freshModel()
            await model.restore()
            #expect(await model.run(.view(matchID: position.id)))
            #expect(model.rejectedOffer(in: position) == nil)
            #expect(try fixture.storage.read(key) != nil)
            await model.signOut()
            await model.recover(using: fixture.host)
            model = fixture.freshModel()
            await model.restore()
            #expect(await model.run(.view(matchID: position.id)))
            #expect(model.rejectedOffer(in: position) == offer)
            model.dismissRejectedOffer(UUID(), in: position)
            #expect(model.rejectedOffer(in: position) == offer)
            model.dismissRejectedOffer(offer.id, in: position)
        }
        #expect(try fixture.storage.read(key) == nil)
        model = fixture.freshModel()
        await model.restore()
        #expect(await model.run(.view(matchID: position.id)))
        #expect(model.rejectedOffer(in: try #require(model.match)) == nil)
    }

    @Test func accountRecoveryNeverRetriesThePreviousAccountsMove() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fixture = try await RecoveryFixture(directory: directory, commitBeforeDisconnect: false)
        defer { fixture.clearStorage() }

        await fixture.model.restore()
        let original = try await fixture.loseFirstSubmission()
        await fixture.model.signOut()
        await fixture.model.recover(using: fixture.guest)
        await fixture.model.refresh()

        #expect(fixture.model.account?.name == "Guest")
        #expect(!fixture.model.hasPendingSubmission)
        #expect(await fixture.transport.attempts == [original])
        #expect(try await fixture.firstRevision() == fixture.first.revision)
    }
}

@MainActor
private struct RecoveryFixture {
    let authority: OnlineAuthority
    let transport: InterruptedMoveTransport
    let storage: OnlineSecureStore
    let model: OnlinePlayModel
    let first: OnlineMatchView
    let other: OnlineMatchView
    let host: String
    let guest: String

    init(directory: URL, commitBeforeDisconnect: Bool) async throws {
        let authority = try OnlineAuthority(directory: directory, clock: { Date(timeIntervalSince1970: 1_000) })
        let host = try await Self.bearer(named: "Host", on: authority)
        let guest = try await Self.bearer(named: "Guest", on: authority)
        let first = try await Self.start(.asynchronous, on: authority, host: host, guest: guest)
        let other = try await Self.start(.timedLive, on: authority, host: host, guest: guest)
        let endpoint = try #require(URL(string: "https://\(UUID().uuidString).example.invalid"))
        let storage = OnlineSecureStore(endpoint: endpoint)
        try storage.write(Data(host.utf8), key: OnlineStorageKey.bearer)
        let transport = InterruptedMoveTransport(authority: authority, match: first.id,
                                                 commitBeforeDisconnect: commitBeforeDisconnect)
        self.authority = authority
        self.transport = transport
        self.storage = storage
        model = OnlinePlayModel(storage: storage) { request, bearer in try await transport.send(request, bearer: bearer) }
        self.first = first
        self.other = other
        self.host = host
        self.guest = guest
    }

    func loseFirstSubmission() async throws -> OnlineCommand {
        #expect(await model.run(.view(matchID: first.id)))
        let position = try #require(model.match)
        await model.submit(try #require(position.gameplay?.legalMoves.first), in: position)
        #expect(model.hasPendingSubmission)
        #expect(model.isOffline)
        return try #require(await transport.attempts.first)
    }

    func freshModel() -> OnlinePlayModel {
        let transport = self.transport
        return OnlinePlayModel(storage: storage) { try await transport.send($0, bearer: $1) }
    }

    func advanceFromOtherDevice(using original: OnlineCommand) async throws {
        let another = OnlineCommand(decisionID: original.decisionID, revision: original.revision, move: original.move)
        _ = try await authority.handle(.submit(matchID: first.id, command: another), bearer: host)
    }

    /// Finish the real snake setup to reach a trade-capable host decision.
    func unfundedTrade() async throws -> (OnlineMatchView, TradeOffer) {
        let request = OnlineRequest.view(matchID: first.id)
        for _ in 0..<40 {
            let position = try await Self.position(request, on: authority, bearer: host)
            let decision = try #require(position.pending.first)
            if position.gameplay?.canProposeTrade == true {
                let give = try #require(position.gameplay?.resources.first(where: { $0.value > 0 })).key
                let guestView = try await Self.position(request, on: authority, bearer: guest)
                let cards = try #require(guestView.gameplay?.resources)
                let total = cards.values.reduce(0, +)
                let want = try #require(Resource.allCases.first(where: { $0 != give && cards[$0, default: 0] < total }))
                let offer = TradeOffer(from: position.viewer, recipient: guestView.viewer,
                                       give: [give: 1], want: [want: cards[want, default: 0] + 1])
                #expect(await model.run(request))
                return (position, offer)
            }
            if decision.seat.index == 2 {
                try await authority.tick()
            } else {
                let bearer = decision.seat.index == 0 ? host : guest
                let actor = try await Self.position(request, on: authority, bearer: bearer)
                let gameplay = try #require(actor.gameplay)
                let move = try #require(gameplay.legalMoves.first(where: {
                    guard case .placeInitialSettlement(let vertex) = $0 else { return true }
                    return gameplay.board.tiles.filter { tile in
                        if case .resource = tile.kind { return vertex.touchingTiles.contains(tile.coordinate) }
                        return false
                    }.count >= 2
                }))
                let command = OnlineCommand(decisionID: decision.id, revision: actor.revision, move: move)
                _ = try await authority.handle(.submit(matchID: first.id, command: command), bearer: bearer)
            }
        }
        throw OnlineError.invalidRequest
    }

    func firstRevision() async throws -> Int {
        try await Self.position(.view(matchID: first.id), on: authority, bearer: host).revision
    }

    func clearStorage() {
        try? storage.remove(OnlineStorageKey.submission)
        try? storage.remove(OnlineStorageKey.bearer)
    }

    private static func bearer(named name: String, on authority: OnlineAuthority) async throws -> String {
        let response = try await authority.handle(.createAccount(name: name), bearer: nil)
        guard case .account(let account) = response else { throw OnlineClientError.unexpectedResponse }
        return try #require(account.bearer)
    }

    private static func start(_ pace: OnlinePace, on authority: OnlineAuthority,
                              host: String, guest: String) async throws -> OnlineMatchView {
        let configuration = OnlineConfiguration(pace: pace, mode: .classic, rules: .standard,
                                                aiSeats: [nil, nil, .classicAI])
        let created = try await position(.createRoom(configuration: configuration, civilization: "medieval"),
                                         on: authority, bearer: host)
        let joined = try await position(.join(code: created.code, civilization: "greece"), on: authority, bearer: guest)
        for bearer in [host, guest] {
            _ = try await authority.handle(.ready(matchID: joined.id, isReady: true, revision: joined.lobbyRevision),
                                           bearer: bearer)
        }
        return try await position(.start(matchID: joined.id, revision: joined.lobbyRevision), on: authority, bearer: host)
    }

    private static func position(_ request: OnlineRequest, on authority: OnlineAuthority,
                                 bearer: String) async throws -> OnlineMatchView {
        let response = try await authority.handle(request, bearer: bearer)
        guard case .match(let position) = response else { throw OnlineClientError.unexpectedResponse }
        return position
    }
}

private actor InterruptedMoveTransport {
    let authority: OnlineAuthority
    let match: UUID
    let commitBeforeDisconnect: Bool
    private(set) var attempts: [OnlineCommand] = []
    private var disconnectFirst = true
    private var failsNextView = false

    init(authority: OnlineAuthority, match: UUID, commitBeforeDisconnect: Bool) {
        self.authority = authority
        self.match = match
        self.commitBeforeDisconnect = commitBeforeDisconnect
    }

    func setFirstSubmissionDisconnect(_ enabled: Bool) { disconnectFirst = enabled }
    func disconnectNextView() { failsNextView = true }

    func send(_ request: OnlineRequest, bearer: String?) async throws -> OnlineResponse {
        do {
            if case .submit(let id, let command) = request, id == match {
                attempts.append(command)
                if attempts.count == 1, disconnectFirst {
                    if commitBeforeDisconnect { _ = try await authority.handle(request, bearer: bearer) }
                    throw URLError(.networkConnectionLost)
                }
            }
            if case .view = request, failsNextView {
                failsNextView = false
                throw URLError(.timedOut)
            }
            return try await authority.handle(request, bearer: bearer)
        } catch OnlineError.conflict {
            throw OnlineClientError.rejected(409, .conflict)
        } catch OnlineError.recipientCannotSupply {
            throw OnlineClientError.rejected(400, .recipientCannotSupply)
        }
    }
}

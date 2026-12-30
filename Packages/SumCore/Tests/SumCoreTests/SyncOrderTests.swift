import Foundation
import Testing
import SumCore

@Suite("Every device keeps the same copy of a session")
struct SyncOrderTests {
    private struct Copy { var at: Double; var key: String; var owner: Bool }

    private func settle(_ copies: [Copy], isEntry: Bool) -> String {
        var kept = copies[0]
        for copy in copies.dropFirst() where SyncOrder.replaces(
            incoming: Date(timeIntervalSinceReferenceDate: copy.at), incomingKey: copy.key, isFromOwner: copy.owner,
            existing: Date(timeIntervalSinceReferenceDate: kept.at), existingKey: kept.key, isEntry: isEntry
        ) { kept = copy }
        return kept.key
    }

    private func orders(_ copies: [Copy]) -> [[Copy]] {
        copies.count < 2 ? [copies] : copies.indices.flatMap { i in
            var rest = copies
            let first = rest.remove(at: i)
            return orders(rest).map { [first] + $0 }
        }
    }

    @Test("Whatever order copies arrive in, the same one stays")
    func anyOrder() {
        let entry = [Copy(at: 10.9, key: "a", owner: true), Copy(at: 10.1, key: "c", owner: false), Copy(at: 10.5, key: "b", owner: false), Copy(at: 9, key: "z", owner: true)]
        #expect(Set(orders(entry).map { settle($0, isEntry: true) }) == ["c"])
        let session = [Copy(at: 10.2, key: "owner", owner: true), Copy(at: 10.8, key: "other", owner: false), Copy(at: 8, key: "old", owner: false)]
        #expect(Set(orders(session).map { settle($0, isEntry: false) }) == ["owner"])
        // An edit made on another device a moment later wins everywhere, the owner included.
        let edited = session + [Copy(at: 12, key: "edit", owner: false)]
        #expect(Set(orders(edited).map { settle($0, isEntry: false) }) == ["edit"])
    }

    @Test("Dates are cut as they are when sent")
    func wholeSeconds() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        for seconds in [819_014_400.912983, 819_029_186.191433, 819_029_316.0, 819_029_316.999] {
            let date = Date(timeIntervalSinceReferenceDate: seconds)
            #expect(try decoder.decode([Date].self, from: encoder.encode([date])) == [date.wholeSecond])
        }
    }
}

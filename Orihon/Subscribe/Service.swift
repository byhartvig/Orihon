import Foundation
import StoreKit

/// The Bogreol that is subscribed to in the app. Its address isn't in the code: it is put in when the app is built for the App Store.
/// Without it the app has nothing to sell, and only reads what is on the phone or on a server of one's own.
enum Service {
    static let address: URL? = Testing.service ?? (Bundle.main.object(forInfoDictionaryKey: "OrihonService") as? String).flatMap { $0.isEmpty ? nil : Server.address(from: $0) }
    static var privacy: URL? { address?.appending(path: "privacy") }
    /// Apple's own, which apply to every app that hasn't any of its own.
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    /// How many gigabytes there are in each is the last part of its name.
    static let plans = offered + [larger]
    /// The same library by the year and by the month. Apple's page has chosen the first when it opens.
    static let offered = ["dk.byhartvig.orihon.year.50", "dk.byhartvig.orihon.50"]
    /// Only shown to someone whose library is nearly full.
    static let larger = "dk.byhartvig.orihon.200"

    /// What is subscribed to now, signed by Apple.
    static func bought() async -> String? {
        var newest: (at: Date, signed: String)?
        for await found in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let transaction) = found, plans.contains(transaction.productID), transaction.purchaseDate > newest?.at ?? .distantPast else { continue }
            newest = (transaction.purchaseDate, found.jwsRepresentation)
        }
        return newest?.signed
    }

    /// Renewals, and what is bought or changed outside the app. Kept up as long as the app runs.
    static func listen(for library: Library) async {
        if library.isService, let bought = await bought() { await library.tellBought(bought) }
        for await found in StoreKit.Transaction.updates {
            guard case .verified(let transaction) = found, plans.contains(transaction.productID) else { continue }
            if transaction.revocationDate == nil { await library.tellBought(found.jwsRepresentation) }
            // It can still be found by `bought` when there is no library yet.
            await transaction.finish()
        }
    }
}

/// What the server tells about the subscription. All sizes are in bytes.
nonisolated struct Plan: Decodable, Equatable, Sendable {
    var used: Int64
    /// Nil for the owner of the server, who has no limit. Nothing when the subscription has ended.
    var room: Int64?
    /// "apple", or who it was bought from before that.
    var seller: String?
    var canFind: Bool?
    var finds: Bool?
    /// The reader hasn't been asked yet.
    var asksToFind: Bool?
    /// Nil on a Bogreol from before one could use a key of one's own.
    var ai: AI?

    /// Bought in the app, nearly full, and there is a larger one.
    var needsMore: Bool { seller == "apple" && room.map { $0 > 0 && $0 < 200_000_000_000 && used > $0 / 10 * 8 } == true }

    struct AI: Decodable, Equatable, Sendable {
        /// Who is asked now, if anybody. One this version doesn't know is told by its name.
        var provider: String?
        var name: String?
        /// The key is the reader's own.
        var isOwn: Bool
        /// The last four letters of it. The rest never comes back.
        var ending: String?
        /// What is wrong with it.
        var problem: String?
        var takesKey: Bool
    }
}

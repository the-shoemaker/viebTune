import Foundation

/// What iPhone and Apple Watch tell each other.
enum WatchTalk {
    /// Names in the messages.
    static let account = "account", pins = "pins", wish = "wish", held = "held", ask = "ask", lyrics = "lyrics"

    /// Something to download on the watch, or to remove there.
    struct Wish: Codable, Sendable { var item: Item; var wanted: Bool }

    /// What the watch holds, for the iPhone's settings.
    struct Holdings: Codable, Equatable, Sendable {
        struct One: Codable, Equatable, Identifiable, Sendable {
            var item: Item
            var songs: Int, size: Int64
            /// 0…1 while it's on its way, 1 once it's there.
            var done: Double
            var failed: Bool
            var id: String { item.ratingKey }
        }
        var all: [One]
        var used: Int64, free: Int64
        /// Why nothing is moving right now.
        var obstacle: String?
    }

    /// Small: messages between the two may only be so big.
    static func pack(_ value: some Encodable) -> Data? { (try? JSONEncoder().encode(value)).flatMap { try? ($0 as NSData).compressed(using: .lzfse) as Data } }
    static func unpack<T: Decodable>(_ type: T.Type, _ data: Any?) -> T? { (data as? Data).flatMap { try? ($0 as NSData).decompressed(using: .lzfse) as Data }.flatMap { try? JSONDecoder().decode(type, from: $0) } }
}

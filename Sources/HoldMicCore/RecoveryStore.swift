import Foundation

struct Original: Codable, Equatable {
    let control: Control
    let value: Float
    var used: Bool
}

typealias Originals = [String: [Original]]

protocol RecoveryStore: AnyObject {
    var entries: Originals { get }
    func save(_ records: [Original]?, uid: String) throws
}

// A single writer owns this file. Save the full next version before the
// first hardware write, and keep unplugged devices until verified restore.
final class RecoveryLog: RecoveryStore {
    private let url: URL
    private(set) var entries: Originals

    init(url: URL) throws {
        self.url = url
        do {
            entries = try JSONDecoder().decode(Originals.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            entries = [:]
        }
        for records in entries.values {
            guard Set(records.map(\.control)).count == records.count,
                  records.allSatisfy({ (0...1).contains($0.value) &&
                      ($0.control.kind != .mute || $0.value == 0 || $0.value == 1) }) else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
    }

    func save(_ records: [Original]?, uid: String) throws {
        guard entries[uid] != records else { return }
        var next = entries
        next[uid] = records
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: url, options: .atomic)
        entries = next
    }
}

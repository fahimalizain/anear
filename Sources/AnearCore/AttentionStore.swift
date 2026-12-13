import Foundation

/// Loads and saves the delivery log (`AttentionLog`) as ISO-8601-dated,
/// pretty-printed JSON at `~/Library/Application Support/Anear/attention.json`,
/// mirroring `ConfigStore`.
///
/// `load` never throws and never writes: a missing, empty, or undecodable file
/// reads as an empty log, so a corrupt stats file costs the user their history,
/// never the app. The log is capped at `AttentionLog.maxEntries` on load, save,
/// and append. Timestamps are persisted at whole-second precision, which is all
/// a delivery log needs.
public struct AttentionStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// The log file for a normal install:
    /// Application Support/Anear/attention.json.
    public static func defaultFileURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Anear", isDirectory: true)
            .appendingPathComponent("attention.json", isDirectory: false)
    }

    public func load() -> AttentionLog {
        guard let data = try? Data(contentsOf: fileURL),
            let log = try? Self.decoder().decode(AttentionLog.self, from: data)
        else {
            return AttentionLog()
        }
        return log
    }

    public func save(_ log: AttentionLog) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try Self.encoder().encode(AttentionLog(entries: log.entries))
        try data.write(to: fileURL, options: .atomic)
    }

    /// Loads, appends, saves. Best effort: a failed write is not worth
    /// interrupting a delivery for.
    public func append(_ entry: AttentionEntry) {
        var log = load()
        log.append(entry)
        try? save(log)
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

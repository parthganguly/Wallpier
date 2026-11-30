import Foundation

// The SAAM catalogue generator: verify the evidence snapshot, emit the bundled catalogue.//
// The snapshot directory is the verified evidence Sol recorded: `snapshot.json` (the exact shard list with
// sizes and SHA-256 digests, fetched from the museum's own origin), `index.txt` (the origin's own listing),
// and `shards/` with the EDAN shard files `00.txt` … `ff.txt`. Every digest is recomputed and must match
// before a single record is read; any mismatch, any shard outside the SAAM origin, any missing or repeated
// shard name, and the generator stops instead of shipping an unverified catalogue.
//
// Compile the two files together as one module, then run the tool from the repository root:
//
//   swiftc Wallpier/SAAMCatalog.swift Scripts/GenerateSAAMCatalog.swift -o saam-generate
//   ./saam-generate --snapshot <evidence snapshot directory> --output Wallpier/Resources/SAAMCatalog.jsonz
//
// The output is zlib-compressed JSON with an 8-byte big-endian length header; the app decodes exactly that.
// The run is deterministic: the same snapshot yields byte-identical output, and the summary (with the output's
// own SHA-256) is printed to stderr so a re-run can be checked line for line.

@main
final class GenerateSAAMCatalog {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        var snapshot: URL?
        var output: URL?
        var pending = arguments
        while !pending.isEmpty {
            let flag = pending.removeFirst()
            func value(_ name: String) -> URL {
                guard !pending.isEmpty else {
                    FileHandle.standardError.write(Data("error: \(name) needs a path\n".utf8)); exit(2)
                }
                return URL(fileURLWithPath: pending.removeFirst())
            }
            switch flag {
            case "--snapshot": snapshot = value("--snapshot")
            case "--output": output = value("--output")
            default:
                FileHandle.standardError.write(Data("error: unknown argument \(flag)\n".utf8)); exit(2)
            }
        }
        guard let snapshot, let output else {
            FileHandle.standardError.write(Data("usage: saam-generate --snapshot <dir> --output <file>\n".utf8))
            exit(2)
        }
        do {
            try run(snapshot: snapshot, output: output)
        } catch {
            FileHandle.standardError.write(Data("error: \(error)\n".utf8))
            exit(1)
        }
    }

    private static func run(snapshot: URL, output: URL) throws {
        let (bundle, payload, summary) = try SAAMCatalog.generate(snapshotDirectory: snapshot)
        try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
        try payload.write(to: output)
        let digest = SAAMCatalog.sha256Hex(payload)
        var report = [
            "snapshot: \(snapshot.path)",
            "snapshot date: \(bundle.snapshotDate)",
            "shards verified: \(bundle.shardCount) (\(bundle.sourceBytes) bytes)",
            "records read: \(summary.records)",
            "records in bundle: \(summary.entries)",
            "left out — not an edanmdm record: \(summary.notEDAN)",
            "left out — no content: \(summary.noContent)",
            "left out — metadata not CC0: \(summary.notCC0)",
            "left out — no published CC0 high-resolution JPEG: \(summary.noPublishedImage)",
            "records with several published images (first kept): \(summary.multiImageRecords)",
            "output: \(output.path) (\(payload.count) bytes)",
            "output sha256: \(digest)",
        ]
        for (reason, count) in summary.reasons.sorted(by: { $0.key < $1.key }) {
            if !["not an edanmdm record", "no content", "metadata is not CC0", "no published CC0 high-resolution JPEG"].contains(reason) {
                report.append("left out — \(reason): \(count)")
            }
        }
        FileHandle.standardError.write(Data((report.joined(separator: "\n") + "\n").utf8))
    }
}

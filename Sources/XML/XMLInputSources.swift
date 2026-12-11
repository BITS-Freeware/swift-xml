// XMLInputSources.swift
// swift-xml
//
// The byte sources the incremental input layer reads from (roadmap
// M9 step 2): in-memory arrays and Data, a file read in 64 KiB
// chunks, and the feed/finish queue the streaming parser uses.

import Foundation

// MARK: - Byte sources

/// A source of document bytes, read in chunks.
///
/// `nextChunk()` returns the next chunk, or an empty array when no data is
/// available right now. `exhausted` says whether the source is done for good:
/// once it is true (and the queue is empty) the parser knows the document has
/// ended. A whole-buffer source is exhausted as soon as its bytes are handed
/// over; `ChunkQueueSource` (the `feed`/`finish` API) is exhausted only after
/// `finish()` and the queue drain.
public protocol ByteSource {
    /// The next chunk of bytes, or an empty array when no data is available
    /// right now.
    mutating func nextChunk() throws -> [UInt8]
    /// Whether the source is exhausted (no more data will ever arrive).
    var exhausted: Bool { get }
}

/// A byte source over an in-memory `[UInt8]`.
public struct ArrayByteSource: ByteSource {
    let bytes: [UInt8]
    var offset = 0
    public init(_ bytes: [UInt8]) { self.bytes = bytes }
    public mutating func nextChunk() throws -> [UInt8] {
        guard offset < bytes.count else { return [] }
        let chunk = Array(bytes[offset...])
        offset = bytes.count
        return chunk
    }
    public var exhausted: Bool { offset >= bytes.count }
}

/// A byte source over a `Data`.
public struct DataByteSource: ByteSource {
    let data: Data
    var offset = 0
    public init(_ data: Data) { self.data = data }
    public mutating func nextChunk() throws -> [UInt8] {
        guard offset < data.count else { return [] }
        let chunk = data.subdata(in: offset..<data.count)
        offset = data.count
        return [UInt8](chunk)
    }
    public var exhausted: Bool { offset >= data.count }
}

/// A byte source that reads a file in 64 KiB chunks.
///
/// The file is mapped read-only (`.mappedIfSafe`) when the platform supports
/// it, and the chunks are slices of the mapping. Reading with
/// `FileHandle.readData` instead allocates a fresh `Data` per chunk, and the
/// platform allocator does not return those pages promptly, so a long parse's
/// resident set grows with the number of chunks even though the parser's live
/// working set is bounded; mapping reads page-cache-backed memory and avoids
/// that churn (roadmap M9 step 3). Platforms where mapping is not safe fall
/// back to `readData`.
public struct FileByteSource: ByteSource {
    /// The chunk size: 64 KiB.
    public static let chunkSize = 65_536
    let path: String
    /// The mapped file, when mapping is available; nil when the source falls
    /// back to `FileHandle.readData`.
    var mapped: Data?
    var handle: FileHandle?
    var offset = 0
    var eof = false

    public init(path: String) { self.path = path }

    /// Open the file: map it read-only when the platform supports it, so the
    /// chunks are slices of the mapping rather than fresh per-chunk
    /// allocations. Falls back to a `FileHandle` when mapping is not safe.
    private mutating func open() throws {
        if mapped != nil || handle != nil { return }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path),
                                    options: .mappedIfSafe), !data.isEmpty {
            mapped = data
            return
        }
        handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    }

    public mutating func nextChunk() throws -> [UInt8] {
        if eof { return [] }
        try open()
        if let data = mapped {
            guard offset < data.count else {
                eof = true
                return []
            }
            let end = min(offset + Self.chunkSize, data.count)
            let chunk = data.subdata(in: offset..<end)
            offset = end
            return [UInt8](chunk)
        }
        let chunk = handle!.readData(ofLength: Self.chunkSize)
        if chunk.isEmpty {
            eof = true
            return []
        }
        return [UInt8](chunk)
    }
    public var exhausted: Bool { eof }
}

/// A byte source fed by `XMLParser.feed(_:)`: chunks arrive through a queue,
/// and the source is exhausted once `finish()` was called and the queue
/// drained.
final class ChunkQueueSource: ByteSource {
    private var queue: [[UInt8]] = []
    private var finished = false

    func feed(_ bytes: [UInt8]) {
        queue.append(bytes)
    }
    func finish() {
        finished = true
    }

    func nextChunk() throws -> [UInt8] {
        guard !queue.isEmpty else { return [] }
        return queue.removeFirst()
    }
    var exhausted: Bool { finished && queue.isEmpty }
}

/// Boxes a `ByteSource` so its mutating methods can be called through a
/// reference.
final class _SourceBox {
    var source: any ByteSource
    init(_ source: any ByteSource) { self.source = source }
}

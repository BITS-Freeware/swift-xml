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
public struct FileByteSource: ByteSource {
    /// The chunk size: 64 KiB.
    public static let chunkSize = 65_536
    let path: String
    var handle: FileHandle?
    var eof = false

    public init(path: String) { self.path = path }

    public mutating func nextChunk() throws -> [UInt8] {
        if eof { return [] }
        if handle == nil {
            handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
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

// Sources/DelegateCore/Transport/HTTPTransport.swift
// -----------------------------------------------------------------------------
// Batched HTTP POST transport. Serializes a batch of `DCEvent` to JSON,
// gzip-compresses the body, POSTs to the configured endpoint with a
// `dc_pk_live_*` write key on the `Authorization` header.
//
// Responsible for network I/O + retry coordination with RetryPolicy. Not
// responsible for queue persistence (EventQueue owns that).
// -----------------------------------------------------------------------------

import Foundation
#if canImport(Compression)
import Compression
#endif

public struct DCTransportResult: Sendable {
    public let accepted: Int
    public let rejected: Int
    public let retryable: Bool
    public let statusCode: Int
}

public enum DCTransportError: Error, Sendable {
    case missingWriteKey
    case invalidURL
    case serializationFailed
    case networkFailure(underlying: String)
    case nonRetryable(status: Int, body: String?)
}

public struct HTTPTransport: Sendable {
    public let endpoint: URL
    public let writeKey: String
    public let session: URLSession
    public let useGzip: Bool

    public init(endpoint: URL, writeKey: String, session: URLSession = .shared, useGzip: Bool = true) {
        self.endpoint = endpoint
        self.writeKey = writeKey
        self.session = session
        self.useGzip = useGzip
    }

    /// POST a single batch. Caller (EventQueue drainer) handles retry loop
    /// using `DCRetryPolicy`.
    public func sendBatch(_ events: [DCEvent]) async throws -> DCTransportResult {
        guard !writeKey.isEmpty else { throw DCTransportError.missingWriteKey }

        // Build batch payload matching the server /v1/batch schema.
        let batchBody: [String: Any] = [
            "batch": events.map { $0.asJSONDictionary() },
            "sent_at": ISO8601DateFormatter().string(from: Date()),
            "sdk": [
                "name": "delegate-ios",
                "version": DCVersion.string,
            ],
        ]

        var bodyData: Data
        do {
            bodyData = try JSONSerialization.data(withJSONObject: batchBody, options: [.sortedKeys])
        } catch {
            throw DCTransportError.serializationFailed
        }

        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(writeKey)", forHTTPHeaderField: "Authorization")
        req.setValue("delegate-ios/\(DCVersion.string)", forHTTPHeaderField: "User-Agent")

        if useGzip, let gzipped = Self.gzip(bodyData) {
            bodyData = gzipped
            req.setValue("gzip", forHTTPHeaderField: "Content-Encoding")
        }
        req.httpBody = bodyData

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw DCTransportError.networkFailure(underlying: error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw DCTransportError.networkFailure(underlying: "non-HTTP response")
        }

        let status = http.statusCode
        switch status {
        case 200..<300:
            return DCTransportResult(accepted: events.count, rejected: 0, retryable: false, statusCode: status)
        case 429, 500, 502, 503, 504:
            return DCTransportResult(accepted: 0, rejected: events.count, retryable: true, statusCode: status)
        default:
            let body = String(data: data, encoding: .utf8)
            throw DCTransportError.nonRetryable(status: status, body: body)
        }
    }

    // MARK: - gzip

    /// Compress the batch payload using Apple's Compression framework.
    /// COMPRESSION_ZLIB produces a raw DEFLATE stream — we wrap it in a gzip
    /// envelope (10-byte header + CRC32 + ISIZE footer) to match the
    /// Content-Encoding: gzip wire format.
    internal static func gzip(_ data: Data) -> Data? {
        #if canImport(Compression)
        return data.withUnsafeBytes { (rawBuf: UnsafeRawBufferPointer) -> Data? in
            guard let src = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return nil }
            let srcSize = data.count
            // Over-allocate — compressed output can be slightly larger than input for tiny inputs.
            let capacity = max(srcSize + 128, 1024)
            let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: capacity)
            defer { dst.deallocate() }
            let written = compression_encode_buffer(dst, capacity, src, srcSize, nil, COMPRESSION_ZLIB)
            guard written > 0 else { return nil }

            var out = Data()
            // gzip header: magic (1f 8b), method DEFLATE (08), flags (00), mtime (0), xfl (0), os (ff = unknown)
            out.append(contentsOf: [0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xff])
            out.append(Data(bytes: dst, count: written))
            let crc = Self.crc32(data)
            out.append(UInt8(truncatingIfNeeded: crc))
            out.append(UInt8(truncatingIfNeeded: crc >> 8))
            out.append(UInt8(truncatingIfNeeded: crc >> 16))
            out.append(UInt8(truncatingIfNeeded: crc >> 24))
            let isize = UInt32(srcSize & 0xffffffff)
            out.append(UInt8(truncatingIfNeeded: isize))
            out.append(UInt8(truncatingIfNeeded: isize >> 8))
            out.append(UInt8(truncatingIfNeeded: isize >> 16))
            out.append(UInt8(truncatingIfNeeded: isize >> 24))
            return out
        }
        #else
        return nil
        #endif
    }

    /// Table-less CRC32 (IEEE 802.3 polynomial). Slow but small — batch
    /// payloads are <100KB typical.
    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xffffffff
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                let mask: UInt32 = (crc & 1) != 0 ? 0xedb88320 : 0
                crc = (crc >> 1) ^ mask
            }
        }
        return crc ^ 0xffffffff
    }
}

// MARK: - SDK version

internal enum DCVersion {
    /// Kept in sync with CHANGELOG + Package.swift publishing tag.
    static let string: String = "0.2.0"
}

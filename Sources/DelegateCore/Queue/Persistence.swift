// Sources/DelegateCore/Queue/Persistence.swift
// -----------------------------------------------------------------------------
// File-backed persistence for the offline event queue.
//
// Storage format: JSON-line file. One event per line. Makes append-O(1) and
// resumable across process restarts.
//
// PII-bearing fields are AES-GCM encrypted before write. The symmetric key
// is stored in the iOS Keychain under `church.delegate.sdk.queue-key`,
// generated lazily on first write. Non-PII fields are stored plaintext —
// debuggability matters more than over-encryption for innocuous analytics.
//
// See spec §B.4 encryption discussion.
// -----------------------------------------------------------------------------

import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(Security)
import Security
#endif

/// Persistence layer for the event queue. File I/O is synchronous but
/// cheap (JSON-line append). Wrapped in an actor at the queue layer.
public struct QueuePersistence: Sendable {
    public let directory: URL
    public let filename: String
    public let encryptPII: Bool

    public init(directory: URL, filename: String = "dc-queue.jsonl", encryptPII: Bool = true) {
        self.directory = directory
        self.filename = filename
        self.encryptPII = encryptPII
    }

    public var fileURL: URL { directory.appendingPathComponent(filename) }

    /// Create the backing directory if missing.
    public func ensureDirectory() throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
    }

    /// Append one encoded event line.
    public func append(_ line: Data) throws {
        try ensureDirectory()
        let fh: FileHandle
        if FileManager.default.fileExists(atPath: fileURL.path) {
            fh = try FileHandle(forWritingTo: fileURL)
            try fh.seekToEnd()
        } else {
            FileManager.default.createFile(atPath: fileURL.path, contents: nil, attributes: [
                .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication
            ])
            fh = try FileHandle(forWritingTo: fileURL)
        }
        defer { try? fh.close() }
        try fh.write(contentsOf: line)
        try fh.write(contentsOf: Data([0x0a])) // newline
    }

    /// Read all lines. Caller is responsible for filtering truncated lines.
    public func readAllLines() throws -> [Data] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let blob = try Data(contentsOf: fileURL)
        guard !blob.isEmpty else { return [] }
        return blob.split(separator: 0x0a).map { Data($0) }
    }

    /// Rewrite the file with a new list of lines (used after drop-oldest eviction + drain).
    public func rewrite(_ lines: [Data]) throws {
        try ensureDirectory()
        var blob = Data()
        for line in lines {
            blob.append(line)
            blob.append(0x0a)
        }
        try blob.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }

    /// Clear all queued events.
    public func clear() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }

    // MARK: - Encryption

    /// Encrypt one JSON-encoded event. AES-GCM, 256-bit key from Keychain.
    public func encrypt(_ plaintext: Data) throws -> Data {
        #if canImport(CryptoKit)
        let key = try Self.keychainKey()
        let sealed = try AES.GCM.seal(plaintext, using: key)
        guard let combined = sealed.combined else { throw QueuePersistenceError.encryptFailed }
        return combined
        #else
        return plaintext
        #endif
    }

    public func decrypt(_ ciphertext: Data) throws -> Data {
        #if canImport(CryptoKit)
        let key = try Self.keychainKey()
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        return try AES.GCM.open(box, using: key)
        #else
        return ciphertext
        #endif
    }

    // MARK: - Keychain

    #if canImport(CryptoKit) && canImport(Security)
    // Raw AES 256-bit key storage. We use kSecClassGenericPassword instead
    // of kSecClassKey because iOS's Security framework doesn't ship a public
    // kSecAttrKeyTypeAES constant (that's macOS-only). Storing the raw key
    // bytes as a GenericPassword with a unique Service+Account pair gives us
    // the same isolation, hw-key-protected at-rest encryption via Keychain,
    // and works across iOS, iPadOS, watchOS, tvOS, and visionOS.
    fileprivate static func keychainKey() throws -> SymmetricKey {
        let service = "church.delegate.sdk"
        let account = "queue-key"

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data {
            return SymmetricKey(data: data)
        }
        if status != errSecItemNotFound {
            throw QueuePersistenceError.keychainFailure(status: status)
        }

        // Generate + store a new 256-bit key.
        let newKey = SymmetricKey(size: .bits256)
        let keyData = newKey.withUnsafeBytes { Data($0) }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: keyData,
        ]
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw QueuePersistenceError.keychainFailure(status: addStatus)
        }
        return newKey
    }
    #endif
}

public enum QueuePersistenceError: Error, Sendable {
    case encryptFailed
    case decryptFailed
    case keychainFailure(status: OSStatus)
}

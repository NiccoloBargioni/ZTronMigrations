import Foundation

/// Where generated migrations are stored: the boundary between the writer and the file system.
///
/// `DirectoryFiles` writes into one directory per app and `MemoryFiles` keeps everything in memory,
/// for tests and dry runs.
public protocol MigrationFiles: Sendable {
    /// Creates or replaces a file.
    ///
    /// - Parameters:
    ///   - contents: The Swift source to store.
    ///   - name: The file's name, for example `0002_gallery_rating.swift`.
    ///   - app: The label of the app the file belongs to.
    /// - Throws: When the file cannot be written, or the app has no place to write to.
    func write(_ contents: String, to name: String, app: String) throws

    /// Deletes a file. Deleting a file that does not exist is not an error.
    ///
    /// - Parameters:
    ///   - name: The file's name.
    ///   - app: The label of the app the file belongs to.
    /// - Throws: When the file exists and cannot be deleted.
    func remove(_ name: String, app: String) throws

    /// The contents of a file, or `nil` when it does not exist.
    ///
    /// - Parameters:
    ///   - name: The file's name.
    ///   - app: The label of the app the file belongs to.
    func read(_ name: String, app: String) -> String?

    /// How the file is shown in messages: its path, for a file on disk.
    ///
    /// - Parameters:
    ///   - name: The file's name.
    ///   - app: The label of the app the file belongs to.
    func location(of name: String, app: String) -> String
}

/// Files in one directory per app, as given to `MigrationAuthor.writing(_:to:extending:)`.
public struct DirectoryFiles: MigrationFiles {
    private let directories: [String: URL]

    /// Creates a store.
    ///
    /// - Parameter directories: App label to the directory its migrations live in.
    public init(_ directories: [String: URL]) {
        self.directories = directories
    }

    private func url(_ name: String, _ app: String) throws -> URL {
        guard let directory = directories[app] else {
            throw MigrationFilesError.noDirectory(app: app)
        }
        return directory.appendingPathComponent(name)
    }

    public func write(_ contents: String, to name: String, app: String) throws {
        let url = try url(name, app)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: url, options: .atomic)
    }

    public func remove(_ name: String, app: String) throws {
        let url = try url(name, app)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func read(_ name: String, app: String) -> String? {
        guard let url = try? url(name, app), let data = FileManager.default.contents(atPath: url.path) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func location(of name: String, app: String) -> String {
        (try? url(name, app).path) ?? "\(app)/\(name)"
    }
}

/// Files kept in memory, for tests and dry runs.
public final class MemoryFiles: MigrationFiles, @unchecked Sendable {
    private let lock = NSLock()
    private var storage = [String: String]()

    /// Creates an empty store.
    public init() {}

    public func write(_ contents: String, to name: String, app: String) {
        lock.lock()
        defer { lock.unlock() }
        storage["\(app)/\(name)"] = contents
    }

    public func remove(_ name: String, app: String) {
        lock.lock()
        defer { lock.unlock() }
        storage["\(app)/\(name)"] = nil
    }

    public func read(_ name: String, app: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage["\(app)/\(name)"]
    }

    public func location(of name: String, app: String) -> String {
        "\(app)/\(name)"
    }

    /// The stored files as `app/name`, sorted.
    public var names: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage.keys.sorted()
    }
}

/// What a file store reports when it cannot do what it was asked.
public enum MigrationFilesError: Error, Equatable, CustomStringConvertible, Sendable {
    /// No directory was given for the app with `MigrationAuthor.writing(_:to:extending:)`.
    case noDirectory(app: String)

    public var description: String {
        switch self {
        case .noDirectory(let app):
            return "No directory to write the migrations of app '\(app)' to. Name one with writing(_:to:extending:)."
        }
    }
}

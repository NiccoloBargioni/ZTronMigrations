import Foundation
import ZTronMigrations
import class SQLite.Connection

/// The boundary between the interface and whoever owns the database connection.
///
/// A SQLite.swift `Connection` is not `Sendable`: it belongs to one thread or queue. The interface
/// never holds it. It asks the owner to run a piece of work with it and waits for the result.
/// Conform the type that manages your connection, or use `DatabaseFile`.
public protocol MigrationDatabase: Sendable {
    /// Runs `body` with the connection, on the thread or queue that owns it.
    ///
    /// - Parameter body: The work. It must not let the connection escape, so what it returns has to be
    ///   `Sendable`: discard the `Statement` of `Connection.run` with `_ =`.
    /// - Returns: What `body` returns.
    /// - Throws: What `body` throws, or the error of opening the connection.
    func withConnection<T: Sendable>(_ body: @escaping @Sendable (Connection) throws -> T) async throws -> T
}

/// A database opened on first use and confined to a queue of its own: the simplest `MigrationDatabase`.
///
///     let database = DatabaseFile(path)
///     MigrationGate(ZTronSchema.migrator, on: database) { RootView() }
///
/// The same value serves the app afterwards: `try await database.withConnection { db in ... }`.
public final class DatabaseFile: MigrationDatabase, @unchecked Sendable {
    private let queue = DispatchQueue(label: "ZTronMigrationsUI.DatabaseFile")
    private let open: @Sendable () throws -> Connection

    /// Touched on `queue` only.
    private var connection: Connection?

    /// A database file.
    ///
    /// - Parameter path: The path of the file. It is created if it does not exist.
    public convenience init(_ path: String) {
        self.init(opening: { try Connection(path) })
    }

    /// A database that is opened by the client, for example to set pragmas or a key first.
    ///
    /// - Parameter open: Opens the connection. Called once, on the database's queue, at first use.
    public init(opening open: @escaping @Sendable () throws -> Connection) {
        self.open = open
    }

    public func withConnection<T: Sendable>(_ body: @escaping @Sendable (Connection) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try body(self.opened()) })
            }
        }
    }

    private func opened() throws -> Connection {
        if let connection {
            return connection
        }
        let opened = try open()
        connection = opened
        return opened
    }
}

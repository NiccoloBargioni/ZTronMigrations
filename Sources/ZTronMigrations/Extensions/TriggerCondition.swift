import SQLite

/// A condition for the `WHEN` clause of a typed trigger: what the fork's `createTrigger` takes as
/// `when:`.
///
/// These conform:
///
/// - `SQLite.Expression<Bool>` and `SQLite.Expression<Bool?>`, such as `NEW[name] == ""` or
///   `NEW[rating] > 3.0`;
/// - `Select<Bool>`, such as the `exists` of a query;
/// - an optional of any of them, whose `nil` means no `WHEN` clause.
///
///     .createTrigger("forbid_empty_name", on: galleries, .before, .insert, when: NEW[name] == "") {
///         raise(.abort, "a gallery needs a name")
///     }
///
/// They are the types of the fork's three `when:` overloads. One protocol takes the place of the three
/// types so that a chain of typed calls type-checks in linear time: with one overload per type, each
/// link of a chain multiplies the overloads the compiler tries.
public protocol TriggerCondition {
    /// The condition as the fork's `when: Expression<Bool?>` takes it, or `nil` for no `WHEN` clause.
    var whenCondition: SQLite.Expression<Bool?>? { get }
}

/// The datatypes of an expression that is a trigger condition: `Bool` and `Bool?`.
///
/// A type conforms to a protocol once, so `SQLite.Expression<Bool>` and `SQLite.Expression<Bool?>` share
/// one conformance to `TriggerCondition`, conditional on their datatype.
public protocol TriggerBoolean {}

extension Bool: TriggerBoolean {}

extension Optional: TriggerBoolean where Wrapped == Bool {}

extension SQLite.Expression: TriggerCondition where Datatype: TriggerBoolean {
    /// The expression with its template and its values, as an `Expression<Bool?>`.
    public var whenCondition: SQLite.Expression<Bool?>? {
        SQLite.Expression<Bool?>(self)
    }
}

extension Select: TriggerCondition where T == Bool {
    /// The select's `condition`, as the fork's `when: Select<Bool>` takes it: an `exists` is
    /// `EXISTS (...)`, and any other select a subquery.
    public var whenCondition: SQLite.Expression<Bool?>? {
        SQLite.Expression<Bool?>(condition)
    }
}

extension Optional: TriggerCondition where Wrapped: TriggerCondition {
    /// The condition of the value, or `nil`, which means no `WHEN` clause.
    public var whenCondition: SQLite.Expression<Bool?>? {
        self?.whenCondition
    }
}

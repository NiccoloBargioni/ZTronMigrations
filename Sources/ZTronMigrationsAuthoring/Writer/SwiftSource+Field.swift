import SQLite
import ZTronMigrations

extension SwiftSource {
    // Django: django.db.migrations.serializer.DeconstructibleSerializer, for fields
    /// A field as the chain that declares it: `Field(String.self).null()`, `.char(30).default("x")`.
    ///
    /// The chain starts with what the field was created as and continues with one modifier for each
    /// property that differs from what that constructor sets.
    package static func field(_ field: Field) throws -> String {
        var source = try constructor(field)
        let base = baseline(field)
        // No constructor allows NULL or blank values, so these two only ever switch on.
        source += field.null ? ".null()" : ""
        source += field.blank ? ".blank()" : ""
        source += try defaults(field)
        if field.primaryKey != base.primaryKey {
            source += field.primaryKey ? ".primaryKey()" : ".primaryKey(false)"
        }
        if field.unique != base.unique {
            source += field.unique ? ".unique()" : ".unique(false)"
        }
        if field.dbIndex != base.dbIndex {
            source += field.dbIndex ? ".indexed()" : ".indexed(false)"
        }
        source += field.dbColumn.map { ".column(\(string($0)))" } ?? ""
        source += field.dbCollation.map { ".collate(\(string($0)))" } ?? ""
        source += field.dbComment.map { ".comment(\(string($0)))" } ?? ""
        source += relation(field, base)
        return source
    }

    /// The expression that creates the field before any modifier.
    private static func constructor(_ field: Field) throws -> String {
        if let name = factoryName(field.kind) {
            return ".\(name)()"
        }
        switch field.kind {
        case .value(let type):
            return "Field(\(type).self)"
        case .sql(let datatype):
            return "Field(sql: \(string(datatype)))"
        case .char(let length):
            return ".char(\(length.map { String($0) } ?? ""))"
        case .slug(let length):
            return length == 50 ? ".slug()" : ".slug(\(length))"
        case .foreignKey, .oneToOne:
            let name = field.kind == .foreignKey ? "foreignKey" : "oneToOne"
            let target = field.relation.map { relation in
                string(relation.to) + (relation.toField.map { ", \(string($0))" } ?? "")
            } ?? "\"\""
            return ".\(name)(\(target))"
        case .generated(let output):
            guard let generated = field.generated else {
                throw MigrationError.invalid("Cannot serialize: a generated field without an expression")
            }
            let outputField = try self.field(Field(kind: output, datatype: field.datatype))
            return ".generated(\(try expression(generated.expression, as: "Void")), as: \(outputField)" +
                (generated.stored ? ", stored: true)" : ")")
        default:
            throw MigrationError.invalid("Cannot serialize: a composite primary key is declared on its model")
        }
    }

    /// The factories that take no arguments, by the kind they produce.
    private static let factories: [Field.Kind: (name: String, make: @Sendable () -> Field)] = [
        .auto: ("auto", { .auto() }),
        .bigAuto: ("bigAuto", { .bigAuto() }),
        .smallAuto: ("smallAuto", { .smallAuto() }),
        .integer: ("integer", { .integer() }),
        .bigInteger: ("bigInteger", { .bigInteger() }),
        .smallInteger: ("smallInteger", { .smallInteger() }),
        .positiveInteger: ("positiveInteger", { .positiveInteger() }),
        .positiveBigInteger: ("positiveBigInteger", { .positiveBigInteger() }),
        .positiveSmallInteger: ("positiveSmallInteger", { .positiveSmallInteger() }),
        .boolean: ("boolean", { .boolean() }),
        .text: ("text", { .text() }),
        .json: ("json", { .json() }),
        .float: ("float", { .float() }),
        .decimal: ("decimal", { .decimal() }),
        .date: ("date", { .date() }),
        .dateTime: ("dateTime", { .dateTime() }),
        .time: ("time", { .time() }),
        .duration: ("duration", { .duration() }),
        .binary: ("binary", { .binary() }),
        .uuid: ("uuid", { .uuid() })
    ]

    /// The name of the factory that takes no arguments, for the kinds that have one.
    private static func factoryName(_ kind: Field.Kind) -> String? {
        factories[kind]?.name
    }

    /// The field as its constructor leaves it, to tell which modifiers were applied.
    package static func baseline(_ field: Field) -> Field {
        if let factory = factories[field.kind] {
            return factory.make()
        }
        switch field.kind {
        case .char(let length):
            return .char(length)
        case .slug(let length):
            return .slug(length)
        case .foreignKey:
            return .foreignKey(field.relation?.to ?? "", field.relation?.toField)
        case .oneToOne:
            return .oneToOne(field.relation?.to ?? "", field.relation?.toField)
        default:
            return Field(kind: field.kind, datatype: field.datatype)
        }
    }

    private static func defaults(_ field: Field) throws -> String {
        var source = ""
        switch field.defaultValue {
        case .notProvided, .value(nil):
            break
        case .value(let value):
            source += ".default(\(try binding(value)))"
        case .callable(let reference, _):
            source += ".default(\(string(reference)), \(reference))"
        }
        switch field.dbDefault {
        case nil:
            break
        case .literal(nil)?:
            source += ".dbDefault(expression: SQLite.Expression<Void>(literal: \"NULL\"))"
        case .literal(let value)?:
            source += ".dbDefault(\(try binding(value)))"
        case .expression(let fragment)?:
            source += ".dbDefault(expression: \(try expression(fragment, as: "Void")))"
        }
        return source
    }

    private static func relation(_ field: Field, _ base: Field) -> String {
        guard let relation = field.relation else {
            return ""
        }
        var source = ""
        if base.relation == nil {
            source += ".references(\(string(relation.to))" + (relation.toField.map { ", \(string($0))" } ?? "") + ")"
        }
        let expected = base.relation ?? FieldRelation(to: relation.to)
        source += relation.onDelete.map { ".onDelete(\(action($0)))" } ?? ""
        source += relation.onUpdate.map { ".onUpdate(\(action($0)))" } ?? ""
        if relation.deferrable != expected.deferrable {
            source += ".deferrable(\(deferrable(relation.deferrable)))"
        }
        if !relation.dbConstraint {
            source += ".unconstrained()"
        }
        return source
    }
}

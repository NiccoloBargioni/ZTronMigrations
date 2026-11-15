import SQLite
import ZTronMigrations

extension SwiftSource {
    // Django: django.db.migrations.writer.OperationWriter, for the arguments of CreateModel
    /// A model as the chain that declares it, one call per line.
    ///
    /// - Parameters:
    ///   - model: The model.
    ///   - indent: The indentation of the first line; continuation lines get four spaces more.
    package static func model(_ model: Model, indent: String = "") throws -> String {
        var calls = [String]()
        for (name, field) in model.fields.pairs {
            if let members = field.compositeFields {
                calls.append(".primaryKey(\(strings(members)))")
            } else {
                calls.append(".field(\(string(name)), \(try self.field(field)))")
            }
        }
        calls += model.dbTable.map { [".table(\(string($0)))"] } ?? []
        calls += try model.indexes.map { ".index(\(try index($0)))" }
        calls += try model.constraints.map { constraint in
            let source = try self.constraint(constraint)
            return hasModelShorthand(constraint) ? source : ".constraint(\(source))"
        }
        calls += model.uniqueTogether.map { ".uniqueTogether(\(strings($0)))" }
        calls += model.indexTogether.map { ".indexTogether(\(strings($0)))" }
        calls += model.orderWithRespectTo.map { [".orderWithRespectTo(\(string($0)))"] } ?? []
        calls += model.dbTableComment.map { [".comment(\(string($0)))"] } ?? []
        calls += model.managed ? [] : [".unmanaged()"]
        calls += model.swappable.map { [".swappable(\(string($0)))"] } ?? []
        calls += model.isWithoutRowid ? [".withoutRowid()"] : []
        calls += model.isStrict ? [".strict()"] : []
        calls += model.bases.isEmpty ? [] : [".inheriting(\(strings(model.bases)))"]
        calls += model.extras.keys.sorted().compactMap { key in
            model.extras[key].map { ".option(\(string(key)), \(option($0)))" }
        }
        return ([indent + "Model(\(string(model.name)))"] + calls.map { indent + "    " + $0 }).joined(separator: "\n")
    }
}

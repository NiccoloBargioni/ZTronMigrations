import XCTest
import SQLite
@testable import ZTronMigrations

class FieldTests: XCTestCase {
    func test_init_takesTheDeclaredTypeOfAValue() {
        XCTAssertEqual("TEXT", Field(String.self).datatype)
        XCTAssertEqual("INTEGER", Field(Int.self).datatype)
        XCTAssertEqual("REAL", Field(Double.self).datatype)
        XCTAssertEqual("BLOB", Field(Blob.self).datatype)
        XCTAssertEqual(.value("String"), Field(String.self).kind)
        XCTAssertTrue(Field(String.self).emptyStringsAllowed)
        XCTAssertTrue(Field(Blob.self).emptyStringsAllowed)
        XCTAssertFalse(Field(Int.self).emptyStringsAllowed)
    }

    func test_init_takesADeclaredTypeAsSQL() {
        let field = Field(sql: "varchar(30)")
        XCTAssertEqual("varchar(30)", field.datatype)
        XCTAssertEqual(.sql("varchar(30)"), field.kind)
        XCTAssertTrue(field.emptyStringsAllowed)
        XCTAssertFalse(Field(sql: "integer").emptyStringsAllowed)
        XCTAssertTrue(Field(sql: "").emptyStringsAllowed)
    }

    func test_factories_reproduceDjangosColumnTypes() {
        let expected: [(Field, String, Field.Kind)] = [
            (.integer(), "integer", .integer), (.bigInteger(), "bigint", .bigInteger),
            (.smallInteger(), "smallint", .smallInteger), (.boolean(), "bool", .boolean),
            (.float(), "real", .float), (.decimal(), "decimal", .decimal),
            (.char(30), "varchar(30)", .char(30)), (.char(), "varchar", .char(nil)),
            (.slug(), "varchar(50)", .slug(50)), (.text(), "text", .text), (.json(), "text", .json),
            (.binary(), "BLOB", .binary), (.uuid(), "char(32)", .uuid), (.date(), "date", .date),
            (.dateTime(), "datetime", .dateTime), (.time(), "time", .time), (.duration(), "bigint", .duration),
            (.positiveInteger(), "integer unsigned", .positiveInteger),
            (.positiveBigInteger(), "bigint unsigned", .positiveBigInteger),
            (.positiveSmallInteger(), "smallint unsigned", .positiveSmallInteger)
        ]
        for (field, datatype, kind) in expected {
            XCTAssertEqual(datatype, field.datatype)
            XCTAssertEqual(kind, field.kind)
        }
    }

    func test_factories_setDjangosFlags() {
        for (field, related) in [(Field.auto(), "integer"), (.bigAuto(), "bigint"), (.smallAuto(), "smallint")] {
            XCTAssertEqual("integer", field.datatype)
            XCTAssertTrue(field.primaryKey)
            XCTAssertTrue(field.autoIncrement)
            XCTAssertEqual(related, field.relatedDatatype)
        }
        XCTAssertEqual(.nonNegative, Field.positiveInteger().dataTypeCheck)
        XCTAssertEqual("integer", Field.positiveInteger().relatedDatatype)
        XCTAssertEqual("bigint", Field.positiveBigInteger().relatedDatatype)
        XCTAssertEqual("smallint", Field.positiveSmallInteger().relatedDatatype)
        XCTAssertEqual(.jsonValid, Field.json().dataTypeCheck)
        XCTAssertTrue(Field.slug().dbIndex)
        XCTAssertTrue(Field.char(10).emptyStringsAllowed)
        XCTAssertTrue(Field.text().emptyStringsAllowed)
        XCTAssertFalse(Field.json().emptyStringsAllowed)
        XCTAssertTrue(Field.binary().emptyStringsAllowed)
    }

    func test_modifiers_returnCopies() {
        let base = Field(String.self)
        let field = base.null().blank().unique().indexed().primaryKey().column("c").collate("NOCASE").comment("x")
        XCTAssertFalse(base.null)
        XCTAssertTrue(field.null)
        XCTAssertTrue(field.blank)
        XCTAssertTrue(field.unique)
        XCTAssertTrue(field.dbIndex)
        XCTAssertTrue(field.primaryKey)
        XCTAssertEqual("c", field.dbColumn)
        XCTAssertEqual("NOCASE", field.dbCollation)
        XCTAssertEqual("x", field.dbComment)
        let undone = field.null(false).blank(false).unique(false).indexed(false).primaryKey(false)
        XCTAssertFalse(undone.null || undone.blank || undone.unique || undone.dbIndex || undone.primaryKey)
    }

    func test_column_defaultsToTheFieldName() {
        XCTAssertEqual("position", Field(Int.self).column(named: "position"))
        XCTAssertEqual("pos", Field(Int.self).column("pos").column(named: "position"))
    }

    func test_default_storesTheDatatypeValue() {
        XCTAssertFalse(Field(Int.self).hasDefault)
        XCTAssertEqual(.value(Int64(3)), Field(Int.self).default(3).defaultValue)
        XCTAssertEqual(.value(Int64(1)), Field(Bool.self).default(true).defaultValue)
        XCTAssertTrue(Field(String.self).default("x").hasDefault)
        XCTAssertNotEqual(Field(Int.self).default(3), Field(Int.self).default(4))
        XCTAssertNotEqual(Field(Int.self).default(3), Field(Int.self))
    }

    func test_default_comparesCallablesByReference() {
        let first = Field(Int.self).default("Defaults.one") { 1 }
        let second = Field(Int.self).default("Defaults.one") { 2 }
        let third = Field(Int.self).default("Defaults.two") { 1 }
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, third)
        XCTAssertNotEqual(first, Field(Int.self).default(1))
        guard case .callable(let reference, let body) = first.defaultValue else { return XCTFail("not callable") }
        XCTAssertEqual("Defaults.one", reference)
        XCTAssertEqual("1", quoteValue(body()))
    }

    func test_dbDefault_distinguishesLiteralsFromExpressions() {
        let literal = Field(Int.self).dbDefault(7)
        let expression = Field(String.self).dbDefault(expression: SQLite.Expression<Void>(literal: "CURRENT_TIMESTAMP"))
        XCTAssertEqual(.literal(Int64(7)), literal.dbDefault)
        XCTAssertEqual("7", literal.dbDefault?.fragment.sql)
        XCTAssertEqual("CURRENT_TIMESTAMP", expression.dbDefault?.fragment.sql)
        XCTAssertNotEqual(literal.dbDefault, expression.dbDefault)
        XCTAssertNotEqual(literal.dbDefault, Field(Int.self).dbDefault(8).dbDefault)
        XCTAssertEqual(expression.dbDefault,
                       .expression(SQLFragment(SQLite.Expression<Void>(literal: "CURRENT_TIMESTAMP"))))
    }

    func test_foreignKey_isIndexedAndDeferredLikeDjango() {
        let field = Field.foreignKey("ztron.Tool")
        XCTAssertNil(field.datatype)
        XCTAssertTrue(field.isRelation)
        XCTAssertTrue(field.dbIndex)
        XCTAssertFalse(field.unique)
        XCTAssertEqual("ztron.Tool", field.relation?.to)
        XCTAssertNil(field.relation?.toField)
        XCTAssertEqual(.initiallyDeferred, field.relation?.deferrable)
        XCTAssertEqual(true, field.relation?.dbConstraint)
        XCTAssertNil(field.relation?.onDelete)
    }

    func test_foreignKey_chainsItsClauses() {
        let field = Field.foreignKey("Tool", "name").onDelete(.cascade).onUpdate(.setNull).deferrable(nil).unconstrained()
        XCTAssertEqual("name", field.relation?.toField)
        XCTAssertEqual(.cascade, field.relation?.onDelete)
        XCTAssertEqual(.setNull, field.relation?.onUpdate)
        XCTAssertNil(field.relation?.deferrable)
        XCTAssertEqual(false, field.relation?.dbConstraint)
    }

    func test_oneToOne_isUnique() {
        let field = Field.oneToOne("self")
        XCTAssertTrue(field.unique)
        XCTAssertEqual(true, field.relation?.oneToOne)
        XCTAssertEqual(.oneToOne, field.kind)
    }

    func test_references_keepsTheDeclaredType() {
        let field = Field(String.self).references("Tool", "name")
        XCTAssertEqual("TEXT", field.datatype)
        XCTAssertFalse(field.dbIndex)
        XCTAssertEqual("Tool", field.relation?.to)
        XCTAssertEqual("ztron.Map", field.references("ztron.Map").relation?.to)
        XCTAssertNil(field.references("ztron.Map").relation?.toField)
    }

    func test_relationModifiers_areKeptForReferencesWhateverTheOrder() {
        let after = Field(Int.self).references("Tool").onDelete(.cascade).onUpdate(.cascade).deferrable(nil).unconstrained()
        let before = Field(Int.self).onDelete(.cascade).onUpdate(.cascade).deferrable(nil).unconstrained().references("Tool")
        XCTAssertEqual(after, before)
        XCTAssertFalse(Field(Int.self).isRelation)
    }

    func test_relationModifiers_withoutReferencesAreReported() {
        XCTAssertNoThrow(try Field(Int.self).requireReferences("tool", model: "Gallery"))
        XCTAssertNoThrow(try Field(Int.self).references("Tool").onDelete(.cascade).requireReferences("tool", model: "Gallery"))
        XCTAssertThrowsError(try Field(Int.self).onDelete(.cascade).requireReferences("tool", model: "Gallery")) { error in
            XCTAssertEqual(
                MigrationError.badMigration(
                    "The field 'tool' of model Gallery has foreign key clauses (onDelete, onUpdate, deferrable or " +
                        "unconstrained) but no references(_:_:)."
                ),
                error as? MigrationError
            )
        }
    }

    func test_generated_takesTheTypeOfItsOutputField() {
        let name = SQLite.Expression<String>("name")
        let field = Field.generated(name.uppercaseString, as: .char(30), stored: true)
        XCTAssertEqual("varchar(30)", field.datatype)
        XCTAssertEqual(.generated(.char(30)), field.kind)
        XCTAssertEqual("upper(\"name\")", field.generated?.expression.sql)
        XCTAssertEqual(true, field.generated?.stored)
        XCTAssertTrue(field.emptyStringsAllowed)
        XCTAssertEqual(false, Field.generated(name.length, as: .integer()).generated?.stored)
    }

    func test_compositePrimaryKey_isNotAColumn() {
        let field = Field.compositePrimaryKey(["a", "b"])
        XCTAssertTrue(field.primaryKey)
        XCTAssertFalse(field.isConcrete)
        XCTAssertEqual(["a", "b"], field.compositeFields)
        XCTAssertTrue(Field(Int.self).isConcrete)
    }

    func test_orderWithRespectTo_defaultsToZero() {
        XCTAssertEqual(.value(Int64(0)), Field.orderWithRespectTo().defaultValue)
        XCTAssertEqual("integer", Field.orderWithRespectTo().datatype)
    }
}

class FieldListTests: XCTestCase {
    func test_list_keepsInsertionOrder() {
        var list = FieldList([("b", .integer()), ("a", .text())])
        XCTAssertEqual(["b", "a"], list.names)
        XCTAssertEqual(2, list.count)
        XCTAssertFalse(list.isEmpty)
        XCTAssertTrue(FieldList().isEmpty)
        list["c"] = .boolean()
        list["b"] = .bigInteger()
        XCTAssertEqual(["b", "a", "c"], list.map(\.name))
        XCTAssertEqual(.bigInteger(), list["b"])
        XCTAssertTrue(list.contains("a"))
        XCTAssertFalse(list.contains("z"))
    }

    func test_list_removesByAssignmentOrByName() {
        var list = FieldList([("a", .integer()), ("b", .text()), ("c", .boolean())])
        list["b"] = nil
        list["missing"] = nil
        XCTAssertEqual(["a", "c"], list.names)
        XCTAssertEqual(.integer(), list.remove("a"))
        XCTAssertNil(list.remove("a"))
        XCTAssertEqual(["c"], list.names)
    }

    func test_list_equalityDependsOnOrder() {
        XCTAssertEqual(FieldList([("a", .integer()), ("b", .text())]), FieldList([("a", .integer()), ("b", .text())]))
        XCTAssertNotEqual(FieldList([("a", .integer()), ("b", .text())]), FieldList([("b", .text()), ("a", .integer())]))
        XCTAssertNotEqual(FieldList([("a", .integer())]), FieldList([("a", .text())]))
    }
}

class SQLFragmentTests: XCTestCase {
    func test_fragment_capturesTemplateAndBindings() {
        let position = SQLite.Expression<Int>("position")
        let fragment = SQLFragment(position >= 0)
        XCTAssertEqual("(\"position\" >= ?)", fragment.template)
        XCTAssertEqual("(\"position\" >= 0)", fragment.sql)
        XCTAssertEqual("(\"position\" >= 0)", fragment.description)
        XCTAssertEqual("(\"position\" >= ?)", fragment.expression.template)
        XCTAssertTrue(fragment.isValid)
    }

    func test_fragment_comparesByRenderedSQL() {
        XCTAssertEqual(SQLFragment(sql: "a = ?", [1]), SQLFragment(sql: "a = 1"))
        XCTAssertNotEqual(SQLFragment(sql: "a = ?", [1]), SQLFragment(sql: "a = ?", [2]))
        XCTAssertEqual(1, Set([SQLFragment(sql: "a = ?", ["x"]), SQLFragment(sql: "a = 'x'")]).count)
    }

    func test_fragment_isInvalidWhenPlaceholdersAndBindingsDiffer() {
        struct Strange: Binding {}
        XCTAssertFalse(SQLFragment(sql: "a = ? AND b = ?", [1]).isValid)
        XCTAssertFalse(SQLFragment(sql: "a = 1", [1]).isValid)
        XCTAssertFalse(SQLFragment(sql: "a = ?", [Strange()]).isValid)
        XCTAssertEqual("a = 1 AND b = ?", SQLFragment(sql: "a = ? AND b = ?", [1]).sql)
        XCTAssertEqual("a = ?", SQLFragment(sql: "a = ?", [Strange()]).sql)
    }

    func test_sameLiteral_comparesRenderedValues() {
        XCTAssertTrue(sameLiteral(1, Int64(1)))
        XCTAssertTrue(sameLiteral(nil, nil))
        XCTAssertFalse(sameLiteral(1, "1"))
        XCTAssertFalse(sameLiteral(nil, 0))
    }
}

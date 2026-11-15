import XCTest
import SQLite
@testable import ZTronMigrations

class IntrospectionTests: MigrationTestCase {
    private var introspection: Introspection {
        Introspection(db)
    }

    private func constraint(_ table: String, _ name: String) throws -> Introspection.ConstraintInfo {
        try XCTUnwrap(introspection.constraints(table: table).first { $0.name == name }, "no constraint \(name)")
    }

    // MARK: - Tables and columns

    func test_tableNames_listsTablesSortedWithoutSQLitesOwn() throws {
        try db.execute("""
            CREATE TABLE "b" (id INTEGER PRIMARY KEY AUTOINCREMENT);
            CREATE TABLE "A" (id INTEGER);
            CREATE VIEW "v" AS SELECT id FROM "A";
            INSERT INTO "b" DEFAULT VALUES;
            """)
        XCTAssertEqual(["A", "b"], try introspection.tableNames())
        XCTAssertEqual(["A", "b", "v"], try introspection.tableNames(includeViews: true))
        XCTAssertTrue(try introspection.hasTable("a"))
        XCTAssertTrue(try introspection.hasTable("B"))
        XCTAssertFalse(try introspection.hasTable("v"))
        XCTAssertFalse(try introspection.hasTable("sqlite_sequence"))
    }

    func test_columnNames_includesGeneratedColumns() throws {
        try db.execute("""
            CREATE TABLE t (a INTEGER, b TEXT GENERATED ALWAYS AS (a) VIRTUAL, c TEXT GENERATED ALWAYS AS (a) STORED)
            """)
        XCTAssertEqual(["a", "b", "c"], try introspection.columnNames(table: "t"))
        XCTAssertEqual(["a", "b", "c"], try introspection.columnNames(table: "T"))
        assertThrows("Table missing does not exist (empty pragma).", try introspection.columnNames(table: "missing"))
        // The hidden columns of a virtual table are not columns of the model.
        XCTAssertEqual(["cid", "name", "type", "notnull", "dflt_value", "pk"],
                       try introspection.columnNames(table: "pragma_table_info"))
    }

    func test_primaryKeyColumns_areInTableOrder() throws {
        try db.execute("""
            CREATE TABLE composite (a TEXT, b TEXT, c TEXT, PRIMARY KEY (c, a));
            CREATE TABLE single (id INTEGER PRIMARY KEY, x);
            CREATE TABLE keyless (x);
            """)
        XCTAssertEqual(["a", "c"], try introspection.primaryKeyColumns(table: "composite"))
        XCTAssertEqual(["id"], try introspection.primaryKeyColumns(table: "single"))
        XCTAssertEqual([], try introspection.primaryKeyColumns(table: "keyless"))
    }

    func test_foreignKeys_listEveryColumnPair() throws {
        try db.execute("""
            CREATE TABLE parent (a TEXT, b TEXT, PRIMARY KEY (a, b));
            CREATE TABLE child (x TEXT, y TEXT, z INTEGER REFERENCES other, FOREIGN KEY (x, y) REFERENCES parent (a, b));
            """)
        let keys = try introspection.foreignKeys(table: "child")
        XCTAssertEqual(["x -> parent.a", "y -> parent.b", "z -> other.nil"],
                       keys.map { "\($0.from) -> \($0.table).\($0.to ?? "nil")" }.sorted())
        XCTAssertEqual(2, Set(keys.map { $0.id }).count)
        XCTAssertEqual(["child", "parent"], try introspection.tableDefinitions().map { $0.name })
        XCTAssertTrue(try introspection.tableDefinitions()[0].sql.hasPrefix("CREATE TABLE child"))
    }

    func test_rowHelpers_readWhatIsNotThereAsEmpty() {
        XCTAssertEqual("a", Introspection.text("a"))
        XCTAssertEqual("", Introspection.text(nil))
        XCTAssertEqual("", Introspection.text(Int64(1)))
        XCTAssertEqual(7, Introspection.integer(Int64(7)))
        XCTAssertEqual(0, Introspection.integer(nil))
    }

    // MARK: - Triggers and views

    func test_triggersAndViews_areListedInCreationOrder() throws {
        try db.execute("""
            CREATE TABLE t (a);
            CREATE VIEW second AS SELECT a FROM t;
            CREATE TRIGGER first AFTER INSERT ON t BEGIN SELECT 1; END;
            CREATE INDEX t_a ON t (a);
            """)
        let objects = try introspection.triggersAndViews()
        XCTAssertEqual(["view second", "trigger first"], objects.map(\.label))
        XCTAssertEqual(["second", "t"], objects.map(\.table))
        XCTAssertEqual("CREATE TRIGGER first AFTER INSERT ON t BEGIN SELECT 1; END", objects[1].sql)
        XCTAssertTrue(try introspection.objectExists(type: "trigger", name: "FIRST"))
        XCTAssertTrue(try introspection.objectExists(type: "view", name: "second"))
        XCTAssertTrue(try introspection.objectExists(type: "index", name: "t_a"))
        XCTAssertFalse(try introspection.objectExists(type: "view", name: "first"))
        XCTAssertFalse(try introspection.objectExists(type: "table", name: "missing"))
    }

    // MARK: - Constraints

    // Django: the dictionaries of DatabaseIntrospection.get_constraints
    func test_constraints_describeEveryKindOfConstraint() throws {
        try db.execute("""
            CREATE TABLE "parent" ("id" integer PRIMARY KEY);
            CREATE TABLE "t" (
                "id" integer PRIMARY KEY AUTOINCREMENT NOT NULL,
                "slug" varchar(50) NOT NULL UNIQUE,
                "height" integer unsigned CHECK ("height" >= 0),
                "parent" integer REFERENCES "parent" ("id"),
                "a" text, "b" text,
                CONSTRAINT "a_b_uniq" UNIQUE ("a", "b"),
                CONSTRAINT "a_check" CHECK ("a" <> 'x' AND "b" <> 'y')
            );
            CREATE INDEX "t_a_idx" ON "t" ("a", "b" DESC);
            CREATE UNIQUE INDEX "t_lower_uniq" ON "t" (lower("a"));
            """)
        let constraints = try introspection.constraints(table: "t")
        XCTAssertEqual(["__unnamed_constraint_1__", "__unnamed_constraint_2__", "a_b_uniq", "a_check", "t_lower_uniq",
                        "t_a_idx", "__primary__", "fk_0"], constraints.map(\.name))
        let slug = try constraint("t", "__unnamed_constraint_1__")
        XCTAssertEqual(["slug"], slug.columns)
        XCTAssertTrue(slug.unique && !slug.index && !slug.check && !slug.primaryKey && !slug.foreignKey)
        let height = try constraint("t", "__unnamed_constraint_2__")
        XCTAssertEqual(["height"], height.columns)
        XCTAssertTrue(height.check && !height.unique)
        XCTAssertEqual(["a", "b"], try constraint("t", "a_b_uniq").columns)
        XCTAssertTrue(try constraint("t", "a_b_uniq").unique)
        XCTAssertEqual(["a", "b"], try constraint("t", "a_check").columns)
        XCTAssertTrue(try constraint("t", "a_check").check)
        let index = try constraint("t", "t_a_idx")
        XCTAssertEqual(["a", "b"], index.columns)
        XCTAssertTrue(index.index && !index.unique)
        let expression = try constraint("t", "t_lower_uniq")
        XCTAssertEqual([nil], expression.columns)
        XCTAssertTrue(expression.index && expression.unique)
        let primary = try constraint("t", "__primary__")
        XCTAssertEqual(["id"], primary.columns)
        XCTAssertTrue(primary.primaryKey && !primary.unique)
        let foreign = try constraint("t", "fk_0")
        XCTAssertEqual(["parent"], foreign.columns)
        XCTAssertEqual("parent", foreign.referencedTable)
        XCTAssertEqual("id", foreign.referencedColumn)
        XCTAssertTrue(foreign.foreignKey)
    }

    func test_constraints_keepTheLastOfTwoThatShareAName() throws {
        try db.execute("""
            CREATE TABLE t (a TEXT, b TEXT, CONSTRAINT shared CHECK (a <> ''));
            CREATE INDEX shared ON t (b);
            """)
        let constraints = try introspection.constraints(table: "t")
        XCTAssertEqual(["shared"], constraints.map(\.name))
        XCTAssertEqual(["b"], constraints[0].columns)
        XCTAssertTrue(constraints[0].index)
    }

    func test_constraints_ofAViewOrAMissingTableAreEmpty() throws {
        try db.execute("CREATE TABLE t (a); CREATE VIEW v AS SELECT a FROM t")
        XCTAssertEqual([], try introspection.constraints(table: "v"))
        XCTAssertEqual([], try introspection.constraints(table: "missing"))
        XCTAssertEqual([], try introspection.constraints(table: "t"))
    }

    func test_constraints_keepOneForeignKeyPerColumn() throws {
        try db.execute("""
            CREATE TABLE p (a TEXT, b TEXT, PRIMARY KEY (a, b));
            CREATE TABLE q (id INTEGER PRIMARY KEY);
            CREATE TABLE c (x TEXT REFERENCES q (id), y TEXT, FOREIGN KEY (x, y) REFERENCES p (a, b));
            """)
        let keys = try introspection.constraints(table: "c").filter(\.foreignKey)
        XCTAssertEqual(["fk_0", "fk_1"], keys.map(\.name))
        XCTAssertEqual([["x"], ["y"]], keys.map(\.columns).sorted { ($0[0] ?? "") < ($1[0] ?? "") })
    }

    // Django: BaseDatabaseSchemaEditor._constraint_names
    func test_constraintNames_filtersByEveryCondition() throws {
        try db.execute("""
            CREATE TABLE "parent" ("id" integer PRIMARY KEY);
            CREATE TABLE "t" ("id" integer PRIMARY KEY, "a" text UNIQUE, "b" text REFERENCES "parent" ("id"),
                CONSTRAINT "b_check" CHECK ("b" <> ''));
            CREATE INDEX "t_a_idx" ON "t" ("a");
            CREATE UNIQUE INDEX "t_a_uniq" ON "t" ("a");
            """)
        XCTAssertEqual(["__unnamed_constraint_1__", "b_check", "t_a_uniq", "t_a_idx", "__primary__", "fk_0"],
                       try introspection.constraintNames(table: "t"))
        XCTAssertEqual(["__unnamed_constraint_1__", "t_a_uniq", "t_a_idx"],
                       try introspection.constraintNames(table: "t", columns: ["a"]))
        XCTAssertEqual(["__unnamed_constraint_1__", "t_a_uniq"],
                       try introspection.constraintNames(table: "t", columns: ["a"], unique: true))
        XCTAssertEqual(["t_a_idx"], try introspection.constraintNames(table: "t", unique: false, index: true))
        XCTAssertEqual(["t_a_uniq"], try introspection.constraintNames(table: "t", unique: true, index: true))
        XCTAssertEqual(["__primary__"], try introspection.constraintNames(table: "t", primaryKey: true))
        XCTAssertEqual(["fk_0"], try introspection.constraintNames(table: "t", foreignKey: true))
        XCTAssertEqual(["b_check"], try introspection.constraintNames(table: "t", check: true))
        XCTAssertEqual(["t_a_idx"], try introspection.constraintNames(table: "t", columns: ["a"],
                                                                     exclude: ["__unnamed_constraint_1__", "t_a_uniq"]))
        XCTAssertEqual([], try introspection.constraintNames(table: "t", columns: ["missing"]))
    }

    // MARK: - The CREATE TABLE parser

    // Django: DatabaseIntrospection._parse_table_constraints
    func test_parseTableConstraints_readsNamedAndUnnamedConstraints() {
        let sql = #"""
            CREATE TABLE t (
                id integer PRIMARY KEY, -- the key
                ref integer UNIQUE,
                "quoted ""name""" text CHECK ("quoted ""name""" <> ''),
                [bracketed] text, `ticked` text,
                CONSTRAINT named_check CHECK (ref > 0 AND [bracketed] <> `ticked`),
                CONSTRAINT "named unique" UNIQUE (ref, "quoted ""name"""),
                CONSTRAINT both UNIQUE ([bracketed]) /* odd, but parsed */
            )
            """#
        let columns: Set<String> = ["id", "ref", "quoted \"name\"", "bracketed", "ticked"]
        let constraints = Introspection.parseTableConstraints(sql, columns: columns)
        XCTAssertEqual(["__unnamed_constraint_1__", "__unnamed_constraint_2__", "named_check", "named unique", "both"],
                       constraints.map(\.name))
        XCTAssertEqual([["ref"], ["quoted \"name\""], ["ref", "bracketed", "ticked"], ["ref", "quoted \"name\""],
                        ["bracketed"]], constraints.map(\.columns))
        XCTAssertEqual([true, false, false, true, true], constraints.map(\.unique))
        XCTAssertEqual([false, true, true, false, false], constraints.map(\.check))
    }

    func test_parseTableConstraints_toleratesWhatItDoesNotUnderstand() {
        XCTAssertEqual([], Introspection.parseTableConstraints("CREATE TABLE t AS SELECT 1", columns: []))
        XCTAssertEqual([], Introspection.parseTableConstraints("CREATE TABLE t (a, b", columns: ["a", "b"]))
        XCTAssertEqual([], Introspection.parseTableConstraints("", columns: []))
        // A check that names no column of the table is not reported, and neither is an empty unique.
        XCTAssertEqual([], Introspection.parseTableConstraints("CREATE TABLE t (a CHECK (1 = 1), CONSTRAINT u UNIQUE ())",
                                                               columns: ["a"]))
        // As in Django, a table constraint without the CONSTRAINT keyword reads like a column called UNIQUE.
        XCTAssertEqual([["UNIQUE"]], Introspection.parseTableConstraints("CREATE TABLE t (a, b, UNIQUE (a, b))",
                                                                         columns: ["a", "b"]).map(\.columns))
        // A name used twice keeps its last definition.
        XCTAssertEqual([["b"]], Introspection.parseTableConstraints(
            "CREATE TABLE t (a, b, CONSTRAINT c UNIQUE (a), CONSTRAINT c UNIQUE (b))", columns: ["a", "b"]
        ).map(\.columns))
    }
}

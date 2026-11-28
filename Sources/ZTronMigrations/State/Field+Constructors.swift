import SQLite

extension Field {
    /// A column of any SQLite.swift value type, including the client's own.
    ///
    /// A field declared as `Field(String.self)` is read with `SQLite.Expression<String>`.
    ///
    /// - Parameter type: The value type. The column is declared as `V.declaredDatatype`.
    public init<V: Value>(_ type: V.Type) {
        self.init(kind: .value(Self.sourceName(of: type)), datatype: V.declaredDatatype)
        emptyStringsAllowed = ["TEXT", "BLOB"].contains(V.declaredDatatype.uppercased())
    }

    /// The name that names a type in a written migration: with the types it is nested in, without
    /// its module. `String(describing:)` gives `Rating` for `Catalog.Rating`, which names another
    /// type or none.
    ///
    /// A type the reflected name cannot name from another file, one declared in a function or
    /// `private`, keeps its bare name.
    static func sourceName<V>(of type: V.Type) -> String {
        let qualified = String(reflecting: type)
        guard !qualified.contains("("), let dot = qualified.firstIndex(of: ".") else {
            return String(describing: type)
        }
        return String(qualified[qualified.index(after: dot)...])
    }

    /// A column with a declared type given as SQL, for example `"varchar(30)"`.
    ///
    /// - Parameter datatype: The declared type. It is fixed text of the declaration, never a client value.
    public init(sql datatype: String) {
        self.init(kind: .sql(datatype), datatype: datatype)
        emptyStringsAllowed = declaresTextOrBlob(datatype)
    }

    // MARK: - Automatic keys

    /// `integer PRIMARY KEY AUTOINCREMENT`. Django: `AutoField`.
    public static func auto() -> Field {
        autoKey(.auto, related: "integer")
    }

    /// `integer PRIMARY KEY AUTOINCREMENT`; a foreign key to it is `bigint`. Django: `BigAutoField`.
    public static func bigAuto() -> Field {
        autoKey(.bigAuto, related: "bigint")
    }

    /// `integer PRIMARY KEY AUTOINCREMENT`; a foreign key to it is `smallint`. Django: `SmallAutoField`.
    public static func smallAuto() -> Field {
        autoKey(.smallAuto, related: "smallint")
    }

    private static func autoKey(_ kind: Kind, related: String) -> Field {
        Field(kind: kind, datatype: "integer").with {
            $0.primaryKey = true
            $0.autoIncrement = true
            $0.relatedDatatype = related
        }
    }

    // MARK: - Numbers

    /// `integer`. Django: `IntegerField`.
    public static func integer() -> Field {
        Field(kind: .integer, datatype: "integer")
    }

    /// `bigint`. Django: `BigIntegerField`.
    public static func bigInteger() -> Field {
        Field(kind: .bigInteger, datatype: "bigint")
    }

    /// `smallint`. Django: `SmallIntegerField`.
    public static func smallInteger() -> Field {
        Field(kind: .smallInteger, datatype: "smallint")
    }

    /// `integer unsigned` with `CHECK ("col" >= 0)`. Django: `PositiveIntegerField`.
    public static func positiveInteger() -> Field {
        positive(.positiveInteger, "integer unsigned", related: "integer")
    }

    /// `bigint unsigned` with `CHECK ("col" >= 0)`. Django: `PositiveBigIntegerField`.
    public static func positiveBigInteger() -> Field {
        positive(.positiveBigInteger, "bigint unsigned", related: "bigint")
    }

    /// `smallint unsigned` with `CHECK ("col" >= 0)`. Django: `PositiveSmallIntegerField`.
    public static func positiveSmallInteger() -> Field {
        positive(.positiveSmallInteger, "smallint unsigned", related: "smallint")
    }

    private static func positive(_ kind: Kind, _ datatype: String, related: String) -> Field {
        Field(kind: kind, datatype: datatype).with {
            $0.dataTypeCheck = .nonNegative
            $0.relatedDatatype = related
        }
    }

    /// `bool`. Django: `BooleanField`.
    public static func boolean() -> Field {
        Field(kind: .boolean, datatype: "bool")
    }

    /// `real`. Django: `FloatField`.
    public static func float() -> Field {
        Field(kind: .float, datatype: "real")
    }

    /// `decimal`. Django: `DecimalField`.
    public static func decimal() -> Field {
        Field(kind: .decimal, datatype: "decimal")
    }

    // MARK: - Text and data

    /// `varchar(n)`, or `varchar` without a length. Django: `CharField`.
    ///
    /// - Parameter maxLength: The declared length.
    public static func char(_ maxLength: Int? = nil) -> Field {
        Field(kind: .char(maxLength), datatype: maxLength.map { "varchar(\($0))" } ?? "varchar").with {
            $0.emptyStringsAllowed = true
        }
    }

    /// `varchar(n)`, indexed. Django: `SlugField`.
    ///
    /// - Parameter maxLength: The declared length.
    public static func slug(_ maxLength: Int = 50) -> Field {
        Field(kind: .slug(maxLength), datatype: "varchar(\(maxLength))").with {
            $0.emptyStringsAllowed = true
            $0.dbIndex = true
        }
    }

    /// `text`. Django: `TextField`.
    public static func text() -> Field {
        Field(kind: .text, datatype: "text").with { $0.emptyStringsAllowed = true }
    }

    /// `text` with `CHECK (JSON_VALID("col") OR "col" IS NULL)`. Django: `JSONField`.
    public static func json() -> Field {
        Field(kind: .json, datatype: "text").with { $0.dataTypeCheck = .jsonValid }
    }

    /// `BLOB`. Django: `BinaryField`.
    public static func binary() -> Field {
        Field(kind: .binary, datatype: "BLOB").with { $0.emptyStringsAllowed = true }
    }

    /// `char(32)`. Django: `UUIDField`.
    public static func uuid() -> Field {
        Field(kind: .uuid, datatype: "char(32)")
    }

    // MARK: - Dates and times

    /// `date`. Django: `DateField`.
    public static func date() -> Field {
        Field(kind: .date, datatype: "date")
    }

    /// `datetime`. Django: `DateTimeField`.
    public static func dateTime() -> Field {
        Field(kind: .dateTime, datatype: "datetime")
    }

    /// `time`. Django: `TimeField`.
    public static func time() -> Field {
        Field(kind: .time, datatype: "time")
    }

    /// `bigint`. Django: `DurationField`.
    public static func duration() -> Field {
        Field(kind: .duration, datatype: "bigint")
    }

    // MARK: - Relations

    /// A foreign key whose column takes the type of the column it points at, indexed, and
    /// `DEFERRABLE INITIALLY DEFERRED` as Django's SQLite backend emits. Django: `ForeignKey`.
    ///
    /// - Parameters:
    ///   - model: `"app.Model"`, a model of the same app by its bare name, or `"self"`.
    ///   - field: The referenced field. `nil` means the primary key.
    public static func foreignKey(_ model: String, _ field: String? = nil) -> Field {
        Field(kind: .foreignKey, datatype: nil).references(model, field).with { $0.dbIndex = true }
    }

    /// A unique foreign key. Django: `OneToOneField`.
    ///
    /// - Parameters:
    ///   - model: `"app.Model"`, a model of the same app by its bare name, or `"self"`.
    ///   - field: The referenced field. `nil` means the primary key.
    public static func oneToOne(_ model: String, _ field: String? = nil) -> Field {
        Field(kind: .oneToOne, datatype: nil).references(model, field).with {
            $0.dbIndex = true
            $0.unique = true
            $0.relation?.oneToOne = true
        }
    }

    // MARK: - Generated columns

    /// `GENERATED ALWAYS AS (expression) STORED | VIRTUAL`. Django: `GeneratedField`.
    ///
    /// - Parameters:
    ///   - expression: The expression, written with the SQLite.swift DSL.
    ///   - output: A field that gives the column its declared type, for example `.integer()`.
    ///   - stored: `true` for `STORED`, `false` for `VIRTUAL`.
    public static func generated(_ expression: Expressible, as output: Field, stored: Bool = false) -> Field {
        Field(kind: .generated(output.kind), datatype: output.datatype).with {
            $0.generated = GeneratedColumn(expression: SQLFragment(expression), stored: stored)
            $0.emptyStringsAllowed = output.emptyStringsAllowed
        }
    }

    // MARK: - Composite primary key

    /// The table-level `PRIMARY KEY (...)`. Django: `CompositePrimaryKey`.
    package static func compositePrimaryKey(_ fields: [String]) -> Field {
        Field(kind: .compositePrimaryKey, datatype: nil).with {
            $0.primaryKey = true
            $0.compositeFields = fields
        }
    }

    /// The `_order` column of a model with `orderWithRespectTo`. Django: `OrderWrt`.
    package static func orderWithRespectTo() -> Field {
        Field.integer().with { $0.defaultValue = .value(Int64(0)) }
    }
}

/// SQLite's affinity rules 2 and 3, for the declared types that take text or blob values.
private func declaresTextOrBlob(_ datatype: String) -> Bool {
    let upper = datatype.uppercased()
    return upper.isEmpty || ["CHAR", "CLOB", "TEXT", "BLOB"].contains { upper.contains($0) }
}

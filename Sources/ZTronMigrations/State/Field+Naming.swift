extension Field.Kind {
    /// The name of the Django field class the kind corresponds to, for prompts and descriptions.
    /// A field declared from a Swift type or from SQL is a plain `Field`.
    package var className: String {
        switch self {
        case .value, .sql: "Field"
        case .auto: "AutoField"
        case .bigAuto: "BigAutoField"
        case .smallAuto: "SmallAutoField"
        case .integer: "IntegerField"
        case .bigInteger: "BigIntegerField"
        case .smallInteger: "SmallIntegerField"
        case .positiveInteger: "PositiveIntegerField"
        case .positiveBigInteger: "PositiveBigIntegerField"
        case .positiveSmallInteger: "PositiveSmallIntegerField"
        case .boolean: "BooleanField"
        case .char: "CharField"
        case .slug: "SlugField"
        case .text: "TextField"
        case .json: "JSONField"
        case .float: "FloatField"
        case .decimal: "DecimalField"
        case .date: "DateField"
        case .dateTime: "DateTimeField"
        case .time: "TimeField"
        case .duration: "DurationField"
        case .binary: "BinaryField"
        case .uuid: "UUIDField"
        case .foreignKey: "ForeignKey"
        case .oneToOne: "OneToOneField"
        case .generated: "GeneratedField"
        case .compositePrimaryKey: "CompositePrimaryKey"
        }
    }
}

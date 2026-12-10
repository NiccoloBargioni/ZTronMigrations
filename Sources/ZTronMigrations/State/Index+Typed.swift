import SQLite

extension Index {
    /// An index on columns.
    ///
    ///     Index("gallery_tool_tab_idx", on: toolName, tab)   // Index("gallery_tool_tab_idx", on: "tool", "tab")
    ///
    /// An index does not know its model's table, so each column is bare. A column that is not, and a
    /// column whose name starts with `-`, which the String form reads as descending, are recorded in
    /// `issues` and left out. A descending field keeps the String form, `"-position"`.
    ///
    /// - Parameters:
    ///   - name: The name of the index.
    ///   - column: The first indexed column.
    ///   - more: The other indexed columns, in order.
    public init(_ name: String, on column: any ExpressionType, _ more: any ExpressionType...) {
        var issues: [String] = []
        var fields: [String] = []
        for column in [column] + more {
            guard let (field, descending) = ForkName.indexField(column) else {
                issues.append(DeclarationIssue.notAColumn(column, of: "index \(pythonRepr(name))", table: nil) +
                                  " An index on expressions is declared with Index(_:expressions:).")
                continue
            }
            guard !field.hasPrefix("-") else {
                issues.append(DeclarationIssue.leadingMinus(field, index: name))
                continue
            }
            fields.append(descending ? "-\(field)" : field)
        }
        self.init(name: name, fields: fields)
        self.issues = issues
    }
}

#!/bin/sh
# D15's compile check (TYPED_API_DESIGN.md 7.y and 9.5). A migration is one chained expression, so a
# typed overload that a String call misses by one argument type takes part at every link of a chain
# with a wrong link, and Swift can give up with "unable to type-check this expression in reasonable
# time" instead of naming the wrong link. For each verb below, a chain of 16 String links and one
# wrong link must report exactly the wrong link's own error.
#
# Usage: chain-diagnostics.sh <bin path of a build of ZTronMigrations>. Extra swiftc flags come from
# CHAIN_FLAGS. `make diagnostics` builds the module and runs this.
set -eu

BIN=${1:?usage: chain-diagnostics.sh <bin path>}
OUT=.build/chain-diagnostics
LINKS=16
WRONG='.addField("Gallery", "x", Field(Int.self).default("r") { 1 }, preserveDefault: "no")'
EXPECTED="cannot convert value of type 'String' to expected argument type 'Bool'"

# One line per verb: a name, then one String link in which # stands for the link's number. A verb
# that gains a typed overload adds its line.
VERBS='deleteModel|.deleteModel("M#")
renameModel|.renameModel("A#", to: "B#")
alterModelTable|.alterModelTable("M#", to: "t#")
alterModelTableComment|.alterModelTableComment("M#", to: "c#")
alterModelOptions|.alterModelOptions("M#", ["verbose_name": "v#"])
alterUniqueTogether|.alterUniqueTogether("M#", [["a#", "b#"]])
alterIndexTogether|.alterIndexTogether("M#", [["a#", "b#"]])
alterOrderWithRespectTo|.alterOrderWithRespectTo("M#", "f#")
addField|.addField("M#", "f#", .integer().null())
removeField|.removeField("M#", "f#")
alterField|.alterField("M#", "f#", .integer().null())
renameField|.renameField("M#", "a#", to: "b#")
addIndex|.addIndex("M#", Index("i#", on: "f#"))
removeIndex|.removeIndex("M#", "i#")
renameIndex|.renameIndex("M#", "a#", to: "b#")
renameIndexFields|.renameIndex("M#", fields: ["f#"], to: "i#")
addConstraint|.addConstraint("M#", .unique("c#", "f#"))
removeConstraint|.removeConstraint("M#", "c#")
alterConstraint|.alterConstraint("M#", "c#", .unique("c#", "f#"))
createTrigger|.createTrigger("t#", on: "M#", "CREATE TRIGGER t# AFTER INSERT ON m# BEGIN SELECT 1; END")
createView|.createView("v#", "CREATE VIEW v# AS SELECT 1", dependsOn: ["M#"])
deleteView|.deleteView("v#")
runSQL|.runSQL("DELETE FROM t#", reverse: "SELECT #")
runSQLBindings|.runSQL("DELETE FROM t WHERE x = ?", [#])
runSQLBound|.runSQL(bound: [("DELETE FROM t WHERE x = ?", [#])], reverse: [])'

rm -rf "$OUT"
mkdir -p "$OUT"
# Each file holds one function: the imports, the signature, `Migration("0001")`, the links and the
# wrong link, which is on line WRONG_LINE.
WRONG_LINE=$((5 + LINKS + 1))
printf '%s\n' "$VERBS" | awk -F'|' -v out="$OUT" -v links="$LINKS" -v wrong="$WRONG" '
    {
        file = out "/" $1 ".swift"
        link = substr($0, length($1) + 2)
        print "import SQLite\nimport ZTronMigrations\n\nfunc chain_" $1 "() -> Migration {" > file
        print "    Migration(\"0001\")" > file
        for (i = 0; i < links; i++) {
            line = link
            gsub(/#/, i, line)
            print "        " line > file
        }
        print "        " wrong "\n}" > file
        close(file)
    }'

# One compiler run type-checks every chain. Its errors are expected, so its status is not.
LOG="$OUT/swiftc.log"
# shellcheck disable=SC2086
swiftc -swift-version 6 -parse-as-library -typecheck -wmo -diagnostic-style llvm -I "$BIN" -I "$BIN/Modules" \
    ${CHAIN_FLAGS:-} -Xfrontend -debug-time-function-bodies "$OUT"/*.swift >"$LOG" 2>&1 || true

# A chain passes with exactly one error, the expected one on the wrong link's line. Any other error,
# in a chain or outside one, fails the check.
awk -v wrongLine="$WRONG_LINE" -v expected="$EXPECTED" '
    /^[^ \t]*\.swift:[0-9]+:[0-9]+: error: / {
        split($0, parts, ":")
        file = parts[1]; sub(".*/", "", file); sub("\\.swift$", "", file)
        message = $0; sub("^[^ \t]*: error: ", "", message)
        errors[file]++
        if (parts[2] != wrongLine || message != expected) { wrong[file] = parts[2] ": " message }
        next
    }
    /error: / { stray = stray "\n  " $0; next }
    /^[0-9.]+ms\t.*\tglobal function .*chain_/ {
        ms = $1; sub("ms", "", ms)
        name = $0; sub(".*chain_", "", name); sub("\\(.*", "", name)
        if (ms + 0 > slowest + 0) { slowest = ms; slowestName = name }
    }
    END {
        failed = 0
        while ((getline name < "/dev/stdin") > 0) {
            count++
            known[name] = 1
            if (errors[name] != 1 || (name in wrong)) {
                failed = 1
                printf "FAIL: %s: %d errors%s\n", name, errors[name], (name in wrong) ? ", " wrong[name] : ""
            }
        }
        for (name in errors) {
            if (!(name in known)) { stray = stray "\n  " name ": " errors[name] " errors" }
        }
        if (stray != "") { failed = 1; print "FAIL: errors outside the chains:" stray }
        if (!failed) { printf "%d chains report their wrong link; slowest: %s, %s ms\n", count, slowestName, slowest }
        exit failed
    }' "$LOG" <<NAMES
$(printf '%s\n' "$VERBS" | cut -d'|' -f1)
NAMES

SWIFTLINT_VERSION=0.63.1
SWIFTLINT=bin/swiftlint-$(SWIFTLINT_VERSION)
SWIFTLINT_URL=https://github.com/realm/SwiftLint/releases/download/$(SWIFTLINT_VERSION)/portable_swiftlint.zip
CURL_OPTS=--fail --silent -L --retry 3
COVERAGE_TOTAL_MIN=97.5
COVERAGE_FILE_MIN=90
ifeq ($(shell uname), Linux)
	LLVM_COV=llvm-cov
else
	LLVM_COV=xcrun llvm-cov
endif

test:
	swift test -Xswiftc -warnings-as-errors

lint: $(SWIFTLINT)
	$< --strict

# D15's compile check: a chain of String verbs with one wrong link must report that link's error.
diagnostics:
	swift build --target ZTronMigrations -Xswiftc -warnings-as-errors
	sh Scripts/chain-diagnostics.sh "$$(swift build --show-bin-path)"

lint-fix: $(SWIFTLINT)
	$< --fix

# Line coverage gate for the files under Sources/: fails below COVERAGE_TOTAL_MIN in total or
# for any library target taken alone, or below COVERAGE_FILE_MIN for any single file.
coverage:
	swift test --enable-code-coverage
	@set -e; \
	CODECOV=$$(dirname "$$(swift test --show-codecov-path)"); \
	BINARY=$$(find "$$(dirname "$$CODECOV")" -maxdepth 1 -name '*.xctest' | head -1); \
	if [ -d "$$BINARY" ]; then BINARY=$$(find "$$BINARY/Contents/MacOS" -maxdepth 1 -type f | head -1); fi; \
	$(LLVM_COV) report "$$BINARY" -instr-profile "$$CODECOV/default.profdata" \
		-ignore-filename-regex='(\.build|Tests|ZTronSQLiteSwift)/' | \
	awk -v total=$(COVERAGE_TOTAL_MIN) -v file=$(COVERAGE_FILE_MIN) ' \
		NF >= 10 && $$1 != "Filename" && $$1 != "TOTAL" { \
			cover = $$(NF-3); sub("%", "", cover); \
			printf "%-64s %6s lines %5s missed %7s%%\n", $$1, $$(NF-5), $$(NF-4), cover; \
			split($$1, parts, "/"); target = parts[1]; \
			lines[target] += $$(NF-5); missed[target] += $$(NF-4); \
			allLines += $$(NF-5); allMissed += $$(NF-4); \
			if (cover + 0 < file) { failed = 1; print "FAIL: " $$1 " is below " file "%" } \
		} \
		END { \
			for (target in lines) { \
				cover = 100 * (lines[target] - missed[target]) / lines[target]; \
				printf "%-64s %6d lines %5d missed %7.2f%%\n", "TARGET " target, lines[target], missed[target], cover; \
				if (cover < total) { failed = 1; print "FAIL: target " target " is below " total "%" } \
			} \
			cover = allLines ? 100 * (allLines - allMissed) / allLines : 0; \
			printf "%-64s %6d lines %5d missed %7.2f%%\n", "TOTAL", allLines, allMissed, cover; \
			if (cover < total) { failed = 1; print "FAIL: total line coverage is below " total "%" } \
			exit failed \
		}'

$(SWIFTLINT):
	set -e ; \
	curl $(CURL_OPTS) $(SWIFTLINT_URL) -o swiftlint.zip; \
	unzip -o swiftlint.zip swiftlint; \
	mkdir -p bin; \
	mv swiftlint $@

.PHONY: test lint lint-fix coverage diagnostics

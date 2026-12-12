#!/usr/bin/env python3
"""Fail-closed exception gate for the measured Round 4 development baseline."""
import argparse
from collections import Counter
import json
from pathlib import Path
import sqlite3
import sys

BASELINE = Path(__file__).with_name("tvos-unit-baseline.json")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate(directory, status, baseline, summary):
    require(baseline["schema"] == 1, "Unknown baseline version")
    require(status in (0, 65), f"Unexpected test script exit {status}")
    require((directory / "environment.txt").read_text().splitlines()[:2] ==
            baseline["xcode"], "Xcode version/build differs from baseline")
    database = directory / "Tests.xcresult" / "database.sqlite3"
    require(database.is_file(), "Missing XCTest database")
    with sqlite3.connect(database.resolve().as_uri() + "?mode=ro", uri=True) as conn:
        require(conn.execute("PRAGMA quick_check").fetchall() == [("ok",)],
                "Invalid XCTest database")
        require(conn.execute("SELECT scheme FROM Invocations").fetchall() ==
                [("NuvioTV",)], "Unexpected test scheme or invocation count")
        actions = conn.execute("SELECT name, started, finished FROM Actions").fetchall()
        require(len(actions) == 1 and actions[0][0] == "Test" and
                actions[0][1] is not None and actions[0][2] is not None and
                actions[0][2] > actions[0][1], "Incomplete test action")
        destination = conn.execute("""
            SELECT d.architecture, v.modelName, v.operatingSystemVersionWithBuildNumber,
                   s.identifier
            FROM RunDestinations d
            JOIN Devices v ON v.rowid=d.device_fk
            JOIN SDKs s ON s.rowid=d.sdk_fk
        """).fetchall()
        expected = baseline["destination"]
        require(destination == [tuple(expected[k] for k in
                    ("architecture", "model", "runtime", "sdk"))],
                "Simulator or SDK differs from baseline")
        require(conn.execute("SELECT count(*) FROM BuildIssues WHERE severity IS NULL OR severity != 2").fetchone()[0] == 0,
                "Non-warning build issues present")
        require(conn.execute("SELECT count(*) FROM Testables").fetchone()[0] == 1 and
                conn.execute("SELECT name FROM Testables").fetchall() == [("NuvioTVTests",)],
                "Unexpected test target")
        rows = conn.execute("""
            SELECT c.identifierURL, r.result, r.duration
            FROM TestCaseRuns r JOIN TestCases c ON c.rowid=r.testCase_fk
        """).fetchall()
        require(len(rows) == conn.execute("SELECT count(*) FROM TestCaseRuns").fetchone()[0] ==
                conn.execute("SELECT count(*) FROM TestCases").fetchone()[0],
                "Missing or duplicate case executions")
        results = {}
        for name, result, duration in rows:
            require(isinstance(name, str) and name and name not in results and
                    result in ("Success", "Failure", "Skipped") and
                    isinstance(duration, (float, int)) and duration >= 0,
                    f"Invalid or duplicated test record: {name}")
            results[name] = result
        counts = Counter(results.values())
        for result, key in (("Success", "passedTests"), ("Failure", "failedTests"),
                            ("Skipped", "skippedTests")):
            require(type(summary[key]) is int and summary[key] == counts[result],
                    f"Official summary disagrees for {key}")
        require(summary["expectedFailures"] == 0, "Unexpected expected failures")
        require(isinstance(summary["startTime"], (float, int)) and
                isinstance(summary["finishTime"], (float, int)) and
                summary["finishTime"] > summary["startTime"], "Incomplete official summary")
        failed = {name for name, result in results.items() if result == "Failure"}
        require(summary["result"] == ("Failed" if failed else "Passed"),
                "Unexpected official result")
        require(not failed or status == 65, "Failures without expected exit status")
        for name, previous in baseline["tests"].items():
            require(name in results, f"Missing baseline test: {name}")
            require(results[name] == previous or
                    (previous == "Failure" and results[name] == "Success"),
                    f"Changed result: {name}: {previous} -> {results[name]}")
        for name in results.keys() - baseline["tests"].keys():
            require(results[name] == "Success", f"New non-passing test: {name}")

        issues = conn.execute("""
            SELECT c.identifierURL,i.issueType,i.compactDescription,
                   i.sanitizedDescription,i.detailedDescription,l.filePath,l.lineNumber,
                   r.result
            FROM TestIssues i
            LEFT JOIN TestCaseRuns r ON r.rowid=i.testCaseRun_fk
            LEFT JOIN TestCases c ON c.rowid=r.testCase_fk
            LEFT JOIN SourceCodeContexts s ON s.rowid=i.sourceCodeContext_fk
            LEFT JOIN SourceCodeLocations l ON l.rowid=s.location_fk
        """).fetchall()
        actual = Counter()
        for name, kind, compact, sanitized, detailed, path, line, result in issues:
            if kind == "Runtime Warning":
                continue
            require(kind == "Assertion Failure" and result == "Failure" and name in failed,
                    f"Unexpected test issue: {name}: {kind}: {compact}")
            if path:
                path = path.split("/tvosApp/", 1)[-1]
            actual[(name, kind, compact, sanitized, detailed, path, line)] += 1
        expected_issues = Counter(tuple(i) for i in baseline["assertions"] if i[0] in failed)
        require({i[0] for i in actual} == failed, "Failed tests lack assertion records")
        require(actual == expected_issues,
                f"Assertion signatures differ: new={list((actual-expected_issues).elements())!r}; "
                f"missing={list((expected_issues-actual).elements())!r}")
        log = (directory / "xcodebuild.log").read_text(errors="replace")
        require(("** TEST FAILED **" if failed else "** TEST SUCCEEDED **") in log,
                "Missing expected Xcode completion marker")
        require("Testing cancelled because" not in log and "Testing canceled because" not in log,
                "Xcode reported cancelled testing")
        return counts, sorted(failed), sum(actual.values())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("status", type=int)
    parser.add_argument("summary", type=Path)
    args = parser.parse_args()
    try:
        counts, failed, assertions = validate(
            args.directory, args.status, json.loads(BASELINE.read_text()),
            json.loads(args.summary.read_text()))
    except (OSError, ValueError, KeyError, TypeError, sqlite3.Error) as exc:
        print(f"Baseline gate BLOCKED: {exc}", file=sys.stderr)
        return 1
    print(f"Baseline gate accepted: {counts['Success']} passed, "
          f"{counts['Failure']} known failures ({assertions} assertions), "
          f"{counts['Skipped']} skipped. This is not an all-green test suite.")
    for name in failed:
        print(f"Known upstream failure: {name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

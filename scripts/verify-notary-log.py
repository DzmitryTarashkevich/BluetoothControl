#!/usr/bin/env python3
"""Reject incomplete, mismatched or problematic Apple notarization logs."""
import json
import sys


def main(path: str, submission_id: str) -> None:
    with open(path, encoding="utf-8") as source:
        log = json.load(source)
    if not isinstance(log, dict) or log.get("jobId") != submission_id or log.get("status") != "Accepted":
        raise ValueError("notary log does not match the accepted submission")
    if "issues" not in log or (log["issues"] is not None and not isinstance(log["issues"], list)):
        raise ValueError("notary log is missing a valid issues list")
    for issue in log["issues"] or []:
        if not isinstance(issue, dict) or not isinstance(issue.get("severity"), str):
            raise ValueError("notary log contains an unreadable issue")
        if issue["severity"].lower() in ("warning", "error"):
            raise ValueError("Apple reported a notarization warning or error; inspect the log above")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: verify-notary-log.py LOG_PATH SUBMISSION_ID")
    try:
        main(sys.argv[1], sys.argv[2])
    except (OSError, ValueError, json.JSONDecodeError) as error:
        sys.exit(f"error: {error}")

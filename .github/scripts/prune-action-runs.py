#!/usr/bin/env python3
"""Prune old GitHub Actions runs while keeping build and release evidence."""
import argparse
from collections import Counter
from datetime import datetime, timedelta, timezone
import json
import os
from urllib.request import Request, urlopen


FAILED_RUNS = {"cancelled", "failure", "startup_failure", "timed_out"}
CLEANUP_WORKFLOW = ".github/workflows/prune-actions.yml"
KEEP_PER_WORKFLOW = 10
RETENTION_DAYS = 7


class RepositoryActions:
    def __init__(self, repository, token):
        self.base = f"https://api.github.com/repos/{repository}/actions"
        self.headers = {"Authorization": f"Bearer {token}",
                        "Accept": "application/vnd.github+json",
                        "X-GitHub-Api-Version": "2022-11-28"}

    def request(self, path, method="GET"):
        request = Request(self.base + path, headers=self.headers, method=method)
        with urlopen(request, timeout=30) as response:
            payload = json.load(response) if method == "GET" else None
            return payload, response.headers.get("Link", "")

    def items(self, path, key):
        separator = "&" if "?" in path else "?"
        page = 1
        while True:
            payload, links = self.request(f"{path}{separator}per_page=100&page={page}")
            yield from payload[key]
            if 'rel="next"' not in links:
                return
            page += 1


def deletable(run, cutoff):
    if run["status"] != "completed" or datetime.fromisoformat(run["updated_at"]) >= cutoff:
        return False
    if run["path"] == CLEANUP_WORKFLOW and run["event"] in {"schedule", "workflow_dispatch"}:
        return run["conclusion"] in FAILED_RUNS | {"success"}
    return run["event"] == "workflow_dispatch" and run["conclusion"] in FAILED_RUNS


def prune(api, cutoff, apply):
    runs = sorted(api.items("/runs", "workflow_runs"),
                  key=lambda run: (run["created_at"], run["id"]), reverse=True)
    counts = Counter()
    selected = 0
    for run in runs:
        workflow = run["workflow_id"]
        counts[workflow] += 1
        if counts[workflow] <= KEEP_PER_WORKFLOW or not deletable(run, cutoff):
            continue
        path = f"/runs/{run['id']}"
        if any(not artifact["expired"] for artifact in api.items(f"{path}/artifacts", "artifacts")):
            continue
        current, _ = api.request(path)
        if (not deletable(current, cutoff) or current["run_attempt"] != run["run_attempt"]
                or current["updated_at"] != run["updated_at"]):
            continue
        if apply:
            api.request(path, method="DELETE")
        selected += 1
        print(f"{'Deleted' if apply else 'Would delete'} run {run['id']} ({run['conclusion']})", flush=True)
    print(f"{'Deleted' if apply else 'Eligible'} runs: {selected}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="delete eligible runs")
    args = parser.parse_args()
    api = RepositoryActions(os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_TOKEN"])
    cutoff = datetime.now(timezone.utc) - timedelta(days=RETENTION_DAYS)
    prune(api, cutoff, args.apply)


if __name__ == "__main__":
    main()

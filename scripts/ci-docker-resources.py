"""Reclaim only this repository's current or proven-inactive CI build resources."""

import json
import os
import re
import subprocess
import sys
import urllib.request


def docker(*args):
    return subprocess.check_output(["docker", *args], text=True).splitlines()


def inventory(repository_id):
    resources = {}
    builders = []
    # The formatted Name column also contains node names; JSON exposes builder objects.
    for line in docker("buildx", "ls", "--format", "{{json .}}"):
        builder = json.loads(line)
        if not isinstance(builder, dict) or "Nodes" not in builder or not isinstance(builder.get("Name"), str):
            raise ValueError("Unrecognized Buildx inventory")
        builders.append(builder["Name"])
    patterns = [
        ("builder", rf"swiftregistry-{repository_id}-(\d+)-(\d+)", builders),
        ("image", rf"swiftregistry-(?:server|web):ci-{repository_id}-(\d+)-(\d+)", docker("image", "ls", "--format", "{{.Repository}}:{{.Tag}}")),
        ("container", rf"swiftregistry-{repository_id}-(\d+)-(\d+)-(?:scan-(?:locks|server|web)|runtime-web)",
         docker("ps", "-a", "--format", "{{.Names}}")),
    ]
    for kind, pattern, names in patterns:
        for name in names:
            match = re.fullmatch(pattern, name)
            if match:
                resources.setdefault(tuple(map(int, match.groups())), set()).add((kind, name))
    return resources


def completed(run_id, attempt, repository_id):
    repository = os.environ["GITHUB_REPOSITORY"]
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository):
        raise ValueError("Invalid repository identity")
    request = urllib.request.Request(
        f"https://api.github.com/repos/{repository}/actions/runs/{run_id}",
        headers={"Authorization": "Bearer " + os.environ["GH_TOKEN"], "Accept": "application/vnd.github+json"},
    )
    with urllib.request.urlopen(request, timeout=15) as response:
        run = json.load(response)
    if str(run["repository"]["id"]) != repository_id or run["id"] != run_id:
        raise ValueError("Run ownership mismatch")
    return run["status"] == "completed" or run["run_attempt"] > attempt


def reclaim(mode, repository_id, current, list_resources=inventory, inactive=completed, command=docker):
    selected = {}
    for key, resources in list_resources(repository_id).items():
        if (mode == "current" and key == current) or (mode == "stale" and key != current and inactive(*key, repository_id)):
            selected[key] = resources
    for resources in selected.values():
        for kind, name in sorted(resources):
            if kind == "builder":
                command("buildx", "rm", "--force", name)
            elif kind == "container":
                command("container", "rm", "--force", name)
            else:
                command("image", "rm", name)
    remaining = list_resources(repository_id)
    if any(remaining.get(key) for key in selected):
        raise RuntimeError("Owned CI resources remain after cleanup")
    print(f"Reclaimed {len(selected)} owned CI build attempts")


if __name__ == "__main__":
    if os.environ.get("GITHUB_ACTIONS") != "true" or sys.argv[1:] not in [["current"], ["stale"]]:
        raise SystemExit("Expected Actions context and current/stale mode")
    repository_id = os.environ["GITHUB_REPOSITORY_ID"]
    if not repository_id.isdigit():
        raise SystemExit("Invalid repository ID")
    current = (int(os.environ["GITHUB_RUN_ID"]), int(os.environ["GITHUB_RUN_ATTEMPT"]))
    reclaim(sys.argv[1], repository_id, current)

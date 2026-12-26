"""Verify that every public CLI command has a desktop access plan and a place in the Mac app."""
import argparse
import json
import subprocess
from pathlib import Path

BACKEND = Path(__file__).resolve().parent
ROOT = BACKEND.parents[2]


def check_cli(paths, executable):
    failures = []
    for path in sorted(paths):
        command = path.split()[1:]
        result = subprocess.run(
            [str(executable), *command, "--help"], capture_output=True, text=True, timeout=15
        )
        usage = result.stdout.partition("Usage:\n")[2].splitlines()
        if result.returncode or not usage or not (usage[0].strip() + " ").startswith(path + " "):
            failures.append(path)
    if failures:
        raise SystemExit("CLI routes missing from the tested binary:\n" + "\n".join(failures))
    print(f"Installed CLI exposes all {len(paths)} documented paths.")
    catalog = subprocess.run(
        [str(executable), "--json", "command-catalog"],
        capture_output=True, text=True, timeout=15, check=True,
    )
    envelope = json.loads(catalog.stdout)
    if envelope["api_version"] != "outbuild/v1" or not envelope["ok"]:
        raise SystemExit("CLI command catalog did not return a successful v1 response.")
    entries = [entry["path"] for entry in envelope["result"]]
    if set(entries) != paths or len(entries) != len(paths):
        raise SystemExit("The CLI command catalog differs from the public CLI command tree.")
    print(f"CLI command catalog contains all {len(entries)} paths from this binary.")


def check_macos(macos, commands):
    """Each command needs an app location or a reason to leave it out, not both."""
    locations, excluded = macos["locations"], macos["excluded"]
    problems = [f"No app location or exclusion reason: {path}" for path in sorted(commands - set(locations) - set(excluded))]
    problems += [f"Both located and excluded: {path}" for path in sorted(set(locations) & set(excluded))]
    problems += [f"Not a public CLI command: {path}" for path in sorted((set(locations) | set(excluded)) - commands)]
    problems += [f"Empty location or reason: {path}" for path, text in sorted({**locations, **excluded}.items()) if not text.strip()]
    if problems:
        raise SystemExit("\n".join(problems))
    return len(locations)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, help="also verify every documented route with this CLI binary")
    arguments = parser.parse_args()
    reference = json.loads((ROOT / "sites/docs/src/generated/reference.json").read_text())
    coverage = json.loads((BACKEND / "coverage.json").read_text())
    if reference["protocol_version"] != coverage["protocol_version"]:
        raise SystemExit("Desktop coverage uses a different CLI protocol version.")

    expected = {command["path"] for command in reference["commands"]}
    modes = {}
    for mode, paths in coverage["transport"].items():
        for path in paths:
            if path in modes:
                raise SystemExit(f"{path} is classified twice: {modes[path]} and {mode}")
            modes[path] = mode
    actual = set(modes)
    if expected != actual:
        for path in sorted(expected - actual):
            print(f"Unclassified public CLI command: {path}")
        for path in sorted(actual - expected):
            print(f"Coverage entry no longer matches a public CLI command: {path}")
        raise SystemExit(1)

    located = check_macos(coverage["macos"], {path for path in modes if modes[path] != "navigation"})
    print(
        f"Desktop access planned for {len(expected)} CLI paths. The Mac app has a place for "
        f"{located} commands and a reason for leaving out {len(coverage['macos']['excluded'])}."
    )
    if arguments.cli:
        check_cli(expected, arguments.cli.resolve())


if __name__ == "__main__":
    main()

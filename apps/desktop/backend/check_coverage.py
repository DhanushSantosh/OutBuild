"""Verify that every public CLI command has a desktop access plan."""
import json
from pathlib import Path

BACKEND = Path(__file__).resolve().parent
ROOT = BACKEND.parents[2]


def main():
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

    for name in coverage["macos_preview"]:
        if modes.get(name) != "request":
            raise SystemExit(f"Preview request has no CLI contract: {name}")
    print(
        "Desktop access planned for "
        f"{len(expected)} CLI paths, including {len(coverage['macos_preview'])} "
        "commands exercised by the macOS preview."
    )


if __name__ == "__main__":
    main()

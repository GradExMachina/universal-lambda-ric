"""Inventory the public model paths in the pinned aws_lambda_events rustdoc."""

import argparse
import json
from pathlib import Path
import tempfile
import subprocess
import os

ROOT = Path(__file__).resolve().parent


def source():
    metadata = json.loads(
        subprocess.check_output(
            [
                "cargo",
                "metadata",
                "--locked",
                "--format-version=1",
                "--manifest-path",
                str(ROOT / "Cargo.toml"),
                "--filter-platform",
                subprocess.check_output(
                    ["rustc", "--print", "host-tuple"], text=True
                ).strip(),
            ]
        )
    )
    root = next(
        Path(p["manifest_path"]).parent
        for p in metadata["packages"]
        if p["name"] == "aws_lambda_events"
    )
    return root / "src"


def collect(directory):
    names = set()
    for page in directory.rglob("*.html"):
        kind, _, name = page.stem.partition(".")
        if kind not in {"struct", "enum", "type"}:
            continue
        if "Redirecting" in page.read_text():
            continue  # private path of an item publicly re-exported elsewhere
        parts = page.relative_to(directory).parts[:-1]
        path = "::".join((*parts, name))
        assert path not in names, path
        names.add(path)
    if not names:
        raise ValueError(f"No public types under {directory}")
    return "".join(name + "\n" for name in sorted(names))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    # A fresh doc directory prevents old public paths from surviving an upgrade.
    with tempfile.TemporaryDirectory() as work:
        env = dict(os.environ, CARGO_TARGET_DIR=work)
        env.pop("CARGO_BUILD_TARGET", None)
        subprocess.run(
            ["cargo", "doc", "--locked", "--no-deps", "-p", "aws_lambda_events"],
            env=env,
            cwd=ROOT,
            check=True,
        )
        text = collect(Path(work) / "doc/aws_lambda_events/event")
    path = ROOT / "models.txt"
    if args.check:
        if path.read_text() != text:
            raise SystemExit(
                "Event registry changed. Regenerate and review models.txt."
            )
    else:
        path.write_text(text)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Read/bump version.properties (major.minor.build) and sync into project.yml."""
import argparse
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
VERSION_FILE = ROOT / "version.properties"
PROJECT_YML = ROOT / "project.yml"


def load_version() -> tuple[int, int, int, int]:
    props: dict[str, int] = {
        "VERSION_MAJOR": 0,
        "VERSION_MINOR": 0,
        "VERSION_BUILD": 1,
        "BUILD_REVISION": 0,
    }
    if VERSION_FILE.exists():
        for line in VERSION_FILE.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            if k.strip() in props:
                props[k.strip()] = int(v.strip())
    return props["VERSION_MAJOR"], props["VERSION_MINOR"], props["VERSION_BUILD"], props["BUILD_REVISION"]


def save_version(major: int, minor: int, build: int, revision: int = 0) -> None:
    lines = [
        "# Auto-managed Piks iOS version (major.minor.build)",
        f"VERSION_MAJOR={major}",
        f"VERSION_MINOR={minor}",
        f"VERSION_BUILD={build}",
    ]
    if revision > 0:
        lines.append(f"BUILD_REVISION={revision}")
    VERSION_FILE.write_text("\n".join(lines) + "\n", encoding="utf-8")


def format_build_code(major: int, minor: int, build: int, revision: int) -> str:
    base = max(1, major * 100_000 + minor * 1_000 + build)
    return f"{base}.{revision}" if revision > 0 else str(base)


def sync_project_yml(major: int, minor: int, build: int, revision: int = 0) -> None:
    if not PROJECT_YML.exists():
        return
    version_name = f"{major}.{minor}.{build}"
    build_code = format_build_code(major, minor, build, revision)
    text = PROJECT_YML.read_text(encoding="utf-8")
    text = re.sub(
        r"(MARKETING_VERSION:\s*)([^\r\n]+)",
        rf'\g<1>"{version_name}"',
        text,
    )
    text = re.sub(
        r"(CURRENT_PROJECT_VERSION:\s*)([^\r\n]+)",
        rf'\g<1>"{build_code}"',
        text,
    )
    PROJECT_YML.write_text(text, encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--bump", action="store_true", help="Increment VERSION_BUILD")
    parser.add_argument("--print-version", action="store_true", help="Print major.minor.build")
    parser.add_argument("--print-code", action="store_true", help="Print numeric build code")
    args = parser.parse_args()

    major, minor, build, revision = load_version()
    if args.bump:
        build += 1
        revision = 0
        save_version(major, minor, build, revision)

    sync_project_yml(major, minor, build, revision)

    version_name = f"{major}.{minor}.{build}"
    build_code = format_build_code(major, minor, build, revision)
    if args.print_version:
        print(version_name)
    elif args.print_code:
        print(build_code)
    else:
        print(f"Synced Piks iOS version: {version_name} ({build_code})")
    return 0


if __name__ == "__main__":
    sys.exit(main())

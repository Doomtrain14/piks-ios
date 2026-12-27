#!/usr/bin/env python3
"""Configure manual Apple Distribution signing for CI TestFlight builds.

Reads decoded App Store provisioning profile plists (from `security cms -D`),
patches the CI working copy of `project.yml`, both `.entitlements` files, and
both `Info.plist` files, and writes `build/ExportOptions.plist`.
"""
from __future__ import annotations

import argparse
import pathlib
import plistlib
import re
import shutil
import sys
from typing import Any


def parse_profile_plist(plist_path: pathlib.Path) -> dict[str, Any]:
    data = plistlib.loads(plist_path.read_bytes())
    entitlements = data.get("Entitlements", {})
    app_id = str(entitlements.get("application-identifier", "")).strip()
    team_ids = data.get("TeamIdentifier") or []
    team_id = str(team_ids[0]).strip() if team_ids else ""
    if not team_id and "." in app_id:
        team_id = app_id.split(".", 1)[0]

    bundle_id = app_id
    if team_id and app_id.startswith(f"{team_id}."):
        bundle_id = app_id[len(team_id) + 1 :]

    app_groups = [
        str(g).strip()
        for g in (entitlements.get("com.apple.security.application-groups") or [])
        if str(g).strip()
    ]
    apple_signin = entitlements.get("com.apple.developer.applesignin")
    has_apple_signin = bool(apple_signin)
    return {
        "uuid": str(data.get("UUID", "")).strip(),
        "name": str(data.get("Name", "")).strip(),
        "team_id": team_id,
        "application_identifier": app_id,
        "bundle_id": bundle_id,
        "app_groups": app_groups,
        "has_apple_signin": has_apple_signin,
    }


def resolve_bundle_id(profile_bundle_id: str, fallback: str) -> str:
    if profile_bundle_id and "*" not in profile_bundle_id:
        return profile_bundle_id
    return fallback.strip()


def update_entitlements(
    path: pathlib.Path,
    app_group: str | None,
    *,
    apple_signin: bool = False,
) -> None:
    plist = plistlib.loads(path.read_bytes())
    if app_group:
        plist["com.apple.security.application-groups"] = [app_group]
    else:
        plist.pop("com.apple.security.application-groups", None)
    if apple_signin:
        plist["com.apple.developer.applesignin"] = ["Default"]
    else:
        plist.pop("com.apple.developer.applesignin", None)
    path.write_bytes(plistlib.dumps(plist, fmt=plistlib.FMT_XML, sort_keys=False))


def update_info_plist_app_group(path: pathlib.Path, app_group: str | None) -> None:
    plist = plistlib.loads(path.read_bytes())
    if app_group:
        plist["PiksAppGroupIdentifier"] = app_group
    else:
        plist.pop("PiksAppGroupIdentifier", None)
    path.write_bytes(plistlib.dumps(plist, fmt=plistlib.FMT_XML, sort_keys=False))


def patch_project_yml(
    project_yml_path: pathlib.Path,
    *,
    team_id: str,
    signing_identity: str,
    app_bundle_id: str,
    app_profile_name: str,
    share_ext_bundle_id: str,
    share_ext_profile_name: str,
) -> None:
    """Patch base and per-target signing settings in project.yml without external YAML libraries."""
    lines = project_yml_path.read_text(encoding="utf-8").splitlines(keepends=True)
    section: str = "root"
    current_target: str | None = None
    in_base_settings = False
    out: list[str] = []

    target_cfg = {
        "Piks": {
            "bundle_id": app_bundle_id,
            "profile_name": app_profile_name,
        },
        "PiksShareExtension": {
            "bundle_id": share_ext_bundle_id,
            "profile_name": share_ext_profile_name,
        },
    }
    injected_profile_for: set[str] = set()

    def yaml_quote(val: str) -> str:
        escaped = val.replace("\\", "\\\\").replace('"', '\\"')
        return f'"{escaped}"'

    for line in lines:
        stripped = line.strip()
        indent = len(line) - len(line.lstrip(" "))
        newline = "\r\n" if line.endswith("\r\n") else "\n"

        if indent == 0 and stripped and not stripped.startswith("#"):
            in_base_settings = False
            current_target = None
            if stripped.startswith("settings:"):
                section = "settings"
            elif stripped.startswith("targets:"):
                section = "targets"
            else:
                section = "other"
            out.append(line)
            continue

        if section == "settings":
            if indent == 2 and stripped.startswith("base:"):
                in_base_settings = True
            elif indent <= 2 and stripped and not stripped.startswith("#"):
                in_base_settings = False
            elif in_base_settings and indent == 4:
                if re.match(r"^DEVELOPMENT_TEAM\s*:", stripped):
                    out.append(f"    DEVELOPMENT_TEAM: {yaml_quote(team_id)}{newline}")
                    continue
                if re.match(r"^CODE_SIGN_STYLE\s*:", stripped):
                    out.append(f"    CODE_SIGN_STYLE: Manual{newline}")
                    continue
            out.append(line)
            continue

        if section == "targets":
            if indent == 2 and stripped.endswith(":") and not stripped.startswith("#"):
                current_target = stripped[:-1].strip()
                in_base_settings = False
                out.append(line)
                continue

            if current_target in target_cfg:
                cfg = target_cfg[current_target]
                if indent == 6 and stripped.startswith("base:"):
                    in_base_settings = True
                    out.append(line)
                    continue
                if indent <= 6 and stripped and not stripped.startswith("#"):
                    in_base_settings = False
                if in_base_settings and indent == 8:
                    if re.match(r"^PRODUCT_BUNDLE_IDENTIFIER\s*:", stripped):
                        out.append(f"        PRODUCT_BUNDLE_IDENTIFIER: {cfg['bundle_id']}{newline}")
                        continue
                    if re.match(r"^CODE_SIGNING_ALLOWED\s*:", stripped):
                        out.append(f"        CODE_SIGNING_ALLOWED: YES{newline}")
                        continue
                    if re.match(r"^CODE_SIGNING_REQUIRED\s*:", stripped):
                        out.append(f"        CODE_SIGNING_REQUIRED: YES{newline}")
                        continue
                    if re.match(r"^CODE_SIGN_IDENTITY\s*:", stripped):
                        out.append(f"        CODE_SIGN_IDENTITY: {yaml_quote(signing_identity)}{newline}")
                        if current_target not in injected_profile_for:
                            out.append(f"        DEVELOPMENT_TEAM: {yaml_quote(team_id)}{newline}")
                            out.append(f"        CODE_SIGN_STYLE: Manual{newline}")
                            out.append(
                                f"        PROVISIONING_PROFILE_SPECIFIER: {yaml_quote(cfg['profile_name'])}{newline}"
                            )
                            injected_profile_for.add(current_target)
                        continue
                    if re.match(r"^PROVISIONING_PROFILE_SPECIFIER\s*:", stripped):
                        continue

        out.append(line)

    missing = set(target_cfg.keys()) - injected_profile_for
    if missing:
        raise RuntimeError(f"Failed to patch signing settings in project.yml for targets: {sorted(missing)}")

    project_yml_path.write_text("".join(out), encoding="utf-8")


def write_export_options(
    export_options_path: pathlib.Path,
    *,
    team_id: str,
    signing_identity: str,
    app_bundle_id: str,
    app_profile_name: str,
    share_ext_bundle_id: str,
    share_ext_profile_name: str,
) -> None:
    export_options_path.parent.mkdir(parents=True, exist_ok=True)
    payload = {
        "method": "app-store-connect",
        "signingStyle": "manual",
        "teamID": team_id,
        "signingCertificate": signing_identity,
        "stripSwiftSymbols": True,
        "uploadSymbols": True,
        "manageAppVersionAndBuildNumber": False,
        "provisioningProfiles": {
            app_bundle_id: app_profile_name,
            share_ext_bundle_id: share_ext_profile_name,
        },
    }
    export_options_path.write_bytes(plistlib.dumps(payload, fmt=plistlib.FMT_XML, sort_keys=False))


def main() -> int:
    parser = argparse.ArgumentParser(description="Configure manual iOS TestFlight signing in CI.")
    parser.add_argument("--repo-root", type=pathlib.Path, default=pathlib.Path(__file__).resolve().parent.parent)
    parser.add_argument("--app-profile", type=pathlib.Path, required=True)
    parser.add_argument("--app-profile-plist", type=pathlib.Path, required=True)
    parser.add_argument("--share-ext-profile", type=pathlib.Path, required=True)
    parser.add_argument("--share-ext-profile-plist", type=pathlib.Path, required=True)
    parser.add_argument("--team-id", required=True)
    parser.add_argument("--bundle-id", default="")
    parser.add_argument("--app-group", default="")
    parser.add_argument("--signing-identity", default="Apple Distribution")
    parser.add_argument("--install-profiles-dir", type=pathlib.Path, default=None)
    parser.add_argument("--export-options-out", type=pathlib.Path, required=True)
    args = parser.parse_args()

    app_info = parse_profile_plist(args.app_profile_plist)
    share_info = parse_profile_plist(args.share_ext_profile_plist)

    team_id = args.team_id.strip() or app_info["team_id"]
    if not team_id:
        sys.exit("ERROR: APPLE_TEAM_ID is empty and could not be inferred from provisioning profile.")

    app_bundle_id = resolve_bundle_id(app_info["bundle_id"], args.bundle_id or "com.piks.ios")
    share_ext_bundle_id = resolve_bundle_id(
        share_info["bundle_id"], f"{app_bundle_id}.ShareExtension"
    )

    if not share_ext_bundle_id.startswith(f"{app_bundle_id}."):
        sys.exit(
            f"ERROR: Share Extension bundle ID ({share_ext_bundle_id}) must start with "
            f"main app bundle ID prefix ({app_bundle_id}.)."
        )

    if not app_info["uuid"] or not app_info["name"]:
        sys.exit("ERROR: Main app provisioning profile is missing UUID or Name.")
    if not share_info["uuid"] or not share_info["name"]:
        sys.exit("ERROR: Share Extension provisioning profile is missing UUID or Name.")

    # Resolve App Group: explicit secret takes priority, else common group from both profiles
    app_group = args.app_group.strip()
    if not app_group:
        common = [g for g in app_info["app_groups"] if g in share_info["app_groups"]]
        if common:
            app_group = common[0]
        elif app_info["app_groups"]:
            app_group = app_info["app_groups"][0]

    if app_group:
        if app_info["app_groups"] and app_group not in app_info["app_groups"]:
            sys.exit(
                f"ERROR: App Group '{app_group}' is not enabled in the main app provisioning profile "
                f"(profile allows: {app_info['app_groups']})."
            )
        if share_info["app_groups"] and app_group not in share_info["app_groups"]:
            sys.exit(
                f"ERROR: App Group '{app_group}' is not enabled in the Share Extension provisioning profile "
                f"(profile allows: {share_info['app_groups']})."
            )
    else:
        print("WARNING: No App Group configured in profiles or APPLE_APP_GROUP; clearing app-groups entitlement.")

    if args.install_profiles_dir is not None:
        args.install_profiles_dir.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(args.app_profile, args.install_profiles_dir / f"{app_info['uuid']}.mobileprovision")
        shutil.copyfile(args.share_ext_profile, args.install_profiles_dir / f"{share_info['uuid']}.mobileprovision")

    repo_root = args.repo_root.resolve()
    patch_project_yml(
        repo_root / "project.yml",
        team_id=team_id,
        signing_identity=args.signing_identity.strip() or "Apple Distribution",
        app_bundle_id=app_bundle_id,
        app_profile_name=app_info["name"],
        share_ext_bundle_id=share_ext_bundle_id,
        share_ext_profile_name=share_info["name"],
    )

    update_entitlements(
        repo_root / "Piks" / "Piks.entitlements",
        app_group or None,
        apple_signin=bool(app_info.get("has_apple_signin", False)),
    )
    update_entitlements(
        repo_root / "PiksShareExtension" / "PiksShareExtension.entitlements",
        app_group or None,
        apple_signin=False,
    )
    update_info_plist_app_group(repo_root / "Piks" / "Info.plist", app_group or None)
    update_info_plist_app_group(repo_root / "PiksShareExtension" / "Info.plist", app_group or None)

    write_export_options(
        args.export_options_out,
        team_id=team_id,
        signing_identity=args.signing_identity.strip() or "Apple Distribution",
        app_bundle_id=app_bundle_id,
        app_profile_name=app_info["name"],
        share_ext_bundle_id=share_ext_bundle_id,
        share_ext_profile_name=share_info["name"],
    )

    print(f"Configured TestFlight signing:")
    print(f"  Main App:        {app_bundle_id} -> profile '{app_info['name']}' ({app_info['uuid']})")
    print(f"  Share Extension: {share_ext_bundle_id} -> profile '{share_info['name']}' ({share_info['uuid']})")
    print(f"  App Group:       {app_group or '(none)'}")
    print(f"  Apple Sign-In:   {'enabled' if app_info.get('has_apple_signin') else 'not in profile (enable capability on App ID & regenerate profile to activate)'}")
    print(f"  Identity:        {args.signing_identity}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

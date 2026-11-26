#!/usr/bin/env python3
"""Sign a StackCove release locally on macOS using two iOS development profiles."""
import argparse
from datetime import datetime, timezone
import hashlib
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import zipfile

GROUPS = "com.apple.security.application-groups"
TEAM = "com.apple.developer.team-identifier"


def run(*args):
    return subprocess.run([str(arg) for arg in args], check=True, stdout=subprocess.PIPE).stdout


def load_profile(path):
    profile = plistlib.loads(run("security", "cms", "-D", "-i", path))
    entitlements = profile["Entitlements"]
    if profile["ExpirationDate"].replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
        raise ValueError(f"Expired provisioning profile: {path.name}")
    if not profile.get("ProvisionedDevices") or not entitlements.get("get-task-allow"):
        raise ValueError("Choose two iOS development profiles that include your iPhone.")
    if "iOS" not in profile.get("Platform", []):
        raise ValueError("Both profiles must support iOS.")
    prefix, separator, bundle_id = entitlements["application-identifier"].partition(".")
    if not separator or prefix not in profile["ApplicationIdentifierPrefix"] or "*" in bundle_id:
        raise ValueError("Each profile must have an explicit App ID.")
    return profile, bundle_id


def signing_identity(profiles, requested):
    identities = set(re.findall(r'\b([A-F0-9]{40})\b', run("security", "find-identity", "-v", "-p", "codesigning").decode()))
    for profile in profiles:
        identities &= {hashlib.sha1(cert).hexdigest().upper() for cert in profile["DeveloperCertificates"]}
    if requested:
        identities &= {requested.upper()}
    if len(identities) != 1:
        raise ValueError("Choose a signing identity present in both profiles and the local keychain. Use --identity SHA1 if multiple match.")
    return identities.pop()


def extract_release(archive, directory):
    root = PurePosixPath("Payload/StackCove.app")
    with zipfile.ZipFile(archive) as source:
        for entry in source.infolist():
            path = PurePosixPath(entry.filename)
            if ((path != root and root not in path.parents and path != root.parent)
                    or ".." in path.parts or stat.S_ISLNK(entry.external_attr >> 16)):
                raise ValueError("Unexpected file in IPA. Use the StackCove release package.")
    run("ditto", "--noextattr", "--norsrc", "-x", "-k", archive, directory)


def sign_bundle(bundle, profile_path, profile, bundle_id, group, identity, scratch):
    info_path = bundle / "Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    info.update(CFBundleIdentifier=bundle_id, StackCoveAppGroup=group)
    info.pop("ALTAppGroups", None)
    info_path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
    grants = profile["Entitlements"]
    signed = {key: grants[key] for key in ("application-identifier", TEAM, "get-task-allow")}
    signed[GROUPS] = [group]
    scratch.write_bytes(plistlib.dumps(signed))
    shutil.copyfile(profile_path, bundle / "embedded.mobileprovision")
    run("codesign", "--force", "--sign", identity, "--timestamp=none", "--generate-entitlement-der",
        "--entitlements", scratch, bundle)
    run("codesign", "--verify", "--strict", bundle)
    actual = plistlib.loads(run("codesign", "-d", "--entitlements", "-", "--xml", bundle))
    if any(actual.get(key) != value for key, value in signed.items()):
        raise ValueError("The signed entitlements do not match the profiles.")


def sign(args):
    host, host_id = load_profile(args.app_profile)
    widget, widget_id = load_profile(args.widget_profile)
    if host["Entitlements"][TEAM] != widget["Entitlements"][TEAM] or not widget_id.startswith(host_id + "."):
        raise ValueError("Use the same team and a widget bundle ID prefixed by the app bundle ID.")
    if not set(host["ProvisionedDevices"]).intersection(widget["ProvisionedDevices"]):
        raise ValueError("The profiles do not share any registered devices.")
    common = set(host["Entitlements"].get(GROUPS, [])) & set(widget["Entitlements"].get(GROUPS, []))
    if args.group:
        common &= {args.group}
    if len(common) != 1:
        raise ValueError("Both profiles must grant the same App Group. Use --group if multiple match.")
    group = common.pop()
    identity = signing_identity([host, widget], args.identity)
    if args.output.exists():
        raise ValueError("Output already exists. Choose a new output path.")
    with tempfile.TemporaryDirectory(prefix="stackcove-sign-") as folder:
        work = Path(folder)
        extract_release(args.ipa, work)
        app = work / "Payload/StackCove.app"
        extension = app / "PlugIns/StackCoveWidget.appex"
        if set((app / "PlugIns").iterdir()) != {extension}:
            raise ValueError("Expected exactly the StackCove widget extension.")
        for bundle, path, profile, bundle_id in [(extension, args.widget_profile, widget, widget_id),
                                                 (app, args.app_profile, host, host_id)]:
            sign_bundle(bundle, path, profile, bundle_id, group, identity, work / "entitlements.plist")
        run("codesign", "--verify", "--deep", "--strict", app)
        packed = work / "signed.ipa"
        subprocess.run(["/usr/bin/zip", "-qrX", str(packed), "Payload"], cwd=work, check=True)
        # Work outside cloud-synced folders while signing. Publish without overwriting a file.
        with tempfile.NamedTemporaryFile(dir=args.output.parent) as staged:
            with packed.open("rb") as source:
                shutil.copyfileobj(source, staged)
            staged.flush()
            os.link(staged.name, args.output)
    print(f"Signed for local installation: {args.output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--app-profile", type=Path, required=True)
    parser.add_argument("--widget-profile", type=Path, required=True)
    parser.add_argument("--output", type=lambda value: Path(value).resolve(), required=True)
    parser.add_argument("--group")
    parser.add_argument("--identity", help="SHA-1 fingerprint of an Apple Development identity")
    try:
        sign(parser.parse_args())
    except (ValueError, OSError, KeyError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))

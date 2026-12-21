"""Restrict the protected signing job to Plume's production CloudKit container."""
from datetime import datetime, timezone
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys

BUNDLE = "com.moisesCordova.Plume"
SERVICES = "com.apple.developer.icloud-services"
ARCHS = ("arm64", "arm64e")


def production(team):
    """Only the browser may claim these services. Never copy the profile's wildcard grants."""
    if not re.fullmatch("[A-Z0-9]{10}", team):
        raise ValueError("Unexpected signing team format")
    return {
        "com.apple.application-identifier": team + "." + BUNDLE,
        "com.apple.developer.team-identifier": team,
        "com.apple.developer.icloud-container-identifiers": ["iCloud." + BUNDLE],
        "com.apple.developer.icloud-container-environment": "Production",
        SERVICES: ["CloudKit"],
        "com.apple.developer.aps-environment": "production",
    }


def validate_profile(profile, team, certificate):
    """Reject development, unrelated or stale profiles before changing the bundle."""
    expiry = profile.get("ExpirationDate")
    grants = profile.get("Entitlements")
    if (profile.get("Platform") != ["OSX"] or profile.get("TeamIdentifier") != [team]
            or profile.get("ProvisionsAllDevices") is not True or "ProvisionedDevices" in profile
            or not isinstance(expiry, datetime)
            or expiry.replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc)
            or not certificate or certificate not in profile.get("DeveloperCertificates", [])
            or not isinstance(grants, dict) or grants.get("com.apple.security.get-task-allow")):
        raise ValueError("Expected a current Developer ID profile matching the browser certificate")
    for key, value in production(team).items():
        if key == SERVICES and grants.get(key) == "*":
            continue
        if grants.get(key) != value:
            raise ValueError("Profile does not authorize Plume production sync")


def verify_claims(signed, base, team):
    """Match every original entitlement plus exactly the production additions."""
    if base.get("com.apple.security.app-sandbox") is not True or signed != {**base, **production(team)}:
        raise ValueError("Unexpected browser entitlements")


def claims(app, arch):
    data = subprocess.check_output(["/usr/bin/codesign", "-d", "--arch", arch, "--entitlements", "-", "--xml",
                                    str(app)], stderr=subprocess.DEVNULL)
    return plistlib.loads(data)


def main(mode, work, app):
    team = os.environ["TEAM"]
    profile = work / "Plume.provisionprofile"
    embedded = app / "Contents/embedded.provisionprofile"
    original = work / "original.plist"
    if mode == "prepare":
        # The initial Xcode signature and the final signature use the same Developer ID leaf.
        decoded = subprocess.check_output(["/usr/bin/security", "cms", "-D", "-i", str(profile)])
        subprocess.run(["/usr/bin/codesign", "-d", "--extract-certificates=" + str(work / "leaf"), str(app)],
                       stderr=subprocess.DEVNULL, check=True)
        validate_profile(plistlib.loads(decoded), team, (work / "leaf0").read_bytes())
        base = claims(app, ARCHS[0])
        if (base != claims(app, ARCHS[1]) or base.get("com.apple.security.app-sandbox") is not True
                or any(key.startswith("com.apple.developer.icloud-") for key in base)):
            raise ValueError("Unexpected initial browser entitlements")
        original.write_bytes(plistlib.dumps(base))
        (work / "production.plist").write_bytes(plistlib.dumps({**base, **production(team)}))
        with embedded.open("xb") as destination:
            destination.write(profile.read_bytes())
    elif mode == "verify":
        if embedded.is_symlink() or embedded.read_bytes() != profile.read_bytes():
            raise ValueError("Embedded profile changed")
        base = plistlib.loads(original.read_bytes())
        for arch in ARCHS:
            verify_claims(claims(app, arch), base, team)
            # The distribution app can have valid entitlements even if PLUME_CLOUD was omitted.
            symbols = subprocess.check_output(["/usr/bin/xcrun", "nm", "-u", "-arch", arch,
                                               str(app / "Contents/MacOS/Plume")])
            if b"_OBJC_CLASS_$_CKContainer" not in symbols.splitlines():
                raise ValueError("Missing CloudKit code in the browser")
    else:
        raise ValueError("Unknown CloudKit check")


if __name__ == "__main__":
    try:
        main(sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3]))
    except (KeyError, ValueError, OSError, plistlib.InvalidFileException, subprocess.CalledProcessError):
        sys.exit("Plume production CloudKit signing check failed.")

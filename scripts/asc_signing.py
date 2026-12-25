#!/usr/bin/env python3
"""Signing for TestFlight builds without a Mac, through the App Store Connect API.

Nobody in this project has a Mac, so there is no long-lived signing certificate on
disk. Instead every TestFlight run:

  1. checks that the bundle IDs exist (registers them if not) with HealthKit on,
  2. creates a fresh Apple Distribution certificate with a new private key,
  3. creates App Store provisioning profiles for the iPhone app, its lock screen extension
     and the Watch app,
  4. builds and uploads (done by the workflow),
  5. revokes the certificate again (`revoke`).

Revoking a distribution certificate does not affect builds already uploaded to
TestFlight or the App Store; Apple re-signs those. It keeps the team under Apple's
limit on distribution certificates.

Install-link builds (for testers TestFlight turns away, such as under-16s in Germany) are
signed for the registered devices instead ("Ad Hoc"). Those apps stop opening when their
certificate is revoked, so `sign-adhoc` keeps its certificate. When Apple's certificate limit is
hit, the run stops and asks which old install-link build to give up (RETIRE_BUILD).

Commands:
  check              verify the API key, bundle IDs and the App Store Connect app record
  sign OUT_DIR       steps 1-3: writes signing.p12, the profiles and signing.env to OUT_DIR
  sign-adhoc OUT_DIR like sign, but for an install link: profiles for the registered devices,
                     manifest URLs from ADHOC_BASE_URL, and the certificate is kept
  register UDID NAME register a device (iPhone or Apple Watch) for install-link builds
  devices            list the registered devices
  revoke OUT_DIR     step 5: revokes the certificate created by `sign`
  team               prints TEAM_ID=... (read from an existing profile), for the iCloud schema workflow

Environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (the text of the .p8 key file).
Needs PyJWT and cryptography.
"""

import base64
import json
import os
import re
import secrets
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.x509.oid import NameOID

API = "https://api.appstoreconnect.apple.com/v1"

# (bundle ID, name shown in the developer portal, profile name). The iPhone app comes first.
BUNDLES = [
    ("com.neolyth.runtrack", "RunTrack", "RunTrack-iOS-AppStore-CI"),
    ("com.neolyth.runtrack.watchkitapp", "RunTrack Watch", "RunTrack-Watch-AppStore-CI"),
    ("com.neolyth.runtrack.live", "RunTrack Live", "RunTrack-Live-AppStore-CI"),
]
# Profile names for install-link builds, in the same order as BUNDLES. The build number is added.
ADHOC_PROFILES = ["RunTrack-iOS-AdHoc", "RunTrack-Watch-AdHoc", "RunTrack-Live-AdHoc"]
# Build settings that carry the profile names, in the same order.
PROFILE_SETTINGS = ["RT_PROFILE_IOS", "RT_PROFILE_WATCH", "RT_PROFILE_LIVE"]
# The lock screen extension only draws what the app sends it, so it needs none.
CAPABILITIES = {
    "com.neolyth.runtrack": ["HEALTHKIT"],
    "com.neolyth.runtrack.watchkitapp": ["HEALTHKIT"],
}
# Following and sharing use this iCloud container. It is made and given to the iPhone app's
# bundle ID by hand on developer.apple.com (the API cannot), see README.md. Until then the
# build leaves iCloud out (RT_SOCIAL=NO) instead of failing.
ICLOUD_CONTAINER = "iCloud.com.neolyth.runtrack"


class ApiError(Exception):
    def __init__(self, status, body):
        super().__init__(f"HTTP {status}: {body}")
        self.status = status
        self.body = body


def fail(message):
    print(f"::error::{message}")
    sys.exit(1)


def token():
    key = os.environ.get("ASC_KEY_P8", "").strip()
    key_id = os.environ.get("ASC_KEY_ID", "").strip()
    issuer = os.environ.get("ASC_ISSUER_ID", "").strip()
    missing = [n for n, v in [("ASC_KEY_ID", key_id), ("ASC_ISSUER_ID", issuer), ("ASC_KEY_P8", key)] if not v]
    if missing:
        fail("Missing GitHub secret(s): " + ", ".join(missing))
    if "BEGIN PRIVATE KEY" not in key:
        fail("ASC_KEY_P8 must be the whole text of the .p8 file, including the BEGIN/END PRIVATE KEY lines.")
    now = int(time.time())
    return jwt.encode(
        {"iss": issuer, "iat": now, "exp": now + 15 * 60, "aud": "appstoreconnect-v1"},
        key,
        algorithm="ES256",
        headers={"kid": key_id, "typ": "JWT"},
    )


_TOKEN = None


def call(method, path, body=None, query=None):
    global _TOKEN
    _TOKEN = _TOKEN or token()
    url = API + path
    if query:
        url += "?" + urllib.parse.urlencode(query)
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method)
    req.add_header("Authorization", "Bearer " + _TOKEN)
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            raw = resp.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        raise ApiError(e.code, e.read().decode(errors="replace")) from None


def find_bundle(identifier):
    res = call("GET", "/bundleIds", query={"filter[identifier]": identifier, "limit": "200"})
    for item in res.get("data", []):
        if item["attributes"]["identifier"] == identifier:
            return item
    return None


def ensure_bundles():
    """Returns {identifier: bundle resource id}, registering IDs and capabilities as needed."""
    ids = {}
    for identifier, name, _ in BUNDLES:
        bundle = find_bundle(identifier)
        if bundle is None:
            print(f"Registering bundle ID {identifier}")
            bundle = call("POST", "/bundleIds", {
                "data": {"type": "bundleIds", "attributes": {
                    "identifier": identifier, "name": name, "platform": "IOS"}}})["data"]
        ids[identifier] = bundle["id"]
        caps = call("GET", f"/bundleIds/{bundle['id']}/bundleIdCapabilities")
        have = {c["attributes"]["capabilityType"] for c in caps.get("data", [])}
        wanted = CAPABILITIES.get(identifier, [])
        for cap in wanted:
            if cap not in have:
                print(f"Turning on {cap} for {identifier}")
                call("POST", "/bundleIdCapabilities", {
                    "data": {"type": "bundleIdCapabilities",
                             "attributes": {"capabilityType": cap},
                             "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bundle["id"]}}}}})
        print(f"OK  {identifier} ({', '.join(sorted(have | set(wanted)))})")
    return ids


def check_app_record():
    res = call("GET", "/apps", query={"filter[bundleId]": BUNDLES[0][0]})
    apps = [a for a in res.get("data", []) if a["attributes"]["bundleId"] == BUNDLES[0][0]]
    if not apps:
        fail(f"No app in App Store Connect uses bundle ID {BUNDLES[0][0]} yet. "
             "Create it under Apps > + > New App (see 'TestFlight' in README.md).")
    print(f"OK  App Store Connect app \"{apps[0]['attributes']['name']}\"")
    return apps[0]["id"]


def report_builds(app_id):
    """Prints the latest builds and the TestFlight groups, to see why a build is not offered."""
    res = call("GET", "/builds", query={"filter[app]": app_id, "sort": "-uploadedDate", "limit": "5",
                                        "include": "buildBetaDetail,betaGroups"})
    details = {i["id"]: i["attributes"] for i in res.get("included", []) if i["type"] == "buildBetaDetails"}
    groups = {i["id"]: i["attributes"].get("name") for i in res.get("included", []) if i["type"] == "betaGroups"}
    print("Latest builds:")
    for b in res.get("data", []):
        a = b["attributes"]
        rel = b.get("relationships", {})
        detail = details.get((rel.get("buildBetaDetail", {}).get("data") or {}).get("id"), {})
        in_groups = [groups.get(g["id"], g["id"]) for g in (rel.get("betaGroups", {}).get("data") or [])]
        print(f"  build {a.get('version')}: uploaded {a.get('uploadedDate')}, processing {a.get('processingState')}, "
              f"expired {a.get('expired')}, encryption answer {a.get('usesNonExemptEncryption')}, "
              f"internal {detail.get('internalBuildState')}, external {detail.get('externalBuildState')}, groups {in_groups}")
    builds = res.get("data", [])
    res = call("GET", f"/apps/{app_id}/betaGroups")
    for g in res.get("data", []):
        a = g["attributes"]
        print(f"  group \"{a.get('name')}\": internal {a.get('isInternalGroup')}, all builds {a.get('hasAccessToAllBuilds')}")
    # The list above does not always carry the TestFlight state of the newest build: ask for it directly.
    latest = builds[0] if builds else None
    if latest and latest["attributes"].get("processingState") == "VALID":
        version = latest["attributes"].get("version")
        try:
            detail = call("GET", f"/builds/{latest['id']}/buildBetaDetail").get("data", {}).get("attributes", {})
            print(f"  build {version} TestFlight details: {detail}")
        except ApiError as e:
            print(f"  build {version}: no TestFlight details yet ({e.status})")


def install_link_builds():
    """{certificate id: {"builds": labels, "profiles": profile ids}} of every install-link build
    whose certificate is still in use. Testers may still have an older build on their phone, and
    it stops opening when its certificate is revoked."""
    found = {}
    # Newer names end in the build number; the first ones had none ("unnumbered").
    pattern = re.compile("(?:" + "|".join(map(re.escape, ADHOC_PROFILES)) + r")(?:-(\d+))?")
    for p in call("GET", "/profiles", query={"filter[profileType]": "IOS_APP_ADHOC", "limit": "200"}).get("data", []):
        match = pattern.fullmatch(p["attributes"]["name"])
        if not match:
            continue
        for c in call("GET", f"/profiles/{p['id']}/certificates", query={"limit": "50"}).get("data", []):
            entry = found.setdefault(c["id"], {"builds": set(), "profiles": []})
            entry["builds"].add(match.group(1) or "unnumbered")
            entry["profiles"].append(p["id"])
    return found


def make_room_for_certificate():
    """Called when Apple's certificate limit is hit. Revokes leftovers of runs that could not clean
    up, but an install-link build's certificate only when RETIRE_BUILD names that build."""
    in_use = install_link_builds()
    retire = os.environ.get("RETIRE_BUILD", "").strip()
    revoked = 0
    for kind in ("DISTRIBUTION", "IOS_DISTRIBUTION"):
        old = call("GET", "/certificates", query={"filter[certificateType]": kind, "limit": "200"})
        for c in old.get("data", []):
            used = in_use.get(c["id"])
            builds = ", ".join(sorted(used["builds"])) if used else ""
            if used and retire not in used["builds"]:
                print(f"Keeping {c['id']}: install-link build {builds} is signed with it")
                continue
            print(f"Revoking {c['attributes'].get('name')} ({c['id']})" + (f", install-link build {builds}" if used else ""))
            call("DELETE", f"/certificates/{c['id']}")
            for profile in used["profiles"] if used else []:
                call("DELETE", f"/profiles/{profile}")
            revoked += 1
    if not revoked:
        builds = "; ".join(sorted(", ".join(sorted(e["builds"])) for e in in_use.values()))
        fail("Apple's certificate limit is reached, and every certificate belongs to an install-link build "
             f"that may still be on a phone (builds: {builds}). Check that the testers have the newest one, then "
             "run again with \"Retire install-link build\" set to the old one. That build stops opening.")


def create_certificate():
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    csr = (x509.CertificateSigningRequestBuilder()
           .subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "RunTrack CI")]))
           .sign(key, hashes.SHA256()))
    body = {"data": {"type": "certificates", "attributes": {
        "certificateType": "DISTRIBUTION",
        "csrContent": csr.public_bytes(serialization.Encoding.PEM).decode()}}}
    try:
        cert = call("POST", "/certificates", body)["data"]
    except ApiError as e:
        if e.status != 409:
            raise
        # Apple allows only a few distribution certificates.
        print("Distribution certificate limit reached.")
        make_room_for_certificate()
        cert = call("POST", "/certificates", body)["data"]
    der = base64.b64decode(cert["attributes"]["certificateContent"])
    return cert["id"], key, x509.load_der_x509_certificate(der)


def create_profile(bundle_resource_id, name, cert_id, device_ids=None):
    """App Store profile, or an Ad Hoc one for the given devices when device_ids is set."""
    old = call("GET", "/profiles", query={"filter[name]": name, "limit": "200"})
    for p in old.get("data", []):
        if p["attributes"]["name"] == name:
            call("DELETE", f"/profiles/{p['id']}")
    relationships = {
        "bundleId": {"data": {"type": "bundleIds", "id": bundle_resource_id}},
        "certificates": {"data": [{"type": "certificates", "id": cert_id}]}}
    if device_ids is not None:
        relationships["devices"] = {"data": [{"type": "devices", "id": d} for d in device_ids]}
    prof = call("POST", "/profiles", {"data": {
        "type": "profiles",
        "attributes": {"name": name, "profileType": "IOS_APP_ADHOC" if device_ids is not None else "IOS_APP_STORE"},
        "relationships": relationships}})["data"]
    return prof["attributes"]["uuid"], base64.b64decode(prof["attributes"]["profileContent"])


def team_id_from_profile(content):
    m = re.search(rb"<key>TeamIdentifier</key>\s*<array>\s*<string>([A-Z0-9]+)</string>", content)
    if not m:
        fail("Could not read the team ID from the provisioning profile.")
    return m.group(1).decode()


def report_widget_rights():
    """The widget needs two rights that Apple puts in the profile by itself. Read-only: looks at
    the profiles of earlier builds, so a missing one shows before a Mac build is spent on it."""
    names = {BUNDLES[0][2], BUNDLES[2][2], ADHOC_PROFILES[0], ADHOC_PROFILES[2]}
    for p in call("GET", "/profiles", query={"limit": "200"}).get("data", []):
        name = p["attributes"]["name"]
        if re.sub(r"-\d+$", "", name) not in names:
            continue
        content = base64.b64decode(p["attributes"]["profileContent"])
        groups = re.search(rb"<key>keychain-access-groups</key>\s*<array>(.*?)</array>", content, re.S)
        # The group list starts with "<team>.*", which covers every group of this team.
        shared = bool(groups and b".*<" in groups.group(1))
        background = b"com.apple.developer.healthkit.background-delivery" in content
        print(f"  profile {name}: keychain sharing {shared}, Health updates in the background {background}")


def cmd_check():
    ensure_bundles()
    app_id = check_app_record()
    try:
        report_widget_rights()
    except ApiError as e:
        print(f"::warning::Could not read the profiles: {e}")
    try:
        report_builds(app_id)
    except ApiError as e:
        print(f"::warning::Could not list builds: {e}")


def registered_devices():
    res = call("GET", "/devices", query={"filter[platform]": "IOS", "filter[status]": "ENABLED", "limit": "200"})
    return res.get("data", [])


def cmd_devices():
    devices = registered_devices()
    if not devices:
        print("No devices registered yet.")
    for d in devices:
        a = d["attributes"]
        print(f"  {a.get('name')}: {a.get('deviceClass')} {a.get('model') or ''}, added {a.get('addedDate', '')[:10]}")


def cmd_register(udid, name):
    udid = udid.strip()
    if not re.fullmatch(r"[0-9A-Fa-f-]{24,40}", udid):
        fail("That does not look like a device ID (UDID): it should be 25 to 40 letters/digits, "
             "for example 00008110-001A2B3C4D5E801E.")
    name = (name or "").strip() or "RunTrack tester"
    try:
        call("POST", "/devices", {"data": {"type": "devices", "attributes": {
            "name": name, "udid": udid, "platform": "IOS"}}})
        print(f"Registered \"{name}\"")
    except ApiError as e:
        if e.status != 409:
            raise
        print(f"This device is already registered (or Apple refused it: {e.body[:300]})")
    cmd_devices()


def cmd_sign(out, adhoc=False):
    os.makedirs(out, exist_ok=True)
    bundle_ids = ensure_bundles()
    check_app_record()
    device_ids = None
    base_url = ""
    if adhoc:
        device_ids = [d["id"] for d in registered_devices()]
        if not device_ids:
            fail("No devices are registered. Run the workflow with the iPhone's device ID (UDID) first.")
        print(f"Install-link build for {len(device_ids)} registered device(s)")
        base_url = os.environ.get("ADHOC_BASE_URL", "").rstrip("/")
        if not base_url.startswith("https://"):
            fail("ADHOC_BASE_URL must be the https address the install page is published at.")
    cert_id, key, cert = create_certificate()
    if not adhoc:
        # Install-link apps stop opening when their certificate is revoked, so only
        # TestFlight runs revoke theirs at the end.
        with open(os.path.join(out, "certificate_id"), "w") as f:
            f.write(cert_id)
    print(f"Created distribution certificate {cert_id}")

    password = secrets.token_urlsafe(24)
    # Legacy PKCS#12 encryption, which macOS `security import` accepts.
    enc = (serialization.PrivateFormat.PKCS12.encryption_builder()
           .kdf_rounds(50000)
           .key_cert_algorithm(pkcs12.PBES.PBESv1SHA1And3KeyTripleDESCBC)
           .hmac_hash(hashes.SHA1())
           .build(password.encode()))
    with open(os.path.join(out, "signing.p12"), "wb") as f:
        f.write(pkcs12.serialize_key_and_certificates(b"RunTrack CI", key, cert, None, enc))

    env = {"P12_PASSWORD": password}
    team = None
    profiles = {}
    for (identifier, _, name), adhoc_name, var in zip(BUNDLES, ADHOC_PROFILES, PROFILE_SETTINGS):
        if adhoc:
            # One name per build, so the profiles of earlier builds stay and show which
            # certificates are still in use.
            name = f"{adhoc_name}-{os.environ.get('GITHUB_RUN_NUMBER', '0')}"
        uuid, content = create_profile(bundle_ids[identifier], name, cert_id, device_ids)
        with open(os.path.join(out, f"{uuid}.mobileprovision"), "wb") as f:
            f.write(content)
        team = team or team_id_from_profile(content)
        if identifier == BUNDLES[0][0]:
            has_icloud = ICLOUD_CONTAINER.encode() in content
            env["RT_SOCIAL"] = "YES" if has_icloud else "NO"
            if has_icloud:
                print(f"iCloud container {ICLOUD_CONTAINER} is in the profile: following and sharing are on.")
            else:
                print(f"::warning::The iPhone app's profile has no iCloud container {ICLOUD_CONTAINER}, so this build "
                      "has no following and sharing. See the iCloud steps in README.md.")
        env[var] = name
        profiles[identifier] = name
        print(f"Created profile \"{name}\" ({uuid})")
    env["TEAM_ID"] = team

    if adhoc:
        # "release-testing" is Xcode's name for Ad Hoc. The manifest is what the install link opens.
        method = f"""  <key>method</key><string>release-testing</string>
  <key>destination</key><string>export</string>
  <key>thinning</key><string>&lt;none&gt;</string>
  <key>manifest</key>
  <dict>
    <key>appURL</key><string>{base_url}/RunTrack.ipa</string>
    <key>displayImageURL</key><string>{base_url}/icon-57.png</string>
    <key>fullSizeImageURL</key><string>{base_url}/icon-512.png</string>
  </dict>
"""
    else:
        method = """  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
"""
    store_only = "" if adhoc else """  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
"""
    export_options = f"""<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
{method}  <key>teamID</key><string>{team}</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Apple Distribution</string>
  <key>provisioningProfiles</key>
  <dict>
{''.join(f'    <key>{k}</key><string>{v}</string>{chr(10)}' for k, v in profiles.items())}  </dict>
{store_only}</dict>
</plist>
"""
    with open(os.path.join(out, "ExportOptions.plist"), "w") as f:
        f.write(export_options)
    with open(os.path.join(out, "signing.env"), "w") as f:
        for k, v in env.items():
            f.write(f"{k}={v}\n")
    print(f"Team {team}")


def cmd_team():
    res = call("GET", "/profiles", query={"limit": "20"})
    for prof in res.get("data", []):
        content = prof["attributes"].get("profileContent")
        if content:
            print(f"TEAM_ID={team_id_from_profile(base64.b64decode(content))}")
            return
    fail("No provisioning profile found to read the team ID from. Run the TestFlight workflow once first.")


def cmd_revoke(out):
    path = os.path.join(out, "certificate_id")
    if not os.path.exists(path):
        print("No certificate to revoke.")
        return
    cert_id = open(path).read().strip()
    try:
        call("DELETE", f"/certificates/{cert_id}")
        print(f"Revoked certificate {cert_id}")
    except ApiError as e:
        print(f"::warning::Could not revoke certificate {cert_id}: {e}")


def main():
    args = sys.argv[1:]
    try:
        if args == ["check"]:
            cmd_check()
        elif len(args) == 2 and args[0] == "sign":
            cmd_sign(args[1])
        elif len(args) == 2 and args[0] == "sign-adhoc":
            cmd_sign(args[1], adhoc=True)
        elif len(args) in (2, 3) and args[0] == "register":
            cmd_register(args[1], args[2] if len(args) == 3 else "")
        elif args == ["devices"]:
            cmd_devices()
        elif len(args) == 2 and args[0] == "revoke":
            cmd_revoke(args[1])
        elif args == ["team"]:
            cmd_team()
        else:
            print(__doc__)
            sys.exit(2)
    except ApiError as e:
        if e.status == 401:
            fail("Apple rejected the API key. Check ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8.")
        if e.status == 403:
            fail(f"The API key is not allowed to do this; it needs the Admin role. {e.body}")
        fail(str(e))


if __name__ == "__main__":
    main()

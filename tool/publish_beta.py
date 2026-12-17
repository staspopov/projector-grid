"""Plan or publish a two-platform prerelease. Run from the source checkout."""
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import subprocess
import sys

APPROVED_REPOSITORIES = (
    "staspopov/projector-grid-releases",
    "bvs0tkin/dl-grid-releases",
)


def release_repository():
    target = os.environ.get("RELEASE_REPOSITORY")
    if target not in APPROVED_REPOSITORIES:
        raise ValueError("Set RELEASE_REPOSITORY to an approved repository")
    return target


def highest_beta(version, tags):
    if not re.fullmatch(r"(?:0|[1-9][0-9]{0,4})(?:\.(?:0|[1-9][0-9]{0,4})){2}", version):
        raise ValueError("Expected X.Y.Z")
    parts = tuple(map(int, version.split(".")))
    if parts <= (1, 4, 4) or max(parts) > 65535:
        raise ValueError("Expected a Windows version above 1.4.4")
    prefix = f"v{version}-beta."
    highest = 0
    for tag in tags:
        if tag in (version, f"v{version}"):
            raise ValueError("Stable already exists")
        if tag.startswith(prefix) and re.fullmatch("[0-9]+", tag[len(prefix):]):
            highest = max(highest, int(tag[len(prefix):]))
    return highest


def next_beta(version, tags):
    highest = highest_beta(version, tags)
    if highest >= 65535:
        raise ValueError("Windows build number exhausted")
    return highest + 1


def api(path, method="GET", data=None):
    # Fixed hosts, no redirects. Never forward credentials to a release URL.
    target = release_repository()
    upload = isinstance(data, bytes)
    host = "uploads.github.com" if upload else "api.github.com"
    headers = {"User-Agent": "ProjectorControl-Beta",
               "Content-Type": "application/octet-stream" if upload else "application/json"}
    if os.environ.get("DRY_RUN") == "false" and os.environ.get("RELEASE_TOKEN"):
        headers["Authorization"] = "Bearer " + os.environ["RELEASE_TOKEN"]
    elif method != "GET":
        raise RuntimeError("Writes disabled in dry run")
    conn = http.client.HTTPSConnection(host, timeout=120)
    try:
        body = json.dumps(data).encode() if data is not None and not upload else data
        conn.request(method, f"/repos/{target}{path}", body, headers)
        response = conn.getresponse()
        if response.status not in (200, 201):
            hint = " (check permissions or API rate limit)" if response.status in (403, 429) else ""
            raise RuntimeError(f"GitHub API {method} {path}: HTTP {response.status}{hint}")
        return json.load(response)
    except (OSError, http.client.HTTPException, json.JSONDecodeError) as error:
        raise RuntimeError(f"GitHub API unavailable or invalid response for {path}") from error
    finally:
        conn.close()


def tags():
    page = 1
    while True:
        batch = api(f"/tags?per_page=100&page={page}")
        for tag in batch:
            yield tag["name"]
        if len(batch) < 100:
            return
        page += 1


def notes(source, comment, sha):
    match = re.search(r"^## \[Unreleased\]\s*\n(.*?)(?=^## |\Z)", source, re.M | re.S)
    if not match or not match[1].strip():
        raise ValueError("Missing Unreleased notes")
    body = match[1].strip()
    if comment.strip():
        body += "\n\n" + comment.strip()
    return f"{body}\n\nSource commit: `{sha}`\n"


NOTES = "beta-notes.md"
SUMS = "SHA256SUMS.txt"


def digest(data):
    return hashlib.sha256(data).hexdigest()


def output(key, value):
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as stream:
        print(f"{key}={value}", file=stream)


def names(label):
    return {"windows": f"ProjectorControl_Setup_{label}.exe",
            "macos": f"ProjectorControl_{label}_macos-arm64.dmg"}


def validate(plan):
    env = os.environ
    if (env["GITHUB_REF"] != "refs/heads/main" or plan["target"] != release_repository()
            or plan["sha"] != env["GITHUB_SHA"] or plan["version"] != env["VERSION"]
            or plan["attempt"] != env["GITHUB_RUN_ATTEMPT"]):
        raise ValueError("Plan mismatch. Re-run all jobs together.")
    highest_beta(plan["version"], [])
    if not 1 <= plan["number"] <= 65535:
        raise ValueError("Invalid Beta number")
    label = f"{plan['version']}-beta.{plan['number']}"
    if env["DRY_RUN"] == "false" and (
            env.get("EXPECTED_SOURCE_SHA") != plan["sha"] or env.get("EXPECTED_TAG") != "v" + label):
        raise ValueError("Confirm the exact source SHA and Beta tag")
    return label


def make_plan():
    env = os.environ
    target = release_repository()
    print(f"Release repository: {target}")
    if not api("/branches?per_page=1"):
        if env["DRY_RUN"] == "false":
            raise ValueError("Initialize the release repository with a README first")
        print("Empty destination. Add an initial commit before publishing.")
    version = env["VERSION"]
    number = next_beta(version, tags())
    body = notes(Path("CHANGELOG.md").read_text(encoding="utf-8"),
                 env.get("COMMENT", ""), env["GITHUB_SHA"]).encode()
    plan = dict(version=version, number=number, sha=env["GITHUB_SHA"], target=target,
                attempt=env["GITHUB_RUN_ATTEMPT"], notes=digest(body))
    label = validate(plan)
    (Path(env["RUNNER_TEMP"]) / NOTES).write_bytes(body)
    output("plan", json.dumps(plan))
    output("sha", plan["sha"])
    output("label", label)
    output("number", number)
    print(f"Planned v{label} from {plan['sha']}")


def metadata(plan, platform, name, data):
    if not data:
        raise ValueError(f"Empty {name}")
    return dict(platform=platform, name=name, size=len(data), sha256=digest(data),
                sha=plan["sha"], attempt=plan["attempt"], label=validate(plan))


def assemble(plan, root, reports):
    label = validate(plan)
    packages = names(label)
    expected = {"notes": NOTES, **packages}
    if set(root.iterdir()) != {root / key for key in expected}:
        raise ValueError("Expected one directory per input")
    assets = {}
    for key, name in expected.items():
        folder = root / key
        path = folder / name
        if folder.is_symlink() or list(folder.iterdir()) != [path] or path.is_symlink():
            raise ValueError(f"Unexpected contents for {key}")
        data = path.read_bytes()
        if key == "notes":
            if not data or digest(data) != plan["notes"]:
                raise ValueError("Notes changed")
            body = data.decode()
        else:
            if metadata(plan, key, name, data) != reports[key]:
                raise ValueError(f"Package mismatch for {key}")
            assets[name] = data
    assets[SUMS] = "".join(f"{digest(data)}  {name}\n" for name, data in assets.items()).encode()
    return assets, body


def stage(plan, assets, body, folder):
    folder.mkdir()
    for name, data in assets.items():
        (folder / name).write_bytes(data)
    (folder / NOTES).write_bytes(body.encode())
    verify_bundle(plan, folder, assets, body)


def verify_bundle(plan, folder, assets, body):
    packages = list(names(validate(plan)).values())
    if list(assets) != packages + [SUMS] or set(p.name for p in folder.iterdir()) != set(assets) | {NOTES}:
        raise ValueError("Unexpected release files")
    for name, data in {**assets, NOTES: body.encode()}.items():
        if not data or (folder / name).read_bytes() != data:
            raise ValueError(f"Invalid staged file: {name}")
    for name, line in zip(packages, assets[SUMS].splitlines(keepends=True), strict=True):
        if line != f"{digest((folder / name).read_bytes())}  {name}\n".encode():
            raise ValueError("Invalid checksum manifest")


def check_asset(asset, name, data):
    if (not asset.get("id") or asset["name"] != name or asset["state"] != "uploaded"
            or asset["size"] != len(data) or asset["digest"] != "sha256:" + digest(data)):
        raise RuntimeError(f"Invalid release asset: {name}")
    return asset["id"]


def publish(plan, assets, body):
    label = validate(plan)
    if os.environ["DRY_RUN"] != "false" or not os.environ.get("RELEASE_TOKEN", "").strip():
        raise ValueError("Publication requires RELEASE_TOKEN and explicit release mode")
    tag = "v" + label
    target_sha = api("/commits?per_page=1")[0]["sha"]
    if next_beta(plan["version"], tags()) != plan["number"]:
        raise ValueError("Release tags changed during build")
    api("/git/refs", "POST", {"ref": f"refs/tags/{tag}", "sha": target_sha})
    draft = api("/releases", "POST", {
        "tag_name": tag, "name": f"Projector Control {tag}", "body": body,
        "draft": True, "prerelease": True, "make_latest": "false",
    })
    path = f"/releases/{draft['id']}"
    if (not draft["draft"] or not draft["prerelease"] or draft["tag_name"] != tag
            or draft["body"] != body):
        raise RuntimeError("Unexpected draft")
    ids = {}
    for name, data in assets.items():
        asset = api(f"{path}/assets?name={name}", "POST", data)
        ids[name] = check_asset(asset, name, data)
    listing = api(path + "/assets?per_page=100")
    if len(listing) != 3 or len(set(ids.values())) != 3 or {a["name"] for a in listing} != set(ids):
        raise RuntimeError("Unexpected release assets")
    for asset in listing:
        name = asset["name"]
        if check_asset(asset, name, assets[name]) != ids[name]:
            raise RuntimeError("Release asset replaced")
    if (highest_beta(plan["version"], tags()) != plan["number"]
            or api(f"/git/ref/tags/{tag}")["object"]["sha"] != target_sha):
        raise RuntimeError("Release tag changed")
    try:
        release = api(path, "PATCH", {"draft": False, "prerelease": True, "make_latest": "false"})
    except RuntimeError:
        release = api(path)
    if (release["draft"] or not release["prerelease"] or release["tag_name"] != tag
            or release["id"] != draft["id"] or release["body"] != body or not release["html_url"]):
        raise RuntimeError("Could not confirm prerelease")
    return release["html_url"]


def main():
    env = os.environ
    release_repository()
    if env.get("GITHUB_REF") != "refs/heads/main":
        raise ValueError("Expected main")
    mode = sys.argv[1]
    if mode == "plan":
        return make_plan()
    if mode == "publish" and env["DRY_RUN"] != "false":
        raise ValueError("Publication disabled")
    plan = json.loads(env["PLAN"])
    label = validate(plan)
    if mode == "checkout":
        if subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip() != plan["sha"]:
            raise ValueError("Wrong checkout")
        return
    if mode in ("windows", "macos"):
        name = names(label)[mode]
        path = Path("installer/output" if mode == "windows" else "dist", name)
        output("report", json.dumps(metadata(plan, mode, name, path.read_bytes())))
        output("path", path.as_posix())
        return
    if mode == "summary":
        with open(env["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as stream:
            print(f"### Dry run v{label}\n\nRepository: {plan['target']}  \nSource: {plan['sha']}", file=stream)
            print("\nMac signature verified by codesign. Developer ID and notarization unconfirmed.\n", file=stream)
            for path in sorted(Path("bundle").iterdir()):
                data = path.read_bytes()
                print(f"- {path.name} ({len(data)} bytes) SHA-256 {digest(data)}", file=stream)
            print(f"\n[Download bundle]({env['ARTIFACT_URL']})", file=stream)
        return
    reports = {key: json.loads(env[key.upper()]) for key in names(label)}
    assets, body = assemble(plan, Path("inputs"), reports)
    if mode == "assemble":
        stage(plan, assets, body, Path("bundle"))
    elif mode == "publish":
        verify_bundle(plan, Path("bundle"), assets, body)
        try:
            print(publish(plan, assets, body))
        except Exception:
            print(f"Inspect v{label}, drafts and assets in {plan['target']} before any retry.")
            raise
    else:
        raise ValueError("Unknown command")


if __name__ == "__main__":
    main()

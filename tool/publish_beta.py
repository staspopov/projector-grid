"""Plan or publish a Windows prerelease. Run from the source checkout."""
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import shutil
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
    if os.environ.get("DRY_RUN") == "false":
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


def publish(version, number, body, installer):
    if next_beta(version, tags()) != number:
        raise ValueError("Release tags changed during build. Run again.")
    tag = f"v{version}-beta.{number}"
    content = installer.read_bytes()
    if not content or hashlib.sha256(content).hexdigest() != os.environ["INSTALLER_SHA256"]:
        raise ValueError("Installer missing or changed")
    # Reserve the exact tag atomically. Never reuse a tag after a partial failure.
    target_sha = api("/commits?per_page=1")[0]["sha"]
    api("/git/refs", "POST", {"ref": f"refs/tags/{tag}", "sha": target_sha})
    draft = api("/releases", "POST", {
        "tag_name": tag, "name": f"Projector Control {tag}", "body": body,
        "draft": True, "prerelease": True, "make_latest": "false",
    })
    path = f"/releases/{draft['id']}"
    asset = api(f"{path}/assets?name={installer.name}", "POST", content)
    if (asset["state"] != "uploaded" or asset["size"] != len(content)
            or asset["name"] != installer.name
            or asset["digest"] != "sha256:" + os.environ["INSTALLER_SHA256"]):
        raise RuntimeError("Uploaded asset verification failed")
    assets = api(path + "/assets")
    if (len(assets) != 1 or assets[0]["id"] != asset["id"]
            or highest_beta(version, tags()) != number):
        raise RuntimeError("Release changed. Review the draft.")
    release = api(path, "PATCH", {"draft": False, "prerelease": True, "make_latest": "false"})
    print(release["html_url"])


def stage_artifact(installer, temp, expected, sha, summary):
    folder = temp / "beta-artifact"
    folder.mkdir()
    copy = folder / installer.name
    shutil.copyfile(installer, copy)
    notes_file = folder / "beta-notes.md"
    shutil.copyfile(temp / notes_file.name, notes_file)
    digest = hashlib.sha256(copy.read_bytes()).hexdigest()
    if not copy.stat().st_size or not notes_file.stat().st_size or digest != expected:
        raise ValueError("Incomplete artifact or installer checksum mismatch")
    (folder / "SHA256SUMS.txt").write_text(
        f"{digest}  {copy.name}\n", encoding="utf-8", newline="\n")
    with summary.open("a", encoding="utf-8") as output:
        print(f"### Dry run: {copy.name}\n\nRepository: {release_repository()}\n\nSource: {sha}\n\nSHA-256: {digest}", file=output)


def main():
    env = os.environ
    target = release_repository()
    if env.get("GITHUB_REF") != "refs/heads/main":
        raise ValueError("Expected main")
    dry = env.get("DRY_RUN") != "false"
    if not dry and not env.get("RELEASE_TOKEN", "").strip():
        raise ValueError("Missing RELEASE_TOKEN")
    version = env["VERSION"]
    mode = sys.argv[1]
    if mode == "plan":
        print(f"Release repository: {target}")
        if not api("/branches?per_page=1"):
            if not dry:
                raise ValueError("Initialize the release repository with a README first")
            print("::warning::Empty release repository. Add an initial commit before publishing.")
        number = next_beta(version, tags())
        body = notes(Path("CHANGELOG.md").read_text(encoding="utf-8"),
                     env.get("COMMENT", ""), env["GITHUB_SHA"])
        Path(env["RUNNER_TEMP"], "beta-notes.md").write_text(body, encoding="utf-8")
        with open(env["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
            print(f"number={number}", file=output)
        print(f"Planned v{version}-beta.{number}")
    elif mode == "artifact" and dry:
        number = int(env["BETA_NUMBER"])
        stage_artifact(Path(f"installer/output/ProjectorControl_Setup_{version}-beta.{number}.exe"),
                       Path(env["RUNNER_TEMP"]), env["INSTALLER_SHA256"],
                       env["GITHUB_SHA"], Path(env["GITHUB_STEP_SUMMARY"]))
    elif mode == "publish" and not dry:
        number = int(env["BETA_NUMBER"])
        body = Path(env["RUNNER_TEMP"], "beta-notes.md").read_text(encoding="utf-8")
        publish(version, number, body,
                Path(f"installer/output/ProjectorControl_Setup_{version}-beta.{number}.exe"))
    else:
        raise ValueError("Publication disabled")


if __name__ == "__main__":
    main()

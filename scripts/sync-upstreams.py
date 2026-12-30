"""Refresh review pins from GitHub metadata and print a comparison summary."""

import json
from pathlib import Path
import re
import subprocess
from urllib.parse import quote


REFERENCES = (
    "ublue-os/bazzite",
    "CachyOS/PKGBUILDs",
    "CachyOS/linux-cachyos",
    "CachyOS/proton-cachyos",
)
BASE = "softwarecorporation/alpenglow"
PINS = Path(__file__).resolve().parents[1] / "upstream.json"


def api(endpoint, *options):
    return json.loads(subprocess.check_output(["gh", "api", endpoint, *options]))


def commit(repo, ref):
    sha = api(f"repos/{repo}/commits/{quote(ref, safe='')}")["sha"]
    if not re.fullmatch(r"[0-9a-f]{40}", sha):
        raise ValueError(f"Invalid commit for {repo}")
    return sha


def release():
    # /latest excludes prereleases. Publication time can differ from tag order.
    pages = api(f"repos/{BASE}/releases?per_page=100", "--paginate", "--slurp")
    published = (r for page in pages for r in page if not r["draft"])
    tag = max(published, key=lambda r: r["published_at"])["tag_name"]
    # Resolve annotated tags to commits, not tag objects or target branches.
    return {"sha": commit(BASE, f"refs/tags/{tag}"), "tag": tag}


def sync(path):
    old = json.loads(path.read_text())
    new = {repo: {"sha": commit(repo, "HEAD")} for repo in REFERENCES}
    new[BASE] = release()
    if old.keys() != new.keys():
        raise ValueError("Unexpected upstream list")
    # A source tag can be ahead of the published images during a release build.
    tags = [entry[BASE]["tag"] for entry in (old, new)]
    if all(re.fullmatch(r"v\d+\.\d+\.\d+", tag) for tag in tags):
        current, candidate = (tuple(map(int, tag[1:].split("."))) for tag in tags)
        if candidate < current:
            new[BASE] = old[BASE]
    if old == new:
        return ""

    lines = ["Only upstream.json changes. Review and adopt code separately."]
    for title, repos in [("Alpenglow release", (BASE,)), ("Reference only", REFERENCES)]:
        changed = [repo for repo in repos if old[repo] != new[repo]]
        if changed:
            lines.extend(["", f"## {title}"])
        for repo in changed:
            before, after = old[repo]["sha"], new[repo]["sha"]
            url = f"https://github.com/{repo}"
            line = f"- [{repo}: {before[:12]} → {after[:12]}]({url}/compare/{before}...{after})"
            if repo == BASE:
                tag = quote(new[repo]["tag"], safe="")
                line += f" ([release {tag}]({url}/releases/tag/{tag}))"
            lines.append(line)
    path.write_text(json.dumps(new, indent=2) + "\n")
    return "\n".join(lines)


if __name__ == "__main__":
    body = sync(PINS)
    if body:
        print(body)

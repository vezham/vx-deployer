"""Select the highest published version strictly older than the candidate."""
import os
from pathlib import Path
import re
import subprocess
import time


def previous(tags, version, prefix):
    pattern = r"[0-9]+\.[0-9]+\.[0-9]+"
    if not re.fullmatch(pattern, version) or not re.fullmatch(r"[\w./-]*", prefix):
        raise ValueError("Invalid version or tag prefix")
    def key(value):
        return tuple(map(int, value.split(".")))
    versions = [tag[len(prefix):] for tag in tags if tag.startswith(prefix)
                and re.fullmatch(pattern, tag[len(prefix):])]
    return max((v for v in versions if key(v) < key(version)), key=key)


def published():
    for attempt in range(3):
        try:
            return subprocess.check_output([
                "gh", "api", "--paginate", "repos/{owner}/{repo}/releases?per_page=100",
                "--jq", ".[] | select(.draft == false and .published_at != null) | .tag_name"
            ], text=True, timeout=90).splitlines()
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            if attempt == 2:
                raise
            time.sleep(5 * (attempt + 1))


if __name__ == "__main__":
    prefix = os.environ["TAG_PREFIX"]
    version = previous(published(), os.environ["VERSION"], prefix)
    tag = prefix + version
    sha = subprocess.check_output(["git", "rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}"], text=True).strip()
    path = Path(os.environ["RUNNER_TEMP"]) / "vx-baseline"
    subprocess.run(["git", "worktree", "add", "--detach", str(path), sha], check=True)
    print(f"Comparing {tag} ({sha}) with {os.environ['GITHUB_SHA']}")
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print(f"path={path}\nversion={version}\nsha={sha}", file=output)

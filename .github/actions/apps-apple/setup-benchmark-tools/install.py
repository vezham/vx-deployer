"""Install the requested Apple tools from a digest-pinned Vezham release."""
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile
import json
import os
import re
import subprocess
import sys

FILES = ("apple_baseline.py", "apple_suite.py", "vxbenchmark.py")
DISTRIBUTION = (
    "build-dmg.sh", "check-mac.sh", "common.zsh", "dmg/dmg-background.tiff", "dmg/dmg.py",
    "generate-appcast.py", "install-mac.sh", "publish-mac.sh", "release-mac.sh",
)


def install(lock, cache, kind="benchmark"):
    files = {"benchmark": FILES, "distribution": DISTRIBUTION}[kind]
    spec = json.loads(lock.read_bytes())
    version, digest = spec["version"], spec["sha256"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or not re.fullmatch("[a-f0-9]{64}", digest):
        raise ValueError("Expected a release version and lowercase SHA-256 digest")
    asset = f"vx-apple-{kind}-tools-{version}.zip"
    url = f"https://github.com/vezham/vx-apple-pkgs/releases/download/{version}/{asset}"
    dest = cache / digest
    if dest.is_symlink():
        raise ValueError("Unexpected symlink in Apple tools cache")
    dest.mkdir(mode=0o700, parents=True, exist_ok=True)
    archive = dest / asset
    with TemporaryDirectory(dir=dest) as work:
        staged = Path(work) / asset
        if archive.is_symlink() or not archive.is_file() or sha256(archive.read_bytes()).hexdigest() != digest:
            subprocess.run(["curl", "-fsSL", "--proto", "=https", "--retry", "3",
                            "--connect-timeout", "15", "--max-time", "90",
                            "--output", str(staged), url], check=True)
            if sha256(staged.read_bytes()).hexdigest() != digest:
                raise ValueError(f"Checksum mismatch for {asset}")
            staged.replace(archive)
        with ZipFile(archive) as bundle:
            if sorted(bundle.namelist()) != sorted(files):
                raise ValueError(f"Unexpected {kind} archive contents")
            # Never execute a stale or modified copy from an earlier run.
            for name in files:
                source = bundle.read(name)
                if name.endswith(".py"):
                    compile(source, name, "exec")
                target = dest / name
                if target.parent.is_symlink():
                    raise ValueError("Unexpected symlink in Apple tools cache")
                target.parent.mkdir(exist_ok=True)
                if target.is_symlink() or not target.is_file() or target.read_bytes() != source:
                    file = Path(work) / name
                    file.parent.mkdir(exist_ok=True)
                    file.write_bytes(source)
                    file.replace(target)
                if name.endswith(".sh"):
                    target.chmod(0o755)
    return dest.resolve()


if __name__ == "__main__":
    kind = sys.argv[2] if len(sys.argv) > 2 else "benchmark"
    cache = os.getenv(f"VX_{kind.upper()}_CACHE") or Path.home() / f".cache/vezham/apple-{kind}s"
    print(install(Path(sys.argv[1]), Path(cache), kind))

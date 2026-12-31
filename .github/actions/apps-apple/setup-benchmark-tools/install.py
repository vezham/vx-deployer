"""Install only the three Python helpers from a digest-pinned Vezham release."""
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


def install(lock, cache):
    spec = json.loads(lock.read_bytes())
    version, digest = spec["version"], spec["sha256"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version) or not re.fullmatch("[a-f0-9]{64}", digest):
        raise ValueError("Expected a release version and lowercase SHA-256 digest")
    asset = f"vx-apple-benchmark-tools-{version}.zip"
    url = f"https://github.com/vezham/vx-apple-pkgs/releases/download/{version}/{asset}"
    dest = cache / digest
    dest.mkdir(mode=0o700, parents=True, exist_ok=True)
    archive = dest / asset
    with TemporaryDirectory(dir=dest) as work:
        staged = Path(work) / asset
        if not archive.is_file() or sha256(archive.read_bytes()).hexdigest() != digest:
            subprocess.run(["curl", "-fsSL", "--proto", "=https", "--retry", "3",
                            "--connect-timeout", "15", "--max-time", "90",
                            "--output", str(staged), url], check=True)
            if sha256(staged.read_bytes()).hexdigest() != digest:
                raise ValueError(f"Checksum mismatch for {asset}")
            staged.replace(archive)
        with ZipFile(archive) as bundle:
            if sorted(bundle.namelist()) != list(FILES):
                raise ValueError("Unexpected benchmark archive contents")
            # Never execute a stale or modified copy from an earlier run.
            for name in FILES:
                source = bundle.read(name)
                compile(source, name, "exec")
                target = dest / name
                if target.is_symlink() or not target.is_file() or target.read_bytes() != source:
                    file = Path(work) / name
                    file.write_bytes(source)
                    file.replace(target)
    return dest.resolve()


if __name__ == "__main__":
    cache = os.getenv("VX_BENCHMARK_CACHE") or Path.home() / ".cache/vezham/apple-benchmarks"
    print(install(Path(sys.argv[1]), Path(cache)))

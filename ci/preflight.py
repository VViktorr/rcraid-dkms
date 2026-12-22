"""Resolve the pinned Hades linux build graph, verify downloads, seed LibreELEC."""
import concurrent.futures
import hashlib
import os
from pathlib import Path
import re
import subprocess as sp
import tempfile

RPM = "raidxpert2-9.3.3_00302-1.x86_64.rpm"
AMD = "DesktopECHO/rcraid-nvme/7ef6506b1dc6427ea9a1eabff5c83dd84e10c3fc/" + RPM
GIT = {
    "linux": ("torvalds/linux", "0c2bc7e77f8a46125d6da37a048612fe7dd4be24"),
    "e2fsprogs": ("tytso/e2fsprogs", "f3c16ef21a2e8ef762e995033e53f60225f503c4"),
}
CACHE = Path("../downloads")
REPORT = Path("../report")
QUERY = r"""
. config/options "$1"
dep=PKG_DEPENDS_${2^^}
printf '%s|%s|%s|%s|%s|%s|%s' "$PKG_NAME" "$PKG_URL" "$PKG_SHA256" "$PKG_SOURCE_NAME" "$PKG_DEPENDS_UNPACK" "${!dep}" "$PKG_DIR"
"""


def graph():
    seen, todo, result = set(), ["linux"], {}
    while todo:
        node = todo.pop()
        if node in seen:
            continue
        seen.add(node)
        name, _, mode = node.partition(":")
        data = sp.check_output(["bash", "-c", QUERY, "_", name, mode or "target"], text=True)
        pkg, url, sha, filename, unpack, deps, directory = data.split("|")
        if pkg != name:
            raise ValueError(f"Unknown dependency {node}")
        todo.extend(p + ":unpack" for p in unpack.split())
        todo.extend(deps.split())
        if not url:
            continue
        if not re.fullmatch("[0-9a-f]{64}", sha) or not filename or Path(filename).name != filename:
            raise ValueError(f"Unpinned archive {name}")
        url = re.sub(r"^https://ftpmirror\.gnu\.org/(gnu/)?", "https://ftp.gnu.org/gnu/", url)
        result[name] = (url, sha, filename, Path(directory) / "package.mk")
    result["AMD"] = ("https://raw.githubusercontent.com/" + AMD,
                     "b6fe356b8ab56dda8d7334fd090831247505022e59e963c889d4b5db9b54de08", RPM, None)
    if len(result) != 76:
        raise ValueError(f"Unexpected dependency graph: {len(result)} archives")
    return result


def mirrors(name, url, f):
    extra = {
        "libdrm": ["https://sources.buildroot.net/libdrm/" + f,
                   "https://deb.debian.org/debian/pool/main/libd/libdrm/libdrm_2.4.134.orig.tar.xz"],
        "keyutils": ["https://sources.buildroot.net/keyutils/" + f,
                     "https://deb.debian.org/debian/pool/main/k/keyutils/keyutils_1.6.3.orig.tar.gz"],
        "configtools": [url.replace("git.savannah.gnu.org", "cgit.git.savannah.gnu.org")],
    }.get(name, [])
    if url.startswith("https://ftp.gnu.org/gnu/"):
        extra.append(url.replace("ftp.gnu.org", "mirrors.kernel.org"))
    yield from extra
    yield url
    if name == "AMD":
        yield "https://github.com/DesktopECHO/rcraid-nvme/raw/" + AMD.split("/", 2)[2]
    else:
        yield f"https://sources.libreelec.tv/mirror/{name}/{f}"
        yield f"https://sources.buildroot.net/{name}/{f}"
        yield f"https://distfiles.macports.org/{name}/{f}"


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def from_git(name, output, recipe, expected):
    # A Git archive has different compression and headers. Verify its source
    # by the exact upstream object ID, never by trusting a downloaded tarball.
    repo, commit = GIT[name]
    with tempfile.TemporaryDirectory() as tmp:
        def git(*args):
            return sp.check_output(["git", "-C", tmp, *args], timeout=900, text=True).strip()
        git("init", "-q")
        git("-c", "fetch.fsckObjects=true", "fetch", "--no-tags", "--depth=1",
            f"https://github.com/{repo}.git", commit)
        if git("rev-parse", "FETCH_HEAD^{commit}") != commit:
            raise ValueError("Wrong Git commit")
        git("archive", "--format=tar.gz", "--prefix=source/", "-o", str(output.resolve()), commit)
    actual = digest(output)
    original = recipe.read_text()
    if original.count(expected) != 1:
        raise ValueError(f"Unexpected recipe for {name}")
    recipe.write_text(original.replace(expected, actual))
    return actual, f"git:{repo}@{commit}"


def obtain(item):
    name, (url, sha, f, recipe) = item
    cached = CACHE / sha
    target = Path("sources") / name / f if recipe else Path("..") / f
    target.parent.mkdir(parents=True, exist_ok=True)
    target.unlink(missing_ok=True)
    if name in {"configtools", "libpciaccess", "util-macros"}:
        bundled = Path(__file__).resolve().parent / "vendor" / f
        if digest(bundled) != sha:
            raise ValueError(f"Bundled {name} SHA-256 mismatch")
        os.link(bundled, target)
        source = "repository:ci/vendor/" + f
    else:
        source = "cache"
    if not target.exists() and (not cached.is_file() or digest(cached) != sha):
        cached.unlink(missing_ok=True)
        tmp = CACHE / (sha + ".part")
        for remote in dict.fromkeys(mirrors(name, url, f)):
            proc = sp.run(["curl", "-fsSL", "--proto", "=https", "--retry", "2",
                           "--retry-max-time", "90", "--connect-timeout", "12",
                           "--max-time", "600", "--speed-limit", "1024", "--speed-time", "45",
                           "-o", str(tmp), remote])
            if proc.returncode == 0 and digest(tmp) == sha:
                tmp.replace(cached)
                source = remote
                break
            print(f"Rejected {remote}", flush=True)
            tmp.unlink(missing_ok=True)
        else:
            if name not in GIT:
                raise RuntimeError(f"No verified source for {name}")
            sha, source = from_git(name, target, recipe, sha)
    if not target.exists():
        os.link(cached, target)
    if recipe:
        Path(str(target) + ".sha256").write_text(sha + "\n")
        Path(str(target) + ".url").write_text(url + "\n")
    return f"{name}\t{sha}\t{source}"


if __name__ == "__main__":
    os.environ.update(PROJECT="Generic", DEVICE="Generic", ARCH="x86_64")
    CACHE.mkdir(exist_ok=True)
    REPORT.mkdir(exist_ok=True)
    packages = graph()
    failed = []
    with (REPORT / "sources.tsv").open("w") as log, concurrent.futures.ThreadPoolExecutor(5) as pool:
        tasks = {pool.submit(obtain, item): item[0] for item in packages.items()}
        for future in concurrent.futures.as_completed(tasks):
            try:
                line = future.result()
            except Exception as exc:
                failed.append(tasks[future])
                line = f"{tasks[future]}\tFAILED\t{exc}"
            print(line, file=log, flush=True)
            print(line, flush=True)
    if failed:
        raise SystemExit("Failed dependencies: " + ", ".join(failed))

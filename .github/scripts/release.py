"""Publish tested CPack artifacts and retire only this branch's older prereleases."""

import json
import os
from pathlib import Path
import re
import subprocess
from urllib.parse import quote


VERSION = r"[0-9]+\.[0-9]+\.[0-9]+"


def gh(*args):
    return subprocess.check_output(["gh", *args], text=True)


def packages(root):
    # CPack derives the source archive name from the configured PROJECT_VERSION.
    sources = list(root.glob("ThreadPool-*-src.tar.gz"))
    if len(sources) != 1 or not (match := re.fullmatch(rf"ThreadPool-({VERSION})-src\.tar\.gz", sources[0].name)):
        raise ValueError("Expected one versioned CPack source archive")
    version = match[1]
    assets = []
    for platform, extensions in [
        ("src", ["tar.gz", "zip"]),
        ("Linux-gcc-*-*", ["tar.gz", "deb", "rpm"]),
        ("Linux-clang-*-*", ["tar.gz", "deb", "rpm"]),
        ("Darwin-*", ["tar.gz"]),
        ("Windows-*", ["zip"]),
    ]:
        for ext in extensions:
            pattern = f"ThreadPool-{version}-{platform}.{ext}"
            files = list(root.glob(pattern))
            if len(files) != 1 or not files[0].stat().st_size:
                raise ValueError(f"Expected one nonempty package matching {pattern}")
            assets.append(str(files[0]))
    return version, assets


def channel(branch):
    if branch == "main":
        return "", 0
    if branch == "develop":
        return "-develop", 5
    if branch.startswith("feature/"):
        slug = re.sub("[^a-z0-9-]+", "-", branch[8:].lower())[:80].strip("-")
        return f"-feature.{slug or 'branch'}", 1
    raise ValueError(f"Unsupported release branch: {branch}")


def marker(branch):
    # Two distinct branch names can normalize to the same tag slug.
    return f"<!-- the-pool branch={quote(branch, safe='')} -->"


def notes(repo, branch, sha, tag):
    return f"""{marker(branch)}
Built from `{branch.replace('`', '%60')}` at `{sha}`.

### Installation with CMake FetchContent

```cmake
include(FetchContent)
FetchContent_Declare(
    ThreadPool
    GIT_REPOSITORY https://github.com/{repo}.git
    GIT_TAG {tag}
)
FetchContent_MakeAvailable(ThreadPool)
target_link_libraries(your_target PRIVATE ThreadPool::threadpool)
```

Linux packages include GCC and Clang builds (.tar.gz, .deb, .rpm).
macOS uses .tar.gz and Windows uses .zip. Source archives include both formats."""


def tag_commit(repo, tag):
    refs = json.loads(gh("api", f"repos/{repo}/git/matching-refs/tags/{tag}"))
    return next((ref["object"]["sha"] for ref in refs if ref["ref"] == f"refs/tags/{tag}"), None)


def stable_flags(version, releases):
    # Matrix jobs can finish out of push order. Keep Latest on the highest version.
    current = tuple(map(int, version.split(".")))
    for name, release in releases.items():
        if not release["draft"] and not release["prerelease"] and re.fullmatch(rf"v{VERSION}", name):
            if tuple(map(int, name[1:].split("."))) > current:
                return ["--latest=false"]
    return ["--latest"]


def managed(release, branch, prerelease):
    return (not release["draft"] and release["prerelease"] == prerelease
            and (release["body"] or "").startswith(marker(branch)))


def publish(root, repo, branch, sha, run):
    suffix, keep = channel(branch)
    version, assets = packages(root)
    tag = f"v{version}{suffix}.{run}" if keep else f"v{version}"
    pages = json.loads(gh("api", f"repos/{repo}/releases?per_page=100", "--paginate", "--slurp"))
    releases = {r["tag_name"]: r for page in pages for r in page}
    previous = []
    if keep:
        pattern = re.compile(rf"v{VERSION}{re.escape(suffix)}\.([0-9]+)")
        for name, release in releases.items():
            match = pattern.fullmatch(name)
            if match and managed(release, branch, True):
                previous.append((int(match[1]), name))
        previous.sort(reverse=True)
        # A slow build or a rerun must never displace a newer successful run.
        if len(previous) >= keep and previous[keep - 1][0] > run:
            print(f"Skipping {tag} outside the retention window")
            return

    existing = tag_commit(repo, tag)
    if existing or tag in releases:
        current = releases.get(tag)
        if existing != sha or not current or not managed(current, branch, bool(keep)):
            raise RuntimeError(f"Refusing to overwrite {tag}. Check the release and CMake version.")
        print(f"{tag} already published for {sha}")
    else:
        flags = ["--prerelease", "--latest=false"] if keep else stable_flags(version, releases)
        print(gh("release", "create", tag, "--repo", repo, "--target", sha, "--title", tag,
                 "--notes", notes(repo, branch, sha, tag), *flags, *assets))
        if keep:
            previous.append((run, tag))
            previous.sort(reverse=True)

    # Prune only after publication succeeds. Recheck the tag in case it moved.
    for _, old in previous[keep:]:
        commit = tag_commit(repo, old)
        if not commit or f" at `{commit}`." not in releases[old]["body"]:
            raise RuntimeError(f"Refusing to delete missing or changed tag {old}")
        print(f"Retiring {old}")
        gh("release", "delete", old, "--repo", repo, "--yes", "--cleanup-tag")


if __name__ == "__main__":
    publish(Path("packages"), os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_REF_NAME"],
            os.environ["GITHUB_SHA"], int(os.environ["GITHUB_RUN_NUMBER"]))

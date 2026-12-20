"""Assemble a verified beta as a drag-install image using macOS tools only."""

import datetime
import hashlib
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import stat
from struct import pack
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager


ARTWORK = Path(__file__).with_name("artwork.swift")
VOLUME = "Setka"
W, H, LEFT, RIGHT, Y, ICON = 680, 454, 170, 510, 221, 112


def require(condition, reason):
    if not condition:
        raise SystemExit(reason)


def run(*command):
    return subprocess.run(command, stdout=subprocess.PIPE, check=True).stdout


def fingerprint(app):
    """Include nested resources and executable bits. Refuse links or special files."""
    require(app.is_dir() and not app.is_symlink(), "Expected an unpacked Setka.app")
    result = {}
    for entry in app.rglob("*"):
        mode = entry.lstat().st_mode
        require(stat.S_ISREG(mode) or stat.S_ISDIR(mode), f"Unexpected entry {entry}")
        digest = hashlib.sha256(entry.read_bytes()).digest() if entry.is_file() else None
        result[entry.relative_to(app)] = mode, digest
    run("/usr/bin/codesign", "--verify", "--deep", "--strict", app)
    return result


def background_alias(mount, target):
    """Minimal Mac alias v2. Exclude the host volume, user and source image paths."""
    def dates(path):
        utc = int(path.stat().st_birthtime)
        local = datetime.datetime.fromtimestamp(utc).astimezone()
        mac = utc + 2082844800  # Epoch 1904-01-01
        return mac + int(local.utcoffset().total_seconds()), pack(">Q", mac << 16)

    def tag(number, data):
        return pack(">hH", number, len(data)) + data + bytes(len(data) % 2)

    def unicode_name(name):
        return pack(">H", len(name)) + name.encode("utf-16be")

    volume_date, volume_timestamp = dates(mount)
    file_date, file_timestamp = dates(target)
    body = pack(">hh28pI2shI64pII8xhhI12x", 2, 0, VOLUME.encode(), volume_date,
                b"H+", 5, target.parent.stat().st_ino, target.name.encode(),
                target.stat().st_ino, file_date, -1, -1, 0x4D02)
    body += tag(16, volume_timestamp) + tag(17, file_timestamp)
    body += tag(14, unicode_name(target.name)) + tag(15, unicode_name(VOLUME))
    body += tag(18, b"/" + bytes(target.relative_to(mount)))
    body += tag(19, f"/Volumes/{VOLUME}".encode()) + tag(-1, b"")
    return pack(">4xH", len(body) + 6) + body


def finder_layout(alias):
    """One leaf .DS_Store with six sorted records. No Finder or downloaded template."""
    def record(name, key, kind, value):
        if kind == b"blob":
            value = pack(">I", len(value)) + value
        return pack(">I", len(name)) + name.encode("utf-16be") + key + kind + value

    def plist(key, **data):
        return record(".", key, b"blob", plistlib.dumps(data, fmt=plistlib.FMT_BINARY))

    def icon(name, x):
        return record(name, b"Iloc", b"blob", pack(">IIII", x, Y, 0xffffffff, 0xffff0000))

    records = [
        plist(b"bwsp", WindowBounds="{{180, 130}, {%d, %d}}" % (W, H),
              SidebarWidth=0.0, ShowToolbar=False, ShowSidebar=False, ContainerShowSidebar=False,
              ShowPathbar=False, ShowStatusBar=False, ShowTabView=False),
        plist(b"icvp", backgroundType=2, backgroundImageAlias=alias, arrangeBy="none",
              viewOptionsVersion=1, showIconPreview=True, showItemInfo=False, labelOnBottom=True,
              scrollPositionX=0.0, scrollPositionY=0.0, gridOffsetX=0.0, gridOffsetY=0.0,
              iconSize=float(ICON), textSize=13.0, gridSpacing=100.0),
        record(".", b"vSrn", b"long", pack(">I", 1)),
        record(".", b"vstl", b"type", b"icnv"),
        icon("Applications", RIGHT),
        icon("Setka.app", LEFT),
    ]
    # Offsets relative to byte 4. Low five address bits give log2(block size).
    header = pack(">I4sIII16x", 1, b"Bud1", 2048, 2048, 2048)
    root = pack(">IIIII", 2, 0, len(records), 1, 4096)
    allocator = pack(">IIIII", 3, 0, 2048 | 11, 32 | 5, 4096 | 12) + bytes(253 * 4)
    allocator += pack(">IB4sI", 1, 4, b"DSDB", 1)
    for order in range(32):
        free = 6 <= order <= 10 or 13 <= order <= 30
        allocator += pack(">II", 1, 1 << order) if free else bytes(4)
    leaf = pack(">II", 0, len(records)) + b"".join(records)
    require(len(leaf) <= 4096, "Unexpected Finder record size")
    return (header + root).ljust(2052, b"\0") + allocator.ljust(2048, b"\0") + leaf.ljust(4096, b"\0")


@contextmanager
def attached(image, mount, mode):
    mount.mkdir(exist_ok=True)
    require(not mount.is_mount() and not any(mount.iterdir()), "Expected an empty mount directory")
    try:
        info = run("/usr/bin/hdiutil", "attach", "-nobrowse", "-noautoopen", "-owners", "off",
                   "-mountpoint", mount, "-plist", mode, image)
        mounts = [row["mount-point"] for row in plistlib.loads(info)["system-entities"]
                  if "mount-point" in row]
        require(mounts == [str(mount)] and mount.is_mount(), "Unexpected disk mount")
        yield
    finally:
        # This path exists only inside the private scratch directory for this invocation.
        for retry in range(5):
            if not mount.is_mount():
                break
            if subprocess.call(["/usr/bin/hdiutil", "detach", "-quiet", mount]) == 0:
                break
            time.sleep(1)
        require(not mount.is_mount(), f"Leave scratch intact. Could not detach {mount}")


def assemble(work, app, original, version, build, preview):
    media = work / "media"
    raw, final = work / "work.dmg", work / "verified.dmg"
    run("/usr/bin/swiftc", "-suppress-warnings", ARTWORK, "-o", work / "artwork")
    run(work / "artwork", app, version, build, str(W), str(H), str(LEFT), str(RIGHT),
        str(Y), str(ICON), *(["preview"] if preview else []))
    background = work / "Setka.tiff"
    run("/usr/bin/tiffutil", "-cathidpicheck", "background-1.tiff", "background-2.tiff",
        "-out", background)
    run("/usr/bin/hdiutil", "create", "-size", "48m", "-fs", "HFS+", "-volname", VOLUME,
        "-layout", "NONE", "-nospotlight", "-quiet", raw)
    target = media / ".background" / background.name
    with attached(raw, media, "-readwrite"):
        run("/usr/bin/ditto", "--noextattr", "--norsrc", app, media / app.name)
        (media / "Applications").symlink_to("/Applications")
        target.parent.mkdir()
        shutil.copyfile(background, target)
        alias = background_alias(media, target)
        layout = finder_layout(alias)
        (media / ".DS_Store").write_bytes(layout)
    run("/usr/bin/hdiutil", "convert", raw, "-format", "UDZO", "-quiet", "-o", final)
    run("/usr/bin/hdiutil", "verify", "-quiet", final)
    with attached(final, media, "-readonly"):
        require({f.name for f in media.iterdir() if not f.name.startswith(".")}
                == {"Setka.app", "Applications"}, "Unexpected installation items")
        require(os.readlink(media / "Applications") == "/Applications", "Invalid destination link")
        require((media / ".DS_Store").read_bytes() == layout, "Finder settings changed")
        require(target.read_bytes() == background.read_bytes(), "Background changed")
        (work / "alias").write_bytes(alias)
        run(work / "artwork", "resolve", target)
        require(fingerprint(media / app.name) == original == fingerprint(app),
                "Application contents or permissions changed")
    return final


def main():
    require(len(sys.argv) == 3, "Usage: build-dmg.sh /abs/Setka.app /abs/Setka-VERSION-beta.BUILD-arm64.dmg")
    app, destination = map(Path, sys.argv[1:])
    require(app.is_absolute() and app.name == "Setka.app" and not app.is_symlink(),
            "Pass the absolute path of a staged Setka.app")
    app = app.resolve()
    require(app.parent not in (Path("/Applications"), Path.home() / "Applications"),
            "Build from the staged application")
    original = fingerprint(app)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
    require(info["CFBundleIdentifier"] == "ru.setka.app" and info["SetkaBuildStage"] == "beta"
            and info["LSMinimumSystemVersion"] == "26.0" and re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version)
            and re.fullmatch(r"[1-9][0-9]*", build), "Unexpected beta or minimum macOS")
    for binary in ("Setka", "setka-cli"):
        require(run("/usr/bin/lipo", "-archs", app / "Contents/MacOS" / binary).strip() == b"arm64",
                f"Expected arm64 {binary}")
    expected = f"Setka-{version}-beta.{build}-arm64.dmg"
    require(destination.name == expected, f"Expected {expected}")
    preview = Path(os.environ["SETKA_DMG_PREVIEW"]) if os.environ.get("SETKA_DMG_PREVIEW") else None
    if preview:
        require(preview.suffix == ".png", "Expected a PNG path for the preview")
    for output in filter(None, [destination, preview]):
        require(output.is_absolute() and output.parent.is_dir() and not os.path.lexists(output)
                and app not in output.resolve().parents, f"Invalid or existing output {output}")

    work = Path(tempfile.mkdtemp(prefix="setka-dmg.", dir="/private/tmp"))
    try:
        os.chdir(work)
        final = assemble(work, app, original, version, build, preview)
        if preview:
            with preview.open("xb") as target:
                target.write((work / "preview.png").read_bytes())
        with destination.open("xb") as target:
            target.write(final.read_bytes())
        require(destination.read_bytes() == final.read_bytes(), "Output copy mismatch")
        print(f"{destination}  {len(original)} entries verified, SHA-256 {hashlib.sha256(final.read_bytes()).hexdigest()}")
    finally:
        os.chdir("/")
        if not (work / "media").is_mount():
            shutil.rmtree(work)
        else:
            print(f"Mounted image left intact at {work}", file=sys.stderr)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    main()

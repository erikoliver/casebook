# SPDX-FileCopyrightText: (C) 2026 Erik Oliver
# SPDX-License-Identifier: Apache-2.0

"""Check Casebook's local Git history, index, synchronized app folder and optional Mac release.

Run with a full clone. This checks file boundaries, not the provenance of text in
source code, compiled instructions or assets hidden inside arbitrary containers.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
LEGACY_PATTERNS = {"ObjectAndEdgePatterns.txt", "SupplementalObjectPatterns.txt",
            "InteriorPatterns.txt", "CorrectionPatterns.txt"}
AIDS = {f"recognition_aids/{name}" for name in LEGACY_PATTERNS | {"CellProfiles.txt", "BrightnessProfiles.txt", "DirectionProfiles.txt", "README.md"}}
CATALOG = "Casebook/Assets.xcassets/"
ICONS = CATALOG + "AppIcon.appiconset/"
GALLERY = "docs/examples/EF9A40EC-1195-4923-8F25-120794C299BD.json"
# Pin the whole icon set (including palette.json) and the HTML/JS gallery together.
# After reviewing a replacement, move the current digest into the history set.
ARTWORK = "65ee1b3a5f1ef6fc3cc350465287ba04709648e5005a5263b0067a2ebb32be5a"
PAST_ARTWORK = {
    "d6d76939f6fb2edb16534cb4ca830d88067c586a67a7da644dec133d8435d1f3",
    "3fbecdab1c7188fa1977b4a291bc142c85229f625d52afa34d027e908ecae37f",
    "a0306a9e63f786bd0caaa61193291e7612c2a593a8884ca230f964dc6141a266",
    "dd8b793a22f5f666c611e29dbac409307ca173ef7085b2147215210d5e559c07",
}
# Keep the reviewed gallery hashes for history, including the puzzle-only version.
REVIEWED = {
    GALLERY: {"ae030f10ea63468ed3f4c9a1941fb747f858080a258dcd65b10f078b4771a004",
              "02f6866bd2b78e37d2f855854d96e5aa35e4afe307ca1cd0603037eaea057cea",
              "a134211ce5ef16386b473ec8c712324d5b858e91989065063fd9fbbc1ec8eb71",
              "4aa18891a5101b35c3c3cd7b8454e772e7b3c28c7d451f9e2086e5854aa3e3a0",
              "f15149c6df7ec437ae0e35d47aab87c6323192e14bf1329541a2c9930d9958e7"},
    CATALOG + "Contents.json": {"024743a8a079a91e13f392b07559d0405d348a394d16e7976289123294eba1a2"},
    ICONS + "Contents.json": {"0441c05fd56ebb39066957713d793264aca02cbd936483845b6f1be0acd311d8"},
    ICONS + "Casebook.png": {"c89d781e62fbe0718fb2c19c32a553f61b179c3e0194daae6df9b3da5a2b41bc"},
    ICONS + "mac-16.png": {"b73d7f671e2927ef007058bfd3c0e360c69972923c20a07541150448cb029176"},
    ICONS + "mac-32.png": {"b7fc1e80b4ce8b0ecc7508c0dc8694561d14b98e4b63d19b9880da03041e0be5"},
    ICONS + "mac-64.png": {"47e13687776767d98ebabfac0ad0a0a8142bf0b0e4988ee1cbc1d8d1c96f73fc"},
    ICONS + "mac-128.png": {"7c98890d3d129679aa7b3dc4df8a68f35fc2e8d0e576f8d1e501e33a8a9ff285"},
    ICONS + "mac-256.png": {"fff20753ae623bf2bfc0a2bdc937bc05011a4b13f38fe287dbaeb882068fc506"},
    ICONS + "mac-512.png": {"3235b9414c6bcb7f036c2e1a2365b15bc7e77b1b367237264bb749f91a78be5e"},
}
REVIEWED[ICONS + "mac-1024.png"] = REVIEWED[ICONS + "Casebook.png"]
MODEL = "Casebook/RoomDivider.mlpackage/"
MODEL_FILES = {
    "Manifest.json": "2cf4f440078023d69dbb732fbe6a377b7d63a5064596d4e0f0b7a50730aa15c9",
    "Data/com.apple.CoreML/model.mlmodel": "9bb5acdac72c0212a3a846c7a8e6d42e8481ead5b44fac4166cf65c3d763d1ea",
    "Data/com.apple.CoreML/weights/weight.bin": "f356c2153af828dce34def08a2cfc374a58395dbce6c7e8429cee179c40aaa24",
}
OCCUPANCY = "Casebook/CellOccupancy.mlpackage/"
OCCUPANCY_FILES = {
    "Manifest.json": "11b6cf6146d26363792746a58274815583f5f934207e71ca9e3149e01a704083",
    "Data/com.apple.CoreML/model.mlmodel": "eac0953a8b43f8910af76747ca1e348923fd86fc6f8db0541990480c6f8b0bf5",
    "Data/com.apple.CoreML/weights/weight.bin": "d61f06d50891aa74c54ab91082d217108cb2d93c324cd7220fc2e7a95651a535",
}
OBJECTS = "Casebook/CellObject.mlpackage/"
OBJECT_FILES = {
    "Data/com.apple.CoreML/model.mlmodel": "b77c46e9541ee63452231e53160ea5944429b2a1de4795062c8ebf65530c525d",
    "Data/com.apple.CoreML/weights/weight.bin": "dd06463666f1ca4d0e0ab6af20fa7b1b4eaa06852692b4044c5b41e4efdb4bdd",
    "Manifest.json": "ef23120f36250364e9e178542144cab6e7ce6342177812b3fd8d3ec96f0e6b02",
}
# P12 model files may appear in history only. Pin the current packages separately.
P12_FILES = {
    MODEL + "Manifest.json": "b8e033e436e6a805d9c2029df600c9245119c6d3ca2d1acd67618daa0acbf17e",
    MODEL + "Data/com.apple.CoreML/model.mlmodel": "a81a2b3a495fd9afc8fc676d4d826170ff7c563778fba582207405ebb9db6353",
    MODEL + "Data/com.apple.CoreML/weights/weight.bin": "0487a66d88ec0fa99314b068b39984945f900ea8bd67dcba6e3780dbb9e7afda",
    OCCUPANCY + "Manifest.json": "9424f800342b48ca76947ed3711111a7845652e412dd74062a4ee50a858fd99a",
    OCCUPANCY + "Data/com.apple.CoreML/model.mlmodel": "46165981ae430950e4652f89a10b2768a58f793c7e08f8f7eeb452e2f289ba7c",
    OCCUPANCY + "Data/com.apple.CoreML/weights/weight.bin": "4674cbfcef39ef1aff76dac920cb35e3632b4a3965fa4a7d334301060acf5c9f",
    OBJECTS + "Data/com.apple.CoreML/model.mlmodel": "46456035efb0569b98f22762ae02fc3e1b91754e8e52ed07fb3937f822576cfa",
    OBJECTS + "Data/com.apple.CoreML/weights/weight.bin": "c67ab3c7c43186acad0f88509e12c56439be2b5c1cfe245c1a2dbf07bc37b26e",
    OBJECTS + "Manifest.json": "b474dc2655a467be57d3beb5a8204f4d473fbc2c0234b494ec604d6ad2a8c85e",
}
PACKAGES = {MODEL: MODEL_FILES, OCCUPANCY: OCCUPANCY_FILES, OBJECTS: OBJECT_FILES}
for package, files in PACKAGES.items():
    REVIEWED.update({package + name: {digest} for name, digest in files.items()})


def git(*args):
    return subprocess.check_output(["git", "--no-replace-objects", *args], cwd=ROOT)


def check_artwork(errors, origin, files, *, historical=False):
    if historical and not files:  # Before the first artwork commit.
        return
    manifest = hashlib.sha256()
    for name, digest in sorted(files.items()):
        manifest.update(f"{digest}  {name}\0".encode(errors="surrogateescape"))
    digest = manifest.hexdigest()
    if digest != ARTWORK and not (historical and digest in PAST_ARTWORK):
        errors.append(f"{origin} unreviewed or incomplete Artwork set ({digest})")


def inspect_source(name, read, *, historical=False):
    if name in REVIEWED:
        digest = hashlib.sha256(read()).hexdigest()
        if digest not in REVIEWED[name] and not (historical and P12_FILES.get(name) == digest):
            return "changed icon, model, asset metadata or example"
        return
    path = Path(name)
    if path.parts[0] == "Casebook":
        relative = str(path.relative_to("Casebook"))
        if relative.startswith("recognition_aids/"):
            allowed = relative in AIDS
        else:
            allowed = path.suffix == ".swift" or (historical and relative in LEGACY_PATTERNS)
    else:
        allowed = path.suffix in {".swift", ".md", ".py", ".sh", ".zsh", ".pbxproj", ".yml", ".yaml"}
        allowed |= name in {"Casebook.xcodeproj/LibraryTypes.plist", "Casebook.xcodeproj/Bookmarks.entitlements"}
        allowed |= name in {".gitignore", "Makefile", "LICENSE", "LICENSES/Apache-2.0.txt", "REUSE.toml"}
    if not allowed:
        return "unexpected file type or resource"
    data = read()
    try:
        text = data.decode("utf-8-sig").lstrip()
    except UnicodeDecodeError:
        return "binary file in source"
    if b"\0" in data or text.startswith(("%PDF-", "bplist", "<plist", "version https://git-lfs.")):
        return "binary, PDF, plist or LFS pointer in source"
    if text.startswith(("{", "[")):
        try:
            json.loads(text)
        except ValueError:
            pass
        else:
            return "JSON disguised as source"


def check_git(errors):
    if git("rev-parse", "--is-shallow-repository").strip() != b"false":
        errors.append("Shallow clone. Full local history is required.")
    commits = git("rev-list", "--all").decode().splitlines()
    seen = set()
    paths = set()
    artwork_blobs = {}

    def check(origin, entries):
        artwork = {}
        for entry in entries.rstrip(b"\0").split(b"\0"):
            if not entry:
                continue
            meta, name = entry.split(b"\t", 1)
            mode, a, b = meta.decode().split()
            oid = a if origin == "index" else b
            name = name.decode(errors="surrogateescape")
            if mode not in ("100644", "100755") or (origin == "index" and b != "0"):
                errors.append(f"{origin} {name!r} unexpected file mode or merge conflict")
                continue
            # Every tree needs the complete manifest, including unchanged blobs.
            is_art = name.startswith("Artwork/") and name != "Artwork/README.md"
            if is_art:
                if oid not in artwork_blobs:
                    artwork_blobs[oid] = hashlib.sha256(git("cat-file", "blob", oid)).hexdigest()
                artwork[name] = artwork_blobs[oid]
            if (oid, name) in seen:
                continue
            seen.add((oid, name))
            paths.add(name)
            if is_art:
                continue
            issue = inspect_source(name, lambda: git("cat-file", "blob", oid), historical=origin != "index")
            if issue:
                errors.append(f"{origin} {name!r} {issue}")
        check_artwork(errors, origin, artwork, historical=origin != "index")

    check("index", git("ls-files", "--stage", "-z"))
    # Walk each tree. rev-list --objects alone loses aliases of the same blob.
    for commit in commits:
        check(commit[:12], git("ls-tree", "-r", "-z", commit))
    # Reject ignored files even when force-added with an allowed extension.
    ignored = subprocess.run(
        ["git", "check-ignore", "--no-index", "-z", "--stdin"], cwd=ROOT,
        input=b"".join(name.encode(errors="surrogateescape") + b"\0" for name in paths),
        stdout=subprocess.PIPE)
    if ignored.returncode not in (0, 1):
        errors.append("Could not check ignored paths")
    for name in ignored.stdout.split(b"\0"):
        if name:
            errors.append(f"Ignored path in Git history or index: {name!r}")
    print(f"Git: index and {len(commits)} reachable commits, {len(seen)} file versions")


def walk(folder):
    if not folder.is_dir() or folder.is_symlink():
        raise ValueError(f"Missing or linked directory {folder}")
    for item in folder.iterdir():
        if item.is_symlink():
            raise ValueError(f"Unexpected link {item}")
        if item.is_dir():
            yield from walk(item)
        elif item.is_file():
            yield item
        else:
            raise ValueError(f"Unexpected file {item}")


def check_app(app, errors, artwork):
    resources = "Contents/Resources/"
    required = {"Contents/MacOS/Casebook", "Contents/Info.plist"}
    required.update(resources + name for name in AIDS | {"Assets.car", "AppIcon.icns", "LICENSE"})
    bundled = {resources + name.removeprefix("Artwork/"): digest
               for name, digest in artwork.items() if name.startswith("Artwork/Icons/")}
    required.update(bundled)
    compiled = {package: resources + Path(package).stem + ".mlmodelc/" for package in PACKAGES}
    for model in compiled.values():
        required.update(model + name for name in ("model.mil", "weights/weight.bin", "metadata.json",
                                               "coremldata.bin", "analytics/coremldata.bin"))
    optional = {"Contents/PkgInfo", "Contents/_CodeSignature/CodeResources",
                "Contents/embedded.provisionprofile"}
    paths = {str(item.relative_to(app)) for item in walk(app)}
    for name in sorted(paths - required - optional):
        errors.append(f"Unexpected app file {name!r}")
    if required - paths:
        errors.append(f"Missing app files {sorted(required - paths)}")
        return
    for name, digest in bundled.items():
        if hashlib.sha256((app / name).read_bytes()).hexdigest() != digest:
            errors.append(f"Bundled {name} differs from working copy")
    if (app / resources / "LICENSE").read_bytes() != (ROOT / "LICENSE").read_bytes():
        errors.append("Bundled LICENSE differs from working copy")
    for package, model in compiled.items():
        if (app / model / "weights/weight.bin").read_bytes() != (
                ROOT / package / "Data/com.apple.CoreML/weights/weight.bin").read_bytes():
            errors.append(f"Compiled weights differ from source for {package}")
    for name in AIDS:
        if (app / resources / name).read_bytes() != (ROOT / "Casebook" / name).read_bytes():
            errors.append(f"Bundled {name} differs from working copy")
    assets = json.loads(subprocess.check_output(
        ["xcrun", "assetutil", "--info", str(app / resources / "Assets.car")]))
    icons = 0
    for row in assets:
        kind = row.get("AssetType")
        name = row.get("Name", "")
        rendition = row.get("RenditionName", "")
        if not kind and not name and not rendition and "AssetStorageVersion" in row:
            continue
        if kind == "PackedImage" and re.fullmatch(r"ZZZZPackedAsset-[\d.]+-gamut\d+", name) and rendition == name:
            continue
        if name == "AppIcon" and kind in {"Icon Image", "MultiSized Image"}:
            if not rendition or ICONS + rendition in REVIEWED and rendition.endswith(".png"):
                icons += 1
                continue
        errors.append(f"Unexpected catalog asset {kind!r} {name!r} {rendition!r}")
    if not icons:
        errors.append("AppIcon missing from compiled assets")
    print(f"Mac release: {len(paths)} files, {len(assets)} asset catalog records")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, nargs="?", help="path to a macOS Release .app")
    args = parser.parse_args()
    errors = []
    check_git(errors)
    artwork = {str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
               for path in walk(ROOT / "Artwork")
               if path.name != ".DS_Store" and path != ROOT / "Artwork/README.md"}
    check_artwork(errors, "working tree", artwork)
    for package, files in PACKAGES.items():
        for name in files:
            if not (ROOT / package / name).is_file():
                errors.append(f"Missing resource {package}{name}")
    if (ROOT / "LICENSE").read_bytes() != (ROOT / "LICENSES/Apache-2.0.txt").read_bytes():
        errors.append("Apache license files differ")
    for name in AIDS:
        if not (ROOT / "Casebook" / name).is_file():
            errors.append(f"Missing recognition resource {name}")
    for path in walk(ROOT / "Casebook"):
        if path.name == ".DS_Store":
            continue
        name = str(path.relative_to(ROOT))
        issue = inspect_source(name, path.read_bytes)
        if issue:
            errors.append(f"working tree {name!r} {issue}")
    if args.app:
        check_app(args.app, errors, artwork)
    else:
        print("No app supplied. Bundle checks skipped.")
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        return 1
    print("Distribution file checks passed.")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        sys.exit(f"Distribution audit incomplete: {exc}")

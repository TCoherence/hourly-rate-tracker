"""Display-only palettes and raster desktop pet packs shared over loopback."""
from __future__ import annotations

import hashlib
from io import BytesIO
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import struct
import tempfile
import threading
import uuid
import zipfile
import zlib

from backend.paths import ROOT
from backend.browser_auth import write_private_json

MAX_ZIP_BYTES = 12 * 1024 * 1024
MAX_IMAGE_BYTES = 3 * 1024 * 1024
MAX_PACKS = 32
MODES = ("system", "light", "dark")
DEFAULT_MOTION = {"enabled": True, "tired_after": 2, "spent_after": 4, "interval_seconds": 8}
DONKEY_STAGES = {key: f"{key}.gif" for key in ("ready", "tired", "spent")}
POSES = ("idle", "work", "rest", "sleep", "pack", "docked", *DONKEY_STAGES)
VARIANT_POSES = {"work", "rest"}
MAX_VARIANTS = 3
COLOR_KEYS = ("background", "surface", "text", "accent", "hours", "rate")
HEX_COLOR = re.compile(r"#[0-9a-fA-F]{6}\Z")
FILE_NAME = re.compile(r"[A-Za-z0-9_-]{1,48}\.(png|gif)\Z")
PACK_ID = re.compile(r"[a-f0-9]{64}\Z")
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
ASSET_DIR = ROOT / "static" / "appearance"
CAT_DIR = ASSET_DIR / "cat"
BUILTIN_PACKS = {
    "cat": ("sea-glass", {"name": "Sea Glass", "name_zh": "海盐玻璃"}, {"name": "Office Cat", "name_zh": "办公室猫"}),
    "rain-cafe": ("rain-cafe", {"name": "Rainy Café", "name_zh": "雨天咖啡馆"}, {"name": "Raincoat Donkey", "name_zh": "雨衣小驴"}),
    "jungle-monkey": ("jungle-monkey", {"name": "Jungle Monkey", "name_zh": "丛林吗喽"}, {"name": "Monkey", "name_zh": "吗喽"}),
    "sky-pup": ("sky-pup", {"name": "Blue Sky Pup", "name_zh": "晴空小狗"}, {"name": "Puppy", "name_zh": "小狗"}),
    "aurora-penguin": ("aurora-penguin", {"name": "Aurora Penguin", "name_zh": "极光企鹅"}, {"name": "Penguin", "name_zh": "企鹅"}),
}


class PackError(ValueError):
    """An invalid or unsupported appearance pack."""


def _read_private(path, limit):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077 or info.st_size > limit:
            raise PackError("invalid_file")
        return stream.read(limit + 1)


def _json_bytes(data):
    def unique(pairs):
        result = dict(pairs)
        if len(result) != len(pairs):
            raise PackError("manifest")
        return result
    return json.loads(data.decode("utf-8"), object_pairs_hook=unique)


def _luminance(color):
    rgb = [int(color[index:index + 2], 16) / 255 for index in (1, 3, 5)]
    values = [channel / 12.92 if channel <= 0.04045 else ((channel + 0.055) / 1.055) ** 2.4 for channel in rgb]
    return sum(channel * weight for channel, weight in zip(values, (0.2126, 0.7152, 0.0722)))


def _contrast(first, second):
    dark, light = sorted((_luminance(first), _luminance(second)))
    return (light + 0.05) / (dark + 0.05)


def _palette(value):
    if not isinstance(value, dict) or set(value) != {"light", "dark"}:
        raise PackError("palette")
    for colors in value.values():
        if not isinstance(colors, dict) or set(colors) != set(COLOR_KEYS) | {"heatmap"}:
            raise PackError("palette")
        heat = colors["heatmap"]
        if not isinstance(heat, list) or len(heat) != 5:
            raise PackError("palette")
        if any(not isinstance(color, str) or not HEX_COLOR.fullmatch(color)
               for color in [colors[key] for key in COLOR_KEYS] + heat):
            raise PackError("palette")
        if any(_contrast(colors[key], colors[base]) < minimum for base in ("surface", "background")
               for key, minimum in (("text", 4.5), ("accent", 4.5), ("hours", 3), ("rate", 3))):
            raise PackError("contrast")
    return value


def _manifest(value):
    if (not isinstance(value, dict) or type(value.get("version")) is not int or value["version"] != 1
            or set(value) - {"version", "name", "name_zh", "author", "license", "palette", "pet", "variants"}
            or not ({"palette", "pet"} & value.keys())):
        raise PackError("manifest")
    for key, limit in (("name", 64), ("name_zh", 64), ("author", 100), ("license", 100)):
        if key not in value and key != "name":
            continue
        text = value.get(key)
        if not isinstance(text, str) or not 0 < len(text.strip()) <= limit or not all(char.isprintable() for char in text):
            raise PackError("manifest")
        value[key] = text.strip()
    if "palette" in value:
        _palette(value["palette"])
    if "pet" in value:
        poses = value["pet"]
        if (not isinstance(poses, dict) or set(poses) - set(POSES) or "idle" not in poses
                or any(not isinstance(name, str) or not FILE_NAME.fullmatch(name) for name in poses.values())
                or not poses["idle"].endswith(".png")
                or ("docked" in poses and not poses["docked"].endswith(".png"))):
            raise PackError("pet")
    if "variants" in value:
        variants = value["variants"]
        poses = value.get("pet", {})
        if not isinstance(variants, dict) or set(variants) - VARIANT_POSES or set(variants) - poses.keys():
            raise PackError("variants")
        for pose, names in variants.items():
            if (not isinstance(names, list) or not 1 <= len(names) <= MAX_VARIANTS
                    or any(not isinstance(name, str) or not FILE_NAME.fullmatch(name) for name in names)
                    or len(set(names)) != len(names) or poses[pose] in names):
                raise PackError("variants")
    return value


def _artwork_names(manifest):
    names = set(manifest.get("pet", {}).values())
    for variants in manifest.get("variants", {}).values():
        names.update(variants)
    return names


def _dimensions(width, height):
    if not 0 < width <= 1024 or not 0 < height <= 1024:
        raise PackError("image")


def _png(data):
    if len(data) < 45 or not data.startswith(PNG_SIGNATURE) or data[8:16] != b"\0\0\0\rIHDR":
        raise PackError("image")
    width, height, depth, kind, compression, filters, interlace = struct.unpack_from(">IIBBBBB", data, 16)
    combinations = {0: (1, 2, 4, 8, 16), 2: (8, 16), 3: (1, 2, 4, 8), 4: (8, 16), 6: (8, 16)}
    _dimensions(width, height)
    if depth not in combinations.get(kind, ()) or compression or filters or interlace not in (0, 1):
        raise PackError("image")
    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[kind]
    passes = [(0, 0, 1, 1)] if not interlace else [(0, 0, 8, 8), (4, 0, 8, 8), (0, 4, 4, 8),
             (2, 0, 4, 4), (0, 2, 2, 4), (1, 0, 2, 2), (0, 1, 1, 2)]
    scanlines = []
    for x, y, dx, dy in passes:
        if x < width and y < height:
            columns, rows = (width - x + dx - 1) // dx, (height - y + dy - 1) // dy
            scanlines.append((1 + (columns * channels * depth + 7) // 8, rows))
    expected = sum(size * rows for size, rows in scanlines)
    offset, pixels = 8, bytearray()
    sanitized = bytearray(PNG_SIGNATURE)
    palette_seen = False
    while offset + 12 <= len(data):
        size, tag = struct.unpack_from(">I4s", data, offset)
        end = offset + size + 12
        if (end > len(data) or tag in (b"acTL", b"fcTL", b"fdAT")
                or zlib.crc32(data[offset + 4:end - 4]) != int.from_bytes(data[end - 4:end], "big")):
            raise PackError("image")
        if tag in (b"IHDR", b"PLTE", b"tRNS", b"IDAT", b"IEND"):
            sanitized.extend(data[offset:end])
        elif not tag[:1].islower():
            raise PackError("image")
        if tag == b"IHDR" and offset != 8:
            raise PackError("image")
        if tag == b"PLTE":
            if palette_seen or pixels or not 3 <= size <= 768 or size % 3:
                raise PackError("image")
            palette_seen = True
        if tag == b"IDAT":
            if kind == 3 and not palette_seen:
                raise PackError("image")
            pixels.extend(data[offset + 8:end - 4])
        if tag == b"IEND":
            if size or end != len(data):
                break
            inflater = zlib.decompressobj()
            raw = inflater.decompress(pixels, expected + 1)
            if len(raw) != expected or not inflater.eof or inflater.unused_data:
                break
            position = 0
            for stride, count in scanlines:
                if any(flag > 4 for flag in raw[position:position + stride * count:stride]):
                    raise PackError("image")
                position += stride * count
            return bytes(sanitized)
        offset = end
    raise PackError("image")


def _gif(data):
    if len(data) < 14 or data[:6] not in (b"GIF87a", b"GIF89a"):
        raise PackError("image")
    width, height, flags = struct.unpack_from("<HHB", data, 6)
    _dimensions(width, height)
    offset = 13 + (3 << ((flags & 7) + 1) if flags & 128 else 0)
    frames = 0
    while offset < len(data):
        tag = data[offset]
        offset += 1
        if tag == 0x3B and frames and offset == len(data):
            return data
        if tag == 0x2C and offset + 10 <= len(data):
            x, y, columns, rows, flags = struct.unpack_from("<HHHHB", data, offset)
            _dimensions(columns, rows)
            frames += 1
            if x + columns > width or y + rows > height or frames > 120 or frames * width * height > 16_777_216:
                break
            offset += 9 + (3 << ((flags & 7) + 1) if flags & 128 else 0)
            if offset >= len(data) or not 2 <= data[offset] <= 8:
                break
        elif tag != 0x21:
            break
        offset += 1
        while offset < len(data):
            size = data[offset]
            offset += 1 + size
            if size == 0:
                break
    raise PackError("image")


def _unpack(raw):
    if len(raw) > MAX_ZIP_BYTES:
        raise PackError("size")
    try:
        with zipfile.ZipFile(BytesIO(raw)) as archive:
            entries = archive.infolist()
            if len(entries) > 32 or sum(info.file_size for info in entries) > MAX_ZIP_BYTES:
                raise PackError("size")
            files = {}
            for info in entries:
                path = PurePosixPath(info.filename)
                parts = info.filename.rstrip("/").split("/")
                if (info.flag_bits & 1 or info.orig_filename != info.filename or "\\" in info.filename or any(part in ("", ".", "..") for part in parts)
                        or info.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)
                        or stat.S_IFMT(info.external_attr >> 16) not in (0, stat.S_IFREG, stat.S_IFDIR)):
                    raise PackError("zip")
                if info.is_dir() or path.parts[0] == "__MACOSX" or path.name == ".DS_Store":
                    continue
                if path in files:
                    raise PackError("zip")
                files[path] = info
            manifests = [path for path in files if path.name == "theme.json" and len(path.parts) <= 2]
            if len(manifests) != 1 or files[manifests[0]].file_size > 8192:
                raise PackError("manifest")
            manifest_path = manifests[0]
            manifest = _manifest(_json_bytes(archive.read(files[manifest_path])))
            assets = {manifest_path.parent / name for name in _artwork_names(manifest)}
            notes = {manifest_path.parent / name for name in ("LICENSE", "LICENSE.txt", "README.md")}
            if files.keys() - notes != assets | {manifest_path}:
                raise PackError("files")
            images = {}
            for path in assets:
                info = files[path]
                if not 0 < info.file_size <= MAX_IMAGE_BYTES:
                    raise PackError("size")
                data = archive.read(info)
                images[path.name] = (_png if path.suffix == ".png" else _gif)(data)
            return manifest, images
    except PackError:
        raise
    except (zipfile.BadZipFile, RuntimeError, OSError, ValueError, struct.error, zlib.error) as error:
        raise PackError("zip") from error


def example_zip():
    output = BytesIO()
    manifest = _manifest(_json_bytes((CAT_DIR / "theme.json").read_bytes()))
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
        archive.write(CAT_DIR / "theme.json", "theme.json")
        archive.write(ROOT / "LICENSE", "LICENSE")
        for name in sorted(_artwork_names(manifest)):
            archive.write(CAT_DIR / name, name)
    return output.getvalue()


def _motion(value):
    if not isinstance(value, dict) or value.keys() != DEFAULT_MOTION.keys():
        raise PackError("motion")
    if (type(value["enabled"]) is not bool or type(value["interval_seconds"]) is not int
            or value["interval_seconds"] not in (4, 8, 16, 32)
            or any(type(hours) not in (int, float) or not 0.5 <= hours <= 12 or hours % 0.5
                   for hours in (value["tired_after"], value["spent_after"]))
            or value["tired_after"] >= value["spent_after"]):
        raise PackError("motion")
    return dict(value)


class Appearance:
    def __init__(self, directory):
        self.directory = Path(directory)
        self.root = self.directory / "appearance-packs"
        self.path = self.directory / "appearance.json"
        self.lock = threading.RLock()
        self.packs = {}
        self.builtins = {}
        for ident in BUILTIN_PACKS:
            try:
                self.builtins[ident] = _manifest(_json_bytes((ASSET_DIR / ident / "theme.json").read_bytes()))
            except (ValueError, OSError, RecursionError):
                continue
        self.epoch = uuid.uuid4().hex
        self.revision = 0
        if self._private_root():
            folders = sorted(folder for folder in self.root.iterdir() if PACK_ID.fullmatch(folder.name))
            for folder in folders[:MAX_PACKS]:
                try:
                    if not folder.is_symlink() and folder.is_dir():
                        self.packs[folder.name] = _manifest(_json_bytes(_read_private(folder / "theme.json", 8192)))
                except (ValueError, OSError, RecursionError):
                    continue
        try:
            saved = _json_bytes(_read_private(self.path, 4096))
        except (ValueError, OSError, RecursionError):
            saved = {}
        if not isinstance(saved, dict):
            saved = {}
        try:
            self._motion = _motion(saved.get("motion", DEFAULT_MOTION))
        except PackError:
            self._motion = DEFAULT_MOTION.copy()
        palettes, pets = self._options()
        self.selection = {
            "palette": saved.get("palette") if isinstance(saved.get("palette"), str) and saved["palette"] in palettes else "original",
            "pet": saved.get("pet") if isinstance(saved.get("pet"), str) and saved["pet"] in pets else "donkey",
            "mode": saved.get("mode") if saved.get("mode") in MODES else None,
        }

    def motion(self):
        with self.lock:
            return self._motion.copy()

    def _private_root(self):
        try:
            info = self.root.lstat()
        except OSError:
            return False
        return stat.S_ISDIR(info.st_mode) and info.st_uid == os.getuid() and stat.S_IMODE(info.st_mode) == 0o700

    @staticmethod
    def _pet(ident, meta, manifest):
        prefix = f"/api/appearance/assets/{ident}/"
        result = {**meta, "poses": {pose: prefix + name for pose, name in manifest["pet"].items()}}
        if manifest.get("variants"):
            result["variants"] = {pose: [prefix + name for name in names] for pose, names in manifest["variants"].items()}
        return result

    def _options(self):
        palettes = {"original": {"name": "Original", "name_zh": "原版暖色"}}
        pets = {"donkey": self._pet("donkey", {"name": "Donkey", "name_zh": "小驴"},
                                    {"pet": DONKEY_STAGES})}
        for ident, manifest in self.builtins.items():
            palette, palette_name, pet_name = BUILTIN_PACKS[ident]
            if "palette" in manifest:
                palettes[palette] = {**palette_name, "colors": manifest["palette"]}
            if "pet" in manifest:
                pets[ident] = self._pet(ident, pet_name, manifest)
        for ident, manifest in self.packs.items():
            meta = {key: manifest[key] for key in ("name", "name_zh", "author", "license") if key in manifest}
            if "palette" in manifest:
                palettes[ident] = {**meta, "colors": manifest["palette"]}
            if "pet" in manifest:
                pets[ident] = self._pet(ident, meta, manifest)
        return palettes, pets

    def snapshot(self, catalog=False):
        with self.lock:
            palettes, pets = self._options()
            selection = self.selection.copy()
            result = {"epoch": self.epoch, "revision": self.revision, "selection": selection,
                      "motion": self.motion(),
                      "palette": palettes[selection["palette"]], "pet": pets[selection["pet"]]}
            if catalog:
                result.update(palettes=palettes, pets=pets, imported_packs=list(self.packs))
            return result

    def select(self, patch):
        with self.lock:
            palettes, pets = self._options()
            options = {"palette": palettes, "pet": pets, "mode": MODES, "initialize_mode": MODES}
            changes = dict(patch)
            motion = self._motion
            if "motion" in changes:
                updates = changes.pop("motion")
                expected = changes.pop("expected_motion", None)
                if not isinstance(updates, dict) or not updates or updates.keys() - DEFAULT_MOTION.keys():
                    raise PackError("motion")
                if expected != {key: motion[key] for key in updates}:
                    raise PackError("stale")
                motion = _motion(motion | updates)
            if (not patch or set(changes) - options.keys()
                    or any(not isinstance(value, str) or value not in options[key] for key, value in changes.items())):
                raise PackError("selection")
            initial_mode = changes.pop("initialize_mode", None)
            if initial_mode and self.selection["mode"] is None:
                changes.setdefault("mode", initial_mode)
            after = self.selection | changes
            if after != self.selection or motion != self._motion:
                write_private_json(self.path, after | {"motion": motion})
                self._motion = motion
                self.selection = after
                self.revision += 1
            return self.snapshot(catalog=True)

    def _matching_pack(self, manifest, images):
        # Compare the unpacked content, including old packs whose directory
        # names were derived from ZIP metadata. Keep their saved IDs intact.
        # If an older library already has duplicates, prefer the one in use.
        candidates = dict.fromkeys((self.selection["pet"], self.selection["palette"], *self.packs))
        for ident in candidates:
            saved = self.packs.get(ident)
            if saved != manifest:
                continue
            try:
                if all(self.asset(ident, name) == data for name, data in images.items()):
                    return ident
            except (OSError, PackError):
                continue
        return None

    def import_zip(self, raw):
        manifest, images = _unpack(raw)
        with self.lock:
            existing = self._matching_pack(manifest, images)
            if existing is not None:
                return self.snapshot(catalog=True) | {"imported": existing, "duplicate": True}
            if len(self.packs) >= MAX_PACKS:
                raise PackError("limit")
            ident = hashlib.sha256(raw).hexdigest()
            self.root.mkdir(mode=0o700, exist_ok=True)
            if not self._private_root():
                raise OSError("unsafe appearance directory")
            temporary = Path(tempfile.mkdtemp(prefix=".import-", dir=self.root))
            try:
                for name, data in images.items():
                    fd = os.open(temporary / name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
                    with os.fdopen(fd, "wb") as stream:
                        stream.write(data)
                write_private_json(temporary / "theme.json", manifest)
                os.rename(temporary, self.root / ident)
            finally:
                if temporary.exists():
                    shutil.rmtree(temporary)
            self.packs[ident] = manifest
            self.revision += 1
            return self.snapshot(catalog=True) | {"imported": ident}

    def remove_pack(self, request):
        with self.lock:
            ident = request.get("id")
            if (set(request) != {"id", "epoch", "revision"} or not isinstance(ident, str)
                    or not PACK_ID.fullmatch(ident) or ident not in self.packs):
                raise PackError("selection")
            if ident in (self.selection["palette"], self.selection["pet"]):
                raise PackError("in_use")
            if (request["epoch"] != self.epoch or type(request["revision"]) is not int
                    or request["revision"] != self.revision):
                raise PackError("stale")
            folder = self.root / ident
            if not self._private_root():
                raise PackError("invalid_file")
            info = folder.lstat()
            if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
                raise PackError("invalid_file")
            try:
                saved = _json_bytes(_read_private(folder / "theme.json", 8192))
            except (ValueError, RecursionError) as error:
                raise PackError("invalid_file") from error
            if saved != self.packs[ident]:
                raise PackError("invalid_file")
            expected = _artwork_names(self.packs[ident]) | {"theme.json"}
            if any(p.name not in expected or p.is_symlink() or not p.is_file() for p in folder.iterdir()):
                raise PackError("invalid_file")
            # The rename is the commit point. Failed or interrupted cleanup
            # cannot expose a half-deleted theme on the next startup.
            removed = self.root / (".removed-" + uuid.uuid4().hex)
            os.rename(folder, removed)
            del self.packs[ident]
            self.revision += 1
            shutil.rmtree(removed, ignore_errors=True)
            return self.snapshot(catalog=True)

    def asset(self, ident, name):
        if ident == "donkey" and name in DONKEY_STAGES.values():
            return (ASSET_DIR / ident / name).read_bytes()
        if ident in self.builtins and name in _artwork_names(self.builtins[ident]):
            return (ASSET_DIR / ident / name).read_bytes()
        with self.lock:
            manifest = self.packs.get(ident, {})
            if name in _artwork_names(manifest) and self._private_root():
                folder = self.root / ident
                if not folder.is_symlink():
                    return _read_private(folder / name, MAX_IMAGE_BYTES)
        raise FileNotFoundError(name)

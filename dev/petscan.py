"""The one bounded look Omatree takes at an Omarchy Pets folder.

    python3 -I dev/petscan.py <pets folder> [<picked pet id>]

Prints {"picked": {...}|null, "squad": [...]} and nothing else. Everything in
that folder is somebody else's data, possibly corrupt or crafted, and whatever
this accepts is handed to the shell's image decoder. So it accepts little:

  - a pet is a real directory (not a symlink) directly inside the pets folder,
    with a plain name;
  - its pet.json is a regular file (not a symlink), at most 64 KiB, a JSON object;
  - its sprite sheet is a plain file name (no slash, no "..", not hidden), a
    regular file in that same directory, at most 64 MiB;
  - the sheet starts like a PNG or WebP and is at most 16384 a side and 64 MP;
  - at most 500 directory entries are looked at and 8 pets returned.

Nothing is followed out of the folder, nothing is read whole except pet.json,
and the names it returns are length-capped and printable.

CodexPet.qml carries this same text as SCRIPT (the plugin must run without
this file); `dev/check-petscan.py` fails if the two ever differ.
"""
import json
import os
import stat
import sys

MAX_JSON = 64 * 1024
MAX_SHEET = 64 * 1024 * 1024
MAX_SIDE = 16384
MAX_PIXELS = 64 * 1000 * 1000
MAX_ENTRIES = 500
MAX_PETS = 8


def read_regular(path, limit):
    """Up to `limit` bytes of a regular file that is not a symlink, and its size."""
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode):
            return None, 0
        data = b""
        while len(data) < limit:
            chunk = os.read(fd, limit - len(data))
            if not chunk:
                break
            data += chunk
        return data, st.st_size
    finally:
        os.close(fd)


def plain_name(s, most):
    return (isinstance(s, str) and 0 < len(s) <= most and "/" not in s and "\\" not in s
            and "\0" not in s and not s.startswith(".") and s.isprintable())


def image_size(head):
    """(width, height) from the first bytes of a PNG or WebP, else None."""
    if head[:8] == b"\x89PNG\r\n\x1a\n" and head[12:16] == b"IHDR" and len(head) >= 24:
        return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")
    if head[:4] == b"RIFF" and head[8:12] == b"WEBP" and len(head) >= 30:
        kind = head[12:16]
        if kind == b"VP8X":
            return 1 + int.from_bytes(head[24:27], "little"), 1 + int.from_bytes(head[27:30], "little")
        if kind == b"VP8L" and head[20] == 0x2F:
            bits = int.from_bytes(head[21:25], "little")
            return (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1
        if kind == b"VP8 " and head[23:26] == b"\x9d\x01\x2a":
            return (int.from_bytes(head[26:28], "little") & 0x3FFF,
                    int.from_bytes(head[28:30], "little") & 0x3FFF)
    return None


def inspect(root, name):
    try:
        if not plain_name(name, 128):
            return None
        folder = os.path.join(root, name)
        if not stat.S_ISDIR(os.lstat(folder).st_mode):
            return None
        raw, size = read_regular(os.path.join(folder, "pet.json"), MAX_JSON + 1)
        if raw is None or size > MAX_JSON or len(raw) > MAX_JSON:
            return None
        meta = json.loads(raw.decode("utf-8"))
        if not isinstance(meta, dict):
            return None
        sheet = meta.get("spritesheetPath")
        if not plain_name(sheet, 255):
            return None
        head, size = read_regular(os.path.join(folder, sheet), 64)
        if head is None or size > MAX_SHEET:
            return None
        wh = image_size(head)
        if not wh or not (0 < wh[0] <= MAX_SIDE and 0 < wh[1] <= MAX_SIDE) or wh[0] * wh[1] > MAX_PIXELS:
            return None
        shown = meta.get("displayName")
        shown = "".join(c for c in shown if c.isprintable()).strip()[:80] if isinstance(shown, str) else ""
        return {"id": name, "name": shown or name, "dir": folder, "sheet": sheet}
    except (OSError, ValueError, RecursionError, MemoryError):
        return None


def main(argv):
    root = argv[1] if len(argv) > 1 else ""
    picked = argv[2] if len(argv) > 2 else ""
    out = {"picked": None, "squad": []}
    if root and os.path.isabs(root):
        if picked:
            out["picked"] = inspect(root, picked)
        try:
            with os.scandir(root) as it:
                names = []
                for n, entry in enumerate(it):
                    if n >= MAX_ENTRIES:
                        break
                    names.append(entry.name)
        except OSError:
            names = []
        for name in sorted(names):
            if len(out["squad"]) >= MAX_PETS:
                break
            pet = inspect(root, name)
            if pet:
                out["squad"].append(pet)
    sys.stdout.write(json.dumps(out))


main(sys.argv)

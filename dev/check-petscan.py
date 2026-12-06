#!/usr/bin/env python3
"""Checks the bounded pet scan (dev/petscan.py) against hostile folders, and
that CodexPet.qml carries exactly that script.

    python3 dev/check-petscan.py            # run the checks
    python3 dev/check-petscan.py --write    # regenerate the SCRIPT in CodexPet.qml
"""
import json
import os
import pathlib
import re
import struct
import subprocess
import sys
import tempfile
import zlib

HERE = pathlib.Path(__file__).resolve().parent
SCAN = HERE / "petscan.py"
QML = HERE.parent / "CodexPet.qml"
MARK = re.compile(r"(  // SCRIPT-BEGIN[^\n]*\n  readonly property string _scanScript: )(.*)(\n  // SCRIPT-END)")


def embedded():
    m = MARK.search(QML.read_text(encoding="utf-8"))
    assert m, "SCRIPT markers not found in CodexPet.qml"
    return m


if "--write" in sys.argv:
    text = QML.read_text(encoding="utf-8")
    m = embedded()
    QML.write_text(text[:m.start(2)] + json.dumps(SCAN.read_text(encoding="utf-8")) + text[m.end(2):], encoding="utf-8")
    print("CodexPet.qml updated")
    sys.exit(0)

fails = []
count = 0


def ok(cond, msg):
    global count
    count += 1
    if not cond:
        fails.append(msg)
        print("FAIL", msg)


def png(w, h):
    ihdr = struct.pack(">II", w, h) + b"\x08\x06\x00\x00\x00"
    return b"\x89PNG\r\n\x1a\n" + struct.pack(">I", 13) + b"IHDR" + ihdr + struct.pack(">I", zlib.crc32(b"IHDR" + ihdr))


def webp_lossless(w, h):
    bits = (w - 1) | ((h - 1) << 14)
    return b"RIFF" + struct.pack("<I", 100) + b"WEBP" + b"VP8L" + struct.pack("<I", 50) + b"\x2f" + struct.pack("<I", bits) + b"\0" * 40


def pet(root, name, meta=None, sheet=("sheet.png", None)):
    d = root / name
    d.mkdir()
    if meta is not None:
        (d / "pet.json").write_text(meta if isinstance(meta, str) else json.dumps(meta))
    if sheet and sheet[0]:
        (d / sheet[0]).write_bytes(sheet[1] if sheet[1] is not None else png(1536, 1872))
    return d


def scan(root, picked="", timeout=20):
    r = subprocess.run([sys.executable, "-I", str(SCAN), str(root), picked],
                       capture_output=True, text=True, timeout=timeout)
    assert r.returncode == 0, r.stderr
    return json.loads(r.stdout)


ok(json.loads(embedded().group(2)) == SCAN.read_text(encoding="utf-8"),
   "CodexPet.qml carries dev/petscan.py exactly (run with --write to regenerate)")

with tempfile.TemporaryDirectory() as tmp:
    tmp = pathlib.Path(tmp)
    root = tmp / "pets"
    root.mkdir()
    secret = tmp / "secret.png"
    secret.write_bytes(png(10, 10))
    outside = tmp / "outside"
    outside.mkdir()
    pet(outside, "real", {"spritesheetPath": "sheet.png", "displayName": "Outside"})

    good = {"spritesheetPath": "sheet.png", "displayName": "Good"}
    pet(root, "a-good", good)
    pet(root, "b-webp", {"spritesheetPath": "s.webp"}, ("s.webp", webp_lossless(1536, 1872)))
    # none of these may be accepted
    bad = {}
    bad["no-json"] = pet(root, "c-no-json", None)
    bad["not-object"] = pet(root, "c-not-object", "[1,2]")
    bad["garbage"] = pet(root, "c-garbage", "{oops")
    bad["huge-json"] = pet(root, "c-huge-json", '{"spritesheetPath":"sheet.png","x":"' + "a" * 70000 + '"}')
    bad["deep-json"] = pet(root, "c-deep-json", "[" * 60000 + "]" * 60000)
    bad["traversal"] = pet(root, "c-traversal", {"spritesheetPath": "../a-good/sheet.png"})
    bad["absolute"] = pet(root, "c-absolute", {"spritesheetPath": str(secret)})
    bad["dotdot"] = pet(root, "c-dotdot", {"spritesheetPath": ".."})
    bad["hidden"] = pet(root, "c-hidden", {"spritesheetPath": ".sheet.png"}, (".sheet.png", None))
    bad["not-string"] = pet(root, "c-not-string", {"spritesheetPath": 7})
    bad["missing-sheet"] = pet(root, "c-missing-sheet", good, None)
    bad["not-image"] = pet(root, "c-not-image", good, ("sheet.png", b"#!/bin/sh\necho hello\n" * 10))
    bad["too-wide"] = pet(root, "c-too-wide", good, ("sheet.png", png(20000, 10)))
    bad["too-many-pixels"] = pet(root, "c-too-many-pixels", good, ("sheet.png", png(16000, 16000)))
    bad["zero"] = pet(root, "c-zero", good, ("sheet.png", png(0, 10)))
    d = pet(root, "c-sheet-symlink", good, None)
    os.symlink(secret, d / "sheet.png")
    bad["sheet-symlink"] = d
    d = pet(root, "c-json-symlink", None)
    os.symlink(root / "a-good" / "pet.json", d / "pet.json")
    bad["json-symlink"] = d
    os.symlink(outside / "real", root / "c-dir-symlink")
    d = pet(root, "c-fifo", None)
    os.mkfifo(d / "pet.json")                 # reading this the naive way never returns
    bad["fifo"] = d
    d = pet(root, "c-sheet-dir", good, None)
    (d / "sheet.png").mkdir()
    (root / "c-a-file").write_text("not a directory")
    pet(root, ".hidden-pet", good)
    big = pet(root, "c-big-sheet", good, None)
    with open(big / "sheet.png", "wb") as f:
        f.write(png(100, 100))
        f.truncate(65 * 1024 * 1024)          # sparse: 65 MiB, over the limit

    res = scan(root, "a-good")
    ids = [p["id"] for p in res["squad"]]
    ok(ids == ["a-good", "b-webp"], f"only the two sound pets are accepted, in order: {ids}")
    ok(res["picked"] == {"id": "a-good", "name": "Good", "dir": str(root / "a-good"), "sheet": "sheet.png"},
       f"the picked pet is described: {res['picked']}")
    for label, folder in list(bad.items()) + [("dir-symlink", root / "c-dir-symlink"), ("sheet-dir", root / "c-sheet-dir"),
                                              ("big-sheet", big), ("a-file", root / "c-a-file"), ("hidden", root / ".hidden-pet")]:
        ok(scan(root, folder.name)["picked"] is None, f"picking the '{label}' pet yields nothing")
    for nasty in ("../outside/real", "/etc", "..", ".", "a-good/../a-good", "", "a\x00b"[:1] + "/x"):
        ok(scan(root, nasty)["picked"] is None, f"a picked id of {nasty!r} yields nothing")
    ok(all("/" not in p["sheet"] and p["dir"].startswith(str(root) + "/") for p in res["squad"]), "every result stays inside the folder")

    # names are capped and printable
    pet(root, "d-name", {"spritesheetPath": "sheet.png", "displayName": "X" * 500 + "\n\x1b[31m"})
    named = scan(root, "d-name")["picked"]
    ok(named and len(named["name"]) <= 80 and named["name"].isprintable(), "a long, escape-laden name is capped and printable")

    # bounded: many entries, at most 8 pets, and it answers quickly
    many = tmp / "many"
    many.mkdir()
    for i in range(700):
        pet(many, f"p{i:04d}", good)
    res = scan(many, "p0000")
    ok(len(res["squad"]) == 8 and res["picked"]["id"] == "p0000", f"at most 8 pets from a folder of 700 ({len(res['squad'])})")
    ok(len(json.dumps(res)) < 65536, "the answer is small")
    # a folder that is not there, a relative folder, a file as the folder
    ok(scan(tmp / "nope", "x") == {"picked": None, "squad": []}, "a missing folder yields nothing")
    ok(scan("relative/path", "x") == {"picked": None, "squad": []}, "a relative folder yields nothing")
    ok(scan(secret, "x") == {"picked": None, "squad": []}, "a file as the folder yields nothing")

print(f"{count - len(fails)}/{count} pet scan checks passed")
sys.exit(1 if fails else 0)

import QtQuick
import Quickshell
import Quickshell.Io

// A second pet Omatree can host in its canopy: Omarchy Pets
// (raiden-meixelysia.omarchy-pets), which plays Codex Pets sprite sheets.
//
// Unlike the Omagotchi coupling this is purely visual — Omarchy Pets has no
// lifecycle, hunger or mood to read and exposes no service, so there is
// nothing to tend and nothing to feed. All this does is find which pet the
// user has picked and where its sprite sheet is, so the same canopy perch can
// show it.
//
// Entirely on Omatree's side and read-only: it reads the shell layout to see
// whether the widget is in the bar and which pet is selected, then takes one
// bounded look at the pets folder from a child process (see "one bounded look"
// below) for the sheet path. It never writes anything, never runs the pet
// plugin, and needs no cooperation from it. Absent — the common case —
// `present` is false and the perch renders nothing, exactly as before.
QtObject {
  id: r

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string moduleId: "raiden-meixelysia.omarchy-pets"

  // ---- the shell layout: is the widget in the bar, and which pet? --------
  // The shell's own layout file, read without holding up the shell: it loads
  // in the background and the pet appears when it has. More than 1 MiB is not
  // a layout file and is ignored.
  property string _shellText: ""
  readonly property FileView _shellFile: FileView {
    path: r.home ? r.home + "/.config/omarchy/shell.json" : ""
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: { var t = text() || ""; r._shellText = t.length <= 1048576 ? t : "" }
    onLoadFailed: r._shellText = ""
  }

  readonly property var _widget: {
    var raw = _shellText
    if (!raw)
      return null
    var d
    try {
      d = JSON.parse(raw)
    } catch (e) {
      return null
    }
    var lay = d && d.bar ? d.bar.layout : null
    if (!lay)
      return null
    var sections = ["left", "center", "right"]
    for (var s = 0; s < sections.length; s++) {
      var arr = lay[sections[s]] || []
      for (var i = 0; i < arr.length; i++)
        if (arr[i] && arr[i].id === r.moduleId)
          return arr[i]
    }
    return null
  }

  readonly property bool installed: _widget !== null

  readonly property string petsDir: {
    var raw = _widget && _widget.petsDir ? String(_widget.petsDir) : "~/.codex/pets"
    if (raw === "~")
      return r.home
    if (raw.indexOf("~/") === 0)
      return r.home + raw.slice(1)
    return raw
  }

  readonly property string _pickedId: _widget && _widget.petId ? String(_widget.petId) : ""

  // ---- no pet explicitly picked: take the first directory, like the pet
  //      plugin itself does -------------------------------------------------
  property string _firstId: ""
  readonly property Process _lister: Process {
    running: r.installed && r._pickedId === "" && r.petsDir !== ""
    command: ["/usr/bin/sh", "-c",
      "PATH=/usr/bin; find \"$1\" -maxdepth 1 -mindepth 1 -type d -printf '%f\\n' 2>/dev/null | LC_ALL=C sort | head -1",
      "sh", r.petsDir]
    stdout: StdioCollector { id: _listOut; waitForEnd: true }
    onExited: r._firstId = _listOut.text.trim()
  }

  readonly property string petId: _pickedId !== "" ? _pickedId : _firstId
  readonly property string petDir: installed && petId !== "" ? petsDir + "/" + petId : ""

  // ---- one bounded look at the pets folder -----------------------------------
  // Everything under the pets folder is somebody else's data: it may be
  // corrupt, huge, a symlink to somewhere else, or made to be awkward. And
  // whatever is accepted here is handed to the shell's image decoder. So
  // nothing in that folder is read by the shell process itself. One small
  // Python script (SCRIPT below, the same text as dev/petscan.py) looks at it
  // in a child process, with a deadline, and reports only pets that pass:
  //   - a real directory directly inside the folder, with a plain name;
  //   - pet.json a regular file (not a symlink), at most 64 KiB, a JSON object;
  //   - the sheet a plain file name in that same directory (no slash, no "..",
  //     not hidden), a regular file, at most 64 MiB;
  //   - the sheet a PNG or WebP by its first bytes, at most 16384 a side, 64 MP;
  //   - at most 500 entries looked at, 8 pets returned.
  // It covers the picked pet and the squad alike: every pet in the folder can
  // come to the tree, the picked one leading. Omagotchi keeps precedence out in
  // Service: while it is installed, no squad forms at all.
  //
  // The look is asynchronous, so a slow or stuck folder cannot hold up the bar:
  // until it answers there is simply no pet on the perch.
  // SCRIPT-BEGIN (generated from dev/petscan.py by dev/check-petscan.py --write)
  readonly property string _scanScript: "\"\"\"The one bounded look Omatree takes at an Omarchy Pets folder.\n\n    python3 -I dev/petscan.py <pets folder> [<picked pet id>]\n\nPrints {\"picked\": {...}|null, \"squad\": [...]} and nothing else. Everything in\nthat folder is somebody else's data, possibly corrupt or crafted, and whatever\nthis accepts is handed to the shell's image decoder. So it accepts little:\n\n  - a pet is a real directory (not a symlink) directly inside the pets folder,\n    with a plain name;\n  - its pet.json is a regular file (not a symlink), at most 64 KiB, a JSON object;\n  - its sprite sheet is a plain file name (no slash, no \"..\", not hidden), a\n    regular file in that same directory, at most 64 MiB;\n  - the sheet starts like a PNG or WebP and is at most 16384 a side and 64 MP;\n  - at most 500 directory entries are looked at and 8 pets returned.\n\nNothing is followed out of the folder, nothing is read whole except pet.json,\nand the names it returns are length-capped and printable.\n\nCodexPet.qml carries this same text as SCRIPT (the plugin must run without\nthis file); `dev/check-petscan.py` fails if the two ever differ.\n\"\"\"\nimport json\nimport os\nimport stat\nimport sys\n\nMAX_JSON = 64 * 1024\nMAX_SHEET = 64 * 1024 * 1024\nMAX_SIDE = 16384\nMAX_PIXELS = 64 * 1000 * 1000\nMAX_ENTRIES = 500\nMAX_PETS = 8\n\n\ndef read_regular(path, limit):\n    \"\"\"Up to `limit` bytes of a regular file that is not a symlink, and its size.\"\"\"\n    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)\n    try:\n        st = os.fstat(fd)\n        if not stat.S_ISREG(st.st_mode):\n            return None, 0\n        data = b\"\"\n        while len(data) < limit:\n            chunk = os.read(fd, limit - len(data))\n            if not chunk:\n                break\n            data += chunk\n        return data, st.st_size\n    finally:\n        os.close(fd)\n\n\ndef plain_name(s, most):\n    return (isinstance(s, str) and 0 < len(s) <= most and \"/\" not in s and \"\\\\\" not in s\n            and \"\\0\" not in s and not s.startswith(\".\") and s.isprintable())\n\n\ndef image_size(head):\n    \"\"\"(width, height) from the first bytes of a PNG or WebP, else None.\"\"\"\n    if head[:8] == b\"\\x89PNG\\r\\n\\x1a\\n\" and head[12:16] == b\"IHDR\" and len(head) >= 24:\n        return int.from_bytes(head[16:20], \"big\"), int.from_bytes(head[20:24], \"big\")\n    if head[:4] == b\"RIFF\" and head[8:12] == b\"WEBP\" and len(head) >= 30:\n        kind = head[12:16]\n        if kind == b\"VP8X\":\n            return 1 + int.from_bytes(head[24:27], \"little\"), 1 + int.from_bytes(head[27:30], \"little\")\n        if kind == b\"VP8L\" and head[20] == 0x2F:\n            bits = int.from_bytes(head[21:25], \"little\")\n            return (bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1\n        if kind == b\"VP8 \" and head[23:26] == b\"\\x9d\\x01\\x2a\":\n            return (int.from_bytes(head[26:28], \"little\") & 0x3FFF,\n                    int.from_bytes(head[28:30], \"little\") & 0x3FFF)\n    return None\n\n\ndef inspect(root, name):\n    try:\n        if not plain_name(name, 128):\n            return None\n        folder = os.path.join(root, name)\n        if not stat.S_ISDIR(os.lstat(folder).st_mode):\n            return None\n        raw, size = read_regular(os.path.join(folder, \"pet.json\"), MAX_JSON + 1)\n        if raw is None or size > MAX_JSON or len(raw) > MAX_JSON:\n            return None\n        meta = json.loads(raw.decode(\"utf-8\"))\n        if not isinstance(meta, dict):\n            return None\n        sheet = meta.get(\"spritesheetPath\")\n        if not plain_name(sheet, 255):\n            return None\n        head, size = read_regular(os.path.join(folder, sheet), 64)\n        if head is None or size > MAX_SHEET:\n            return None\n        wh = image_size(head)\n        if not wh or not (0 < wh[0] <= MAX_SIDE and 0 < wh[1] <= MAX_SIDE) or wh[0] * wh[1] > MAX_PIXELS:\n            return None\n        shown = meta.get(\"displayName\")\n        shown = \"\".join(c for c in shown if c.isprintable()).strip()[:80] if isinstance(shown, str) else \"\"\n        return {\"id\": name, \"name\": shown or name, \"dir\": folder, \"sheet\": sheet}\n    except (OSError, ValueError, RecursionError, MemoryError):\n        return None\n\n\ndef main(argv):\n    root = argv[1] if len(argv) > 1 else \"\"\n    picked = argv[2] if len(argv) > 2 else \"\"\n    out = {\"picked\": None, \"squad\": []}\n    if root and os.path.isabs(root):\n        if picked:\n            out[\"picked\"] = inspect(root, picked)\n        try:\n            with os.scandir(root) as it:\n                names = []\n                for n, entry in enumerate(it):\n                    if n >= MAX_ENTRIES:\n                        break\n                    names.append(entry.name)\n        except OSError:\n            names = []\n        for name in sorted(names):\n            if len(out[\"squad\"]) >= MAX_PETS:\n                break\n            pet = inspect(root, name)\n            if pet:\n                out[\"squad\"].append(pet)\n    sys.stdout.write(json.dumps(out))\n\n\nmain(sys.argv)\n"
  // SCRIPT-END
  property var _scanResult: ({ "picked": null, "squad": [] })
  property string _scanFor: ""          // "<petsDir>\n<petId>" the result belongs to
  property bool _scanAgain: false
  readonly property string _scanKey: installed && petsDir !== "" ? petsDir + "\n" + petId : ""
  on_ScanKeyChanged: _rescan()
  Component.onCompleted: _rescan()
  function _rescan() {
    if (_scanKey === "") {
      _scanResult = ({ "picked": null, "squad": [] })
      _scanFor = ""
      return
    }
    if (_scan.running) { _scanAgain = true; return }
    _scan.key = _scanKey
    _scan.command = ["/usr/bin/python3", "-I", "-c", _scanScript, petsDir, petId]
    _scan.running = true
    _scanDeadline.restart()
  }
  readonly property Process _scan: Process {
    property string key: ""
    stdout: StdioCollector { id: _scanOut; waitForEnd: true }
    onExited: function (code) {
      r._scanDeadline.stop()
      var res = null
      try {
        var raw = _scanOut.text || ""
        if (code === 0 && raw.length <= 65536) res = JSON.parse(raw)
      } catch (e) { res = null }
      var ok = res && typeof res === "object" && Array.isArray(res.squad)
      r._scanResult = ok ? res : ({ "picked": null, "squad": [] })
      r._scanFor = key
      if (r._scanAgain || key !== r._scanKey) { r._scanAgain = false; r._rescan() }
    }
  }
  // a look that has not answered in five seconds is abandoned
  readonly property Timer _scanDeadline: Timer {
    interval: 5000
    onTriggered: if (r._scan.running) r._scan.signal(9)
  }
  // the picked pet's metadata changing means look again; this watches the
  // file without ever reading it
  readonly property FileView _petWatch: FileView {
    path: r.petDir !== "" ? r.petDir + "/pet.json" : ""
    preload: false
    watchChanges: true
    printErrors: false
    onFileChanged: r._rescan()
  }
  readonly property var _squadRaw: _scanFor === _scanKey && Array.isArray(_scanResult.squad) ? _scanResult.squad : []
  // a file:// url with each path segment escaped, so '#', '?' or '%' in a
  // folder name cannot change what the url points at
  function _fileUrl(dir, name) {
    var parts = (String(dir) + "/" + String(name)).split("/")
    for (var i = 0; i < parts.length; i++) parts[i] = encodeURIComponent(parts[i])
    return "file://" + parts.join("/")
  }

  // Resolved squad view: file:// sheet urls, the picked member flagged.
  readonly property var squadMembers: {
    var out = []
    for (var i = 0; i < r._squadRaw.length; i++) {
      var s = r._squadRaw[i]
      if (!s || typeof s.dir !== "string" || typeof s.sheet !== "string" || typeof s.id !== "string") continue
      if (s.sheet.indexOf("/") >= 0 || s.dir.indexOf(r.petsDir + "/") !== 0) continue
      out.push({
        id: s.id,
        name: s.name || s.id,
        picked: s.id === r.petId,
        sheetUrl: Qt.resolvedUrl(r._fileUrl(s.dir, s.sheet))
      })
    }
    // the picked pet leads; never duplicate it below
    out.sort(function (a, b) { return (b.picked === true) - (a.picked === true) })
    return out
  }

  // ---- the picked pet: only what the bounded look accepted ---------------------
  readonly property var _meta: {
    var p = _scanFor === _scanKey ? _scanResult.picked : null
    if (!p || typeof p !== "object" || p.id !== petId) return null
    if (typeof p.dir !== "string" || typeof p.sheet !== "string" || p.sheet.indexOf("/") >= 0) return null
    if (p.dir !== petDir) return null
    return p
  }

  // Looked at, accepted, and the sheet is in the pet's own folder → a pet can perch.
  readonly property bool present: _meta !== null && petDir !== ""
  readonly property url sheetUrl: present ? Qt.resolvedUrl(_fileUrl(_meta.dir, _meta.sheet)) : ""
  readonly property string displayName:
    _meta && _meta.name ? String(_meta.name) : (petId || "Pet")
}

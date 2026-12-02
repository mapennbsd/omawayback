.pragma library

// omawayback bar widget: the logic, kept out of the QML so it can be tested
// on its own (tests/plugin.js). Everything here is pure: no Qt, no I/O.

var MAX_RECENT = 500
var MAX_TEXT = 300
var MAX_LINES = 20
var MAX_PATHS = 10

function str(v, max) {
  if (v === null || v === undefined) return ""
  var s = String(v)
  return s.length > (max || MAX_TEXT) ? s.slice(0, (max || MAX_TEXT) - 1) + "…" : s
}

function num(v) {
  var n = Number(v)
  return isFinite(n) && n >= 0 ? Math.floor(n) : 0
}

function strList(v, maxItems) {
  if (!Array.isArray(v)) return []
  var out = []
  for (var i = 0; i < v.length && out.length < maxItems; i++) {
    var s = str(v[i])
    if (s !== "") out.push(s)
  }
  return out
}

// status.json text -> a bounded, validated object, or null when the file is
// missing, not JSON, or a schema this widget does not know
function parse(text) {
  var raw
  try { raw = JSON.parse(String(text || "")) } catch (e) { return null }
  if (!raw || typeof raw !== "object" || raw.schema !== 1) return null
  var recent = []
  var list = Array.isArray(raw.recent) ? raw.recent : []
  for (var i = 0; i < list.length && recent.length < MAX_RECENT; i++) {
    var r = list[i]
    if (!r || typeof r !== "object") continue
    var commit = str(r.commit, 40)
    if (!/^[0-9a-f]{4,40}$/.test(commit)) continue
    recent.push({
      commit: commit,
      time: num(r.time),
      label: str(r.label),
      note: str(r.note),
      setup: strList(r.setup, MAX_LINES),
      etc: num(r.etc),
      files: num(r.files),
      paths: strList(r.paths, MAX_PATHS)
    })
  }
  var j = raw.journal && typeof raw.journal === "object" ? raw.journal : {}
  var om = raw.omarchy && typeof raw.omarchy === "object" ? raw.omarchy : null
  var bin = str(raw.bin, 4096)
  return {
    host: str(raw.host, 64),
    version: str(raw.version, 32),
    bin: /^\/[A-Za-z0-9._\/+-]+$/.test(bin) ? bin : "",
    generated: num(raw.generated),
    lastRun: num(raw.last_run),
    lastOk: num(raw.last_ok),
    result: str(raw.result, 32),
    text: str(raw.text),
    captures: num(j.captures),
    first: num(j.first),
    last: num(j.last),
    bytes: num(j.bytes),
    recent: recent,
    omarchy: om === null ? null : {
      version: str(om.version, 64),
      theme: str(om.theme, 128),
      migrationsPending: num(om.migrations_pending),
      hyprlandErrors: num(om.hyprland_config_errors),
      merge: strList(om.merge, 50)
    }
  }
}

// "none" (no status yet), "failed", "stale" (no good capture for staleHours),
// or "ok"
function state(s, now, staleHours) {
  if (!s || !s.lastRun) return "none"
  if (s.result === "failed") return "failed"
  var limit = Math.max(1, num(staleHours) || 3) * 3600
  if (!s.lastOk || now - s.lastOk > limit) return "stale"
  return "ok"
}

// a capture worth reading about: setup lines, /etc, a name or a note
function notable(e) {
  return e.setup.length > 0 || e.etc > 0 || e.label !== "" || e.note !== ""
}

// mode: "setup" (Setup and /etc), "all" (Every change), "off"
function badgeMode(setting) {
  var v = String(setting || "").toLowerCase()
  if (v === "off") return "off"
  if (v.indexOf("every") === 0 || v === "all") return "all"
  return "setup"
}

function counts(e, mode) {
  if (mode === "off") return false
  if (e.setup.length > 0 || e.etc > 0) return true
  return mode === "all" && (e.files > 0 || e.label !== "" || e.note !== "")
}

function since(s, seen) {
  if (!s) return []
  return s.recent.filter(function(e) { return e.time > seen })
}

function unseenCount(s, seen, mode) {
  return since(s, seen).filter(function(e) { return counts(e, mode) }).length
}

function newest(s) {
  if (!s) return 0
  return s.recent.length > 0 ? s.recent[0].time : s.last
}

// the panel's list: the notable captures after `seen`, and how many others
// changed files only; with nothing new, the last few notable ones
function digest(s, seen, fallback) {
  var fresh = since(s, seen)
  var shown = fresh.filter(notable)
  var quiet = fresh.length - shown.length
  if (shown.length > 0 || quiet > 0) return { isNew: true, entries: shown, filesOnly: quiet }
  var older = s ? s.recent.filter(notable).slice(0, fallback || 5) : []
  return { isNew: false, entries: older, filesOnly: 0 }
}

// what a capture row says first: its name, else its first setup line, else
// the files it changed (key and count for the caller to translate)
function title(e) {
  if (e.label !== "") return { text: e.label }
  if (e.setup.length > 0) return { text: e.setup[0] }
  if (e.etc > 0) return { key: "row.etcFiles", count: e.etc }
  return { key: "row.files", count: e.files }
}

function detail(e) {
  var lines = e.label !== "" ? e.setup : e.setup.slice(1)
  if (e.note !== "") lines = lines.concat(["note: " + e.note])
  return lines.slice(0, 4)
}

// shell quoting for the floating terminal, which runs its argument with bash -c
function shq(s) {
  return "'" + String(s).replace(/'/g, "'\\''") + "'"
}

function command(s, action, commit) {
  var pw = shq(s && s.bin ? s.bin : "omawayback")
  switch (action) {
  case "capture":
    return "read -rp " + shq("Name this capture (Enter for none): ") + " n; " + pw + " -v ${n:+-m \"$n\"}"
  case "changes": return pw + " changes"
  case "show": return pw + " show"
  case "merge": return pw + " merge"
  case "status": return pw + " status; echo; " + pw + " log -n 20"
  case "diff":
    return /^[0-9a-f]{4,40}$/.test(String(commit || "")) ? pw + " diff " + commit : ""
  }
  return ""
}

function megabytes(bytes) {
  return Math.round(num(bytes) / 1048576)
}

function days(s, now) {
  return s && s.first ? Math.max(1, Math.round((now - s.first) / 86400)) : 0
}

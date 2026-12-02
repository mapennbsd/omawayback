// The bar widget's logic (plugin/Model.js), outside Qt: node tests/plugin.js
"use strict"
const fs = require("fs")
const path = require("path")
const vm = require("vm")

const src = fs.readFileSync(path.join(__dirname, "..", "plugin", "Model.js"), "utf8")
  .replace(/^\.pragma library\s*$/m, "")
const M = {}
vm.runInNewContext(src + "\nObject.assign(M, { parse, state, notable, badgeMode, counts, unseenCount, newest, digest, title, detail, shq, command, num, days, megabytes })", { M })

let pass = 0, fail = 0
function check(name, cond) {
  if (cond) { console.log("PASS: plugin: " + name); pass++ }
  else { console.log("FAIL: plugin: " + name); fail++ }
}

const now = 1800000000
const entry = (o) => Object.assign({ commit: "abc1234", time: now - 60, label: null, note: null, setup: [], etc: 0, files: 0, paths: [] }, o)
const doc = (o) => JSON.stringify(Object.assign({
  schema: 1, version: "0.17.0", host: "box", bin: "/home/u/.local/bin/omawayback", generated: now,
  last_run: now - 60, last_ok: now - 60, result: "committed", text: "1 paths changed",
  journal: { captures: 10, first: now - 10 * 86400, last: now - 60, commit: "abc1234", bytes: 3 * 1048576 },
  counts: {}, recent: [], omarchy: null
}, o))

// parsing and bounds
check("not JSON is null", M.parse("{nope") === null)
check("unknown schema is null", M.parse(JSON.stringify({ schema: 2 })) === null)
const s0 = M.parse(doc({ recent: [entry({ setup: ["packages added: x"] })] }))
check("parses a document", s0 && s0.host === "box" && s0.recent.length === 1 && s0.captures === 10)
check("null label and note become empty", s0.recent[0].label === "" && s0.recent[0].note === "")
const many = []
for (let i = 0; i < 700; i++) many.push(entry({ time: now - i }))
check("recent capped at 500", M.parse(doc({ recent: many })).recent.length === 500)
check("long text cut", M.parse(doc({ recent: [entry({ label: "x".repeat(5000) })] })).recent[0].label.length === 300)
check("bad commit dropped", M.parse(doc({ recent: [entry({ commit: "zz; rm -rf ~" })] })).recent.length === 0)
check("negative and junk numbers are 0", M.num(-5) === 0 && M.num("x") === 0 && M.num(Infinity) === 0)
check("markup kept as text, not interpreted", M.parse(doc({ recent: [entry({ label: "<img src=x>" })] })).recent[0].label === "<img src=x>")
check("a bin with shell characters is refused", M.parse(doc({ bin: "/tmp/$(id)" })).bin === "")
check("a relative bin is refused", M.parse(doc({ bin: "omawayback" })).bin === "")
check("too many setup lines capped", M.parse(doc({ recent: [entry({ setup: Array(50).fill("l") })] })).recent[0].setup.length === 20)

// state
check("no status: none", M.state(null, now, 3) === "none")
check("ok", M.state(s0, now, 3) === "ok")
check("failed", M.state(M.parse(doc({ result: "failed" })), now, 3) === "failed")
check("stale after the hours given", M.state(M.parse(doc({ last_ok: now - 4 * 3600 })), now, 3) === "stale")
check("not stale within them", M.state(M.parse(doc({ last_ok: now - 2 * 3600 })), now, 3) === "ok")
check("bad staleHours falls back to 3", M.state(M.parse(doc({ last_ok: now - 4 * 3600 })), now, "x") === "stale")

// badge counts
const s1 = M.parse(doc({ recent: [
  entry({ commit: "a000001", time: now - 10, files: 1, paths: ["~/.hermes/cron/jobs.json"] }),
  entry({ commit: "a000002", time: now - 20, setup: ["packages upgraded 3: a 1 -> 2"], files: 0 }),
  entry({ commit: "a000003", time: now - 30, etc: 2 }),
  entry({ commit: "a000004", time: now - 40, label: "before update" }),
  entry({ commit: "a000005", time: now - 9000, setup: ["omarchy theme a -> b"] })
] }))
check("mode names", M.badgeMode("Setup and /etc") === "setup" && M.badgeMode("Every change") === "all" && M.badgeMode("Off") === "off" && M.badgeMode(undefined) === "setup")
check("setup mode: setup and /etc only", M.unseenCount(s1, now - 100, "setup") === 2)
check("all mode: files and names too", M.unseenCount(s1, now - 100, "all") === 4)
check("off: nothing", M.unseenCount(s1, now - 100, "off") === 0)
check("seen moves the count", M.unseenCount(s1, now - 25, "setup") === 1)
check("newest", M.newest(s1) === now - 10)
check("newest without recent: the last capture", M.newest(M.parse(doc({}))) === now - 60)

// the panel's list
const d1 = M.digest(s1, now - 100, 5)
check("digest: notable since, files-only folded", d1.isNew && d1.entries.length === 3 && d1.filesOnly === 1)
const d2 = M.digest(s1, now, 5)
check("digest: nothing new shows the recent notable ones", !d2.isNew && d2.entries.length === 4 && d2.entries[0].commit === "a000002")
check("digest: no status", M.digest(null, 0, 5).entries.length === 0)

// rows
check("title: label first", M.title(s1.recent[3]).text === "before update")
check("title: else the first setup line", M.title(s1.recent[1]).text === "packages upgraded 3: a 1 -> 2")
check("title: else /etc count", M.title(s1.recent[2]).key === "row.etcFiles" && M.title(s1.recent[2]).count === 2)
check("detail: the rest of the setup lines and the note",
  JSON.stringify(M.detail(M.parse(doc({ recent: [entry({ setup: ["a", "b"], note: "why" })] })).recent[0])) === JSON.stringify(["b", "note: why"]))

// commands for the floating terminal
check("shq quotes single quotes", M.shq("it's") === "'it'\\''s'")
check("changes uses the bin", M.command(s0, "changes") === "'/home/u/.local/bin/omawayback' changes")
check("no bin: by name", M.command(M.parse(doc({ bin: "" })), "show") === "'omawayback' show")
check("diff takes a hash", M.command(s0, "diff", "abc1234") === "'/home/u/.local/bin/omawayback' diff abc1234")
check("diff refuses anything else", M.command(s0, "diff", "abc; rm -rf ~") === "")
check("unknown action: nothing", M.command(s0, "restore") === "")
check("capture asks for a name", /read -rp .* -v \$\{n:\+-m "\$n"\}$/.test(M.command(s0, "capture")))

// footer
check("days and megabytes", M.days(s0, now) === 10 && M.megabytes(s0.bytes) === 3)

console.log(pass + " passed, " + fail + " failed")
process.exit(fail ? 1 : 0)

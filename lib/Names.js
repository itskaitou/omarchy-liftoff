.pragma library

// The names given to workspaces. Pure: no QML, no Hyprland. bin/liftoff reads and
// writes the same file, with the same rules.
//
// file:  { version, session, names: { "<workspace>": "Trading" }, recent: [...] }
// Windows do not outlive a Hyprland session, so neither do the names of the
// workspaces they were on. What was typed lately does.

var LONGEST = 40
var RECENT = 20

// Whole characters: an emoji is two in a string, and half of one is nothing. QML's
// Array.from takes them apart, so not that.
function clean(name) {
  var text = String(name === null || name === undefined ? "" : name).replace(/[\s\u0000-\u001f\u007f]+/g, " ").trim()
  return (text.match(/[\ud800-\udbff][\udc00-\udfff]|[^\ud800-\udfff]/g) || []).slice(0, LONGEST).join("").trim()
}
// How long a field may get, which counts an emoji as two.
function room(text) { return LONGEST + (text.match(/[\ud800-\udbff][\udc00-\udfff]/g) || []).length }

function parse(text, session) {
  var d = null, out = { names: {}, recent: [] }
  try { d = JSON.parse(text) } catch (e) {}
  if (!d || typeof d !== "object") return out
  if (Array.isArray(d.recent)) out.recent = d.recent.map(clean).filter(function(n) { return n }).slice(0, RECENT)
  if (d.session === session && d.names && typeof d.names === "object")
    for (var k in d.names) if (/^[1-9][0-9]*$/.test(k) && typeof d.names[k] === "string" && clean(d.names[k])) out.names[k] = clean(d.names[k])
  return out
}
function write(d, session) { return JSON.stringify({ version: 1, session: session, names: d.names, recent: d.recent }, null, 2) + "\n" }

// An empty name takes it away.
function set(names, ws, name) {
  var out = Object.assign({}, names), n = clean(name)
  if (n) out[ws] = n
  else delete out[ws]
  return out
}
function remember(recent, name) {
  var n = clean(name)
  if (!n) return recent
  return [n].concat(recent.filter(function(r) { return r !== n })).slice(0, RECENT)
}

// Every name goes along with its workspace. map: old number -> new, for those that
// change. One in gone loses its name, and so does whatever was at a number in fresh.
function renumber(names, map, gone, fresh) {
  var out = {}
  for (var k in names) {
    if (gone && gone.indexOf(Number(k)) !== -1) continue
    out[map[k] || k] = names[k]
  }
  ;(fresh || []).forEach(function(n) { delete out[n] })
  return out
}
function swap(names, a, b) {
  var map = {}
  map[a] = b; map[b] = a
  return renumber(names, map)
}

// Which names have to go: of workspaces that are no more, or lost their last window.
// One that was empty when it got its name keeps it for as long as it is there.
// used and there: { number: true }, those with windows and those that exist;
// had: those that had windows before.
function stale(names, used, there, had) {
  return Object.keys(names).filter(function(k) { return !used[k] && (had[k] || !there[k]) }).map(Number)
}

function same(a, b) {
  var k = Object.keys(a)
  return k.length === Object.keys(b).length && k.every(function(n) { return a[n] === b[n] })
}

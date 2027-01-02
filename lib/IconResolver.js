.pragma library
// Desktop-entry index adapted from expose.window-overview (MIT); see ../THIRD_PARTY_NOTICES.md.

function normalize(value) {
  var result = String(value === undefined || value === null ? "" : value).trim().toLowerCase()
  return result.slice(-8) === ".desktop" ? result.slice(0, -8) : result
}

function webHostOf(value) {
  var key = String(value === undefined || value === null ? "" : value).trim().toLowerCase()
  var end = key.indexOf("__")
  if (key.indexOf("chrome-") !== 0 || end <= "chrome-".length)
    return ""
  return key.slice(0, end + 2)
}

function buildIndex(entries) {
  var byId = Object.create(null)
  var byStartupClass = Object.create(null)
  var byExecAppId = Object.create(null)
  var byTerminalCmd = Object.create(null)
  var byWebHost = Object.create(null)
  var byAgentName = Object.create(null)
  var byName = Object.create(null)
  var list = entries || []

  for (var index = 0; index < list.length; index++) {
    var entry = list[index]
    if (!entry || entry.noDisplay)
      continue

    var idKey = normalize(entry.id)
    if (idKey && !(idKey in byId))
      byId[idKey] = entry

    var startupKey = normalize(entry.startupClass)
    if (startupKey && !(startupKey in byStartupClass))
      byStartupClass[startupKey] = entry

    var words = String(entry.execString || "").split(/\s+/)
    for (var w = 0; w < words.length; w++) {
      if (words[w].indexOf("--app-id=") === 0) {
        var execAppId = normalize(words[w].slice("--app-id=".length))
        if (execAppId && !(execAppId in byExecAppId))
          byExecAppId[execAppId] = entry
      }
    }

    if (entry.runInTerminal && entry.command && entry.command[0]) {
      var prog = String(entry.command[0])
      var cmdKey = normalize(prog.slice(prog.lastIndexOf("/") + 1))
      if (cmdKey && !(cmdKey in byTerminalCmd))
        byTerminalCmd[cmdKey] = entry
    }

    var webHost = webHostOf(entry.startupClass)
    if (webHost && !(webHost in byWebHost))
      byWebHost[webHost] = entry

    var nameKey = normalize(entry.name)
    if (idKey.indexOf("omarchy-agent-") === 0 && String(entry.icon || "").trim() && nameKey && !(nameKey in byAgentName))
      byAgentName[nameKey] = entry

    if (nameKey) {
      if (!(nameKey in byName))
        byName[nameKey] = entry
      else if (byName[nameKey] && String(byName[nameKey].icon || "") !== String(entry.icon || ""))
        byName[nameKey] = null
    }
  }

  return {
    byId: byId,
    byStartupClass: byStartupClass,
    byExecAppId: byExecAppId,
    byTerminalCmd: byTerminalCmd,
    byWebHost: byWebHost,
    byAgentName: byAgentName,
    byName: byName
  }
}

function findInIndex(index, candidates) {
  if (!index || !candidates || !candidates.length)
    return null

  var normalized = []
  for (var i = 0; i < candidates.length; i++)
    normalized.push(normalize(candidates[i]))

  for (var i1 = 0; i1 < normalized.length; i1++) {
    var k1 = normalized[i1]
    if (k1 in index.byId)
      return index.byId[k1]
  }

  for (var i2 = 0; i2 < normalized.length; i2++) {
    var k2 = normalized[i2]
    if (k2 in index.byStartupClass)
      return index.byStartupClass[k2]
  }

  for (var i3 = 0; i3 < normalized.length; i3++) {
    var k3 = normalized[i3]
    if (index.byExecAppId && k3 in index.byExecAppId)
      return index.byExecAppId[k3]
  }

  for (var i4 = 0; i4 < normalized.length; i4++) {
    var host = webHostOf(normalized[i4])
    if (host && index.byWebHost && host in index.byWebHost)
      return index.byWebHost[host]
  }

  for (var i5 = 0; i5 < normalized.length; i5++) {
    var k5 = normalized[i5]
    if (k5.indexOf("org.omarchy.") === 0 && index.byTerminalCmd) {
      var suffix = k5.slice("org.omarchy.".length)
      if (suffix && suffix in index.byTerminalCmd)
        return index.byTerminalCmd[suffix]
    }
  }

  for (var i6 = 0; i6 < normalized.length; i6++) {
    var k6 = normalized[i6]
    if (k6 in index.byName && index.byName[k6])
      return index.byName[k6]
  }

  return null
}

function findEntry(entries, candidates) {
  return findInIndex(buildIndex(entries), candidates)
}

function findAgentByTitle(index, title) {
  if (!index || !index.byAgentName || !title)
    return null
  var clean = String(title).replace(/^[\s◆◇●○•▸►▶★☆✦✧·\-]+/, "").trim().toLowerCase()
  if (!clean)
    return null
  if (clean in index.byAgentName)
    return index.byAgentName[clean]
  var parts = clean.split(/\s+[—–\-|]\s+/)
  if (parts.length > 1) {
    var first = parts[0].trim()
    if (first && first in index.byAgentName)
      return index.byAgentName[first]
  }
  return null
}

function iconCandidates(index, cls, title, initialClass, appId) {
  var rawInputs = [appId, cls, initialClass]
  var candidates = []
  for (var i = 0; i < rawInputs.length; i++) {
    var c = normalize(rawInputs[i])
    if (c && candidates.indexOf(c) === -1)
      candidates.push(c)
  }

  var names = []
  function add(name) {
    var s = String(name === undefined || name === null ? "" : name).trim()
    if (s && names.indexOf(s) === -1)
      names.push(s)
  }

  if (candidates.indexOf("org.omarchy.agent") !== -1 && title) {
    var agentEntry = findAgentByTitle(index, title)
    if (agentEntry && agentEntry.icon)
      add(agentEntry.icon)
  }

  var entry = findInIndex(index, candidates)
  if (entry && entry.icon)
    add(entry.icon)

  for (var j = 0; j < candidates.length; j++) {
    var cand = candidates[j]
    if (cand.indexOf("org.omarchy.") === 0) {
      var suffix = cand.slice("org.omarchy.".length)
      if (suffix) {
        add("omarchy-" + suffix)
        if (suffix !== "omarchy")
          add(suffix)
      }
      add("omarchy")
    }
  }

  if (candidates.indexOf("omarchy") !== -1)
    add("omarchy")

  for (var r = 0; r < rawInputs.length; r++) {
    var raw = String(rawInputs[r] === undefined || rawInputs[r] === null ? "" : rawInputs[r]).trim()
    if (raw) {
      add(raw)
      add(raw.toLowerCase())
    }
  }

  return names
}

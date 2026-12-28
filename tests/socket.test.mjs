// bin/liftoff asks Hyprland itself where there is one, rather than start hyprctl for every question.
import { test } from "node:test"
import assert from "node:assert/strict"
import { spawn } from "node:child_process"
import { createServer } from "node:net"
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const cli = fileURLToPath(new URL("../bin/liftoff", import.meta.url)), skip = existsSync("/usr/bin/hyprctl") ? false : "no hyprctl here"
const monitor = { id: 0, name: "ONE", focused: true, width: 1600, height: 1000, scale: 1, x: 0, y: 0, reserved: [0, 0, 0, 0], transform: 0, activeWorkspace: { id: 1, name: "1" } }
const answers = {
  "j/monitors": JSON.stringify([monitor]),
  "j/workspaces": JSON.stringify([{ id: 1, name: "1", monitor: "ONE", monitorID: 0, windows: 1 }]),
  "j/clients": JSON.stringify([{ address: "0xa1", class: "foot", initialClass: "foot", title: "Ünï — \"quoted\"" + "x".repeat(200000), pid: 1, mapped: true, hidden: false, floating: false, fullscreen: 0, focusHistoryID: 0, monitor: 0, at: [0, 0], size: [800, 600], grouped: [], workspace: { id: 1, name: "1" } }]),
}
async function desk(answer, more = {}) {
  const dir = mkdtempSync(join(tmpdir(), "lo-")), asked = [], home = join(dir, "run/hypr/one")
  mkdirSync(home, { recursive: true })
  const server = createServer(c => c.on("error", () => {}).once("data", d => { asked.push(String(d)); answer(c, String(d)) }))
  await new Promise(r => server.listen(join(home, ".socket.sock"), r))
  const run = (...args) => new Promise(r => {
    let out = "", err = ""
    const p = spawn(cli, args, { env: { PATH: "/usr/bin:/bin", HOME: dir, XDG_RUNTIME_DIR: join(dir, "run"), HYPRLAND_INSTANCE_SIGNATURE: "one", ...more } })
    p.stdout.on("data", x => out += x); p.stderr.on("data", x => err += x); p.on("close", code => r({ code, out, err }))
  })
  return { dir, asked, run, end: () => { server.close(); rmSync(dir, { recursive: true, force: true }) } }
}

test("it reads the desktop from Hyprland's socket, also when that comes in pieces", { skip }, async () => {
  const d = await desk((c, q) => { const b = Buffer.from(answers[q] || "ok"); for (let i = 0; i < b.length; i += 30001) c.write(b.subarray(i, i + 30001)); c.end() })
  try {
    const r = await d.run("state", "--json")
    assert.equal(r.code, 0, r.err)
    assert.ok(JSON.parse(r.out).windows.some(w => w.title.startsWith("Ünï — \"quoted\"")), r.out.slice(0, 300))
    for (const q of Object.keys(answers)) assert.ok(d.asked.includes(q), q)
  } finally { d.end() }
})

test("one that hangs up says so, and is not asked twice", { skip }, async () => {
  const d = await desk(c => c.destroy())
  try {
    const r = await d.run("state")
    assert.notEqual(r.code, 0)
    assert.match(r.err, /did not answer/)
    assert.equal(d.asked.length, 1)
  } finally { d.end() }
})

test("somebody's own hyprctl is what is asked", { skip }, async () => {
  const d = await desk(c => c.end("[]"))
  try {
    mkdirSync(join(d.dir, "bin")); writeFileSync(join(d.dir, "bin/hyprctl"), "#!/bin/sh\necho '[]'\n", { mode: 0o755 })
    const r = await new Promise(r => { const p = spawn(cli, ["state"], { env: { PATH: join(d.dir, "bin") + ":/usr/bin:/bin", HOME: d.dir, XDG_RUNTIME_DIR: join(d.dir, "run"), HYPRLAND_INSTANCE_SIGNATURE: "one" }, stdio: "ignore" }); p.on("close", r) })
    assert.notEqual(r, null)
    assert.equal(d.asked.length, 0)
  } finally { d.end() }
})

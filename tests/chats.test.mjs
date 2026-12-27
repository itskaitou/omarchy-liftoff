// `liftoff save` and the chats in terminals: which one each is on, and the command that goes back to it.
import { mkdtempSync, mkdirSync, copyFileSync, chmodSync, readFileSync, writeFileSync, existsSync, rmSync, symlinkSync, utimesSync } from "node:fs"
import { spawnSync, spawn } from "node:child_process"
import { fileURLToPath } from "node:url"
import { tmpdir } from "node:os"
import { join } from "node:path"
import test, { after } from "node:test"
import assert from "node:assert/strict"

const here = p => fileURLToPath(new URL(p, import.meta.url)), cli = here("../bin/liftoff"), made = [], procs = []
after(() => { procs.forEach(p => { try { process.kill(p, "SIGKILL") } catch {} }); made.forEach(d => rmSync(d, { recursive: true, force: true })) })
const A = "0198c0de-1111-4222-8333-444455556666", B = "0198c0de-7777-4888-8999-aaaabbbbcccc"

// Becomes the command lines in a file, each started by the one before, by writing over its own.
const FAKE = `import ctypes, json, os, subprocess, sys, time
at, n = sys.argv[1], int(sys.argv[2]); spec = json.load(open(at)); line = spec["lines"][n]
if n + 1 < len(spec["lines"]): kid = subprocess.Popen([*sys.argv[:0], sys.executable, __file__, at, str(n + 1), "x" * 3000], start_new_session=n + 1 in spec["apart"])
else: kept = [open(p, "a") for p in spec["open"]]
f = open("/proc/self/stat").read().rpartition(")")[2].split(); start, end = int(f[45]), int(f[46])
new = b"\\0".join(a.encode() for a in line) + b"\\0"
ctypes.memmove(start, new.ljust(end - start, b"\\0"), end - start)
open(f"{at}.{n}", "w").write(str(os.getpid()))
time.sleep(60)
`
function desk() {
  const dir = mkdtempSync(join(tmpdir(), "liftoff-chats-")), at = (...p) => join(dir, ...p), windows = []
  made.push(dir)
  for (const d of ["bin", "state/omarchy", "config/omarchy/liftoff/tuis.d", "run/liftoff/resume", "api", "web app"]) mkdirSync(at(d), { recursive: true })
  copyFileSync(here("fake-hyprctl"), at("bin/hyprctl")); chmodSync(at("bin/hyprctl"), 0o755); writeFileSync(at("fake.py"), FAKE)
  const env = { ...process.env, PATH: at("bin") + ":" + process.env.PATH, FAKE_DESK: at("desk.json"), HOME: dir, SHELL: "/bin/bash", XDG_STATE_HOME: at("state"), XDG_CONFIG_HOME: at("config"), XDG_DATA_HOME: at("none"), XDG_DATA_DIRS: at("none"), XDG_RUNTIME_DIR: at("run"), HYPRLAND_INSTANCE_SIGNATURE: "one" }
  const run = args => {
    writeFileSync(at("desk.json"), JSON.stringify({ log: [], homes: {}, monitors: [{ name: "eDP-1", active: 1, focused: true }], windows }))
    const r = spawnSync(cli, args, { env, encoding: "utf8" }); assert.equal(r.status, 0, r.stderr); return r.stdout
  }
  let n = 0
  // A terminal with this in front: a command line, or a list of them. Gives the pids, the outermost first.
  const term = async (title, chain, { cwd = "api", open = [], apart = [], shell = true } = {}) => {
    const lines = Array.isArray(chain[0]) ? chain : [chain], spec = at("spec" + ++n), py = ["python3", at("fake.py"), spec, "0", "x".repeat(3000)]
    writeFileSync(spec, JSON.stringify({ lines, open, apart }))
    const p = spawn("python3", ["-c", "import pty,sys; pty.spawn(sys.argv[1:])", ...(shell ? ["bash", "--norc", "-ic", py.join(" ") + "; true"] : py)], { cwd: at(cwd), stdio: ["pipe", "ignore", "ignore"] })
    procs.push(p.pid); windows.push({ id: "0xc" + n, ws: 1, cls: "foot", title, pid: p.pid })
    for (let i = 0; i < 400 && !lines.every((_, k) => existsSync(`${spec}.${k}`) && readFileSync(`${spec}.${k}`, "utf8")); i++) await new Promise(r => setTimeout(r, 25))
    const pids = lines.map((_, k) => +readFileSync(`${spec}.${k}`, "utf8")); procs.push(...pids); return pids
  }
  const save = () => {
    const r = JSON.parse(run(["save", "--as", "Chats", "--dry-run", "--json"])), go = l => !l ? [] : l.split ? [...go(l.a), ...go(l.b)] : [l]
    return { notes: r.notes, text: JSON.stringify(r), of: Object.fromEntries(go(r.saved.layout).map(w => [w.title, w])) }
  }
  return { at, run, term, save, env, tell: (pid, what) => writeFileSync(at("run/liftoff/resume", String(pid)), typeof what === "string" ? what : JSON.stringify(what)),
    adapter: (file, what) => writeFileSync(at("config/omarchy/liftoff/tuis.d", file), typeof what === "string" ? what : JSON.stringify(what)) }
}

test("built in: by its own name or as a script, with an id, a session file, or neither", async () => {
  const d = desk(), nm = "/usr/lib/node_modules/", L = ["claude", "--continue"], jsonl = (...p) => { const f = d.at(...p); mkdirSync(join(f, ".."), { recursive: true }); writeFileSync(f, ""); return f }
  const cc = id => jsonl(".claude/projects/-api", id + ".jsonl"), cx = id => jsonl(".codex/sessions/2026/12/24", `rollout-2026-12-24T10-48-35-${id}.jsonl`)
  writeFileSync(d.at("api/a.py"), ""); writeFileSync(d.at("api/b.md"), ""); writeFileSync(d.at("api/.env"), ""); const own = jsonl("api/mine.jsonl")
  // command line, what is saved, and what else there is to it
  const all = [
    [["claude", "--resume", A], ["claude", "--resume", A]], [["claude", "-r", A, "fix it"], ["claude", "--resume", A]], [["claude", "--session-id=" + A], ["claude", "--resume", A]],
    [["claude", "--model", "opus", "a prompt"], L], [["claude", "--resume", A, "--fork-session"], L], [["node", nm + "@anthropic-ai/claude-code/cli.js", "--resume", A], ["claude", "--resume", A]],
    [["claude", "--resume", A], ["claude", "--resume", B], { open: [cc(B)] }], [["claude"], L, { open: [cc(A), cc(B)] }], [["claude", "-p", "hi"], undefined], [["claude", "mcp", "list"], undefined],
    [["codex", "resume", A], ["codex", "resume", A]], [["codex"], ["codex", "resume", "--last"]], [["node", "/usr/bin/codex", "resume", A], ["codex", "resume", A]], [["codex", "exec", "x"], undefined],
    [[["node", nm + "@openai/codex/bin/codex.js"], ["/opt/vendor/codex"]], ["codex", "resume", B], { open: [cx(B)] }],
    [["omp", "--resume", "sess42"], ["omp", "--resume", "sess42"]], [["bun", "/home/me/.bun/bin/omp", "-r", "sess42"], ["omp", "--resume", "sess42"]], [["bun", nm + "@oh-my-pi/pi-coding-agent/src/cli.ts"], ["omp", "--continue"]], [["omp", "--resume=../api/mine.jsonl"], ["omp", "--resume", own]],
    [[["npm", "exec", "omp@latest"], ["sh", "-c", "omp"], ["bun", "/x/.bin/omp", "--session", "s7"]], ["omp", "--continue"]],
    [["pi", "--session", "abc123"], ["pi", "--session", "abc123"]], [["pi", "--resume"], ["pi", "--continue"]], [["node", nm + "@earendil-works/pi-coding-agent/dist/bundle/cli.js", "--session-id", A], ["pi", "--session", A]], [["pi"], ["pi", "--session", A], { open: [jsonl(".pi/agent/sessions/--api--", `2026-12-24T10-48-35_${A}.jsonl`)] }], [["node", "/home/me/pi.js"], undefined],
    [["opencode", "-s", "ses_4fKq29"], ["opencode", "-s", "ses_4fKq29"]], [["/x/opencode.exe", "--session=ses_4fKq29"], ["opencode", "-s", "ses_4fKq29"]], [["opencode"], ["opencode", "-c"]], [["opencode", "serve"], undefined],
    [["gemini", "--resume", A], ["gemini", "--resume", A]], [["node", nm + "@google/gemini-cli/bundle/gemini.js", "-r", "5"], ["gemini", "--resume", "latest"]],
    [["python3", "/home/me/.local/bin/aider", "a.py", "--read", "b.md", "--env-file", ".env", "--openai-api-key", "sk-a1B2c3D4e5F6g7H8", "gone.py"], ["aider", "--restore-chat-history", "a.py", "--read", "b.md"]], [["uvx", "--from", "aider-chat", "aider"], ["aider", "--restore-chat-history"]], [["python3", "-m", "aider", "-m", "do it"], undefined],
    [["claude", "--resume", A], ["claude", "--resume", A], { shell: false }], [["nvim", "a.py"], ["nvim", "a.py"]], [["curl", "claude"], undefined], [["node", "-e", "claude"], undefined], [["python3", "claude-notes.py"], undefined],
    // what an editor has in it, or a chat runs out of sight, is not what the terminal is on
    [[["nvim", "a.py"], ["claude", "--resume", A]], ["nvim", "a.py"]], [["claude", "--resume", "sk-a1B2c3D4e5F6g7H8"], L]
  ]
  await Promise.all(all.map(([line, , o], i) => d.term("t" + i, line, o)))
  const r = d.save(); all.forEach(([line, want], i) => { assert.deepEqual(r.of["t" + i].cmd, want, JSON.stringify(line)); assert.equal(r.of["t" + i].cwd, "~/api") })
  assert.ok(!r.text.includes("sk-a1B2") && !r.text.includes("a prompt") && !r.text.includes("fix it"))
  assert.equal(r.notes.filter(n => n === "Which chat claude is on cannot be told: it will open the last one in ~/api.").length, 1, r.notes.join("\n"))
})
test("a program that says itself where it is", async () => {
  const d = desk(), key = "sk-a1B2c3D4e5F6g7H8", say = { cmd: ["my-tui", "--resume", "42"], cwd: d.at("web app") }, back = ["claude", "--resume", A]
  const [[obj], [list], [secret], [link], [old], [bad], [dir], , [gone], deep, apart, [first], [home]] = await Promise.all([
    d.term("obj", ["my-tui"]), d.term("list", ["claude", "--resume", A]), d.term("keyed", ["my-tui"]), d.term("link", back), d.term("old", back), d.term("bad", back), d.term("dir", back), d.term("none", ["my-tui"]), d.term("gone", ["my-tui"]),
    d.term("deep", [["sh", "start.sh"], ["bun", "x.ts"], ["my-tui"]]), d.term("apart", [back, ["my-tui"]], { apart: [1] }), d.term("first", ["mine", "--resume", "1"]), d.term("home", ["my-tui"])])
  d.tell(obj, say); d.tell(list, ["my-tui", "--resume", "7"]); d.tell(secret, { cmd: ["my-tui", "--api-key", key, "--resume", "42", "TOKEN=" + key, "https://me:pw@example.com/?token=" + key] })
  writeFileSync(d.at("elsewhere"), JSON.stringify(say)); symlinkSync(d.at("elsewhere"), d.at("run/liftoff/resume", String(link))); mkdirSync(d.at("run/liftoff/resume", String(dir)))
  d.tell(old, say); utimesSync(d.at("run/liftoff/resume", String(old)), 1e9, 1e9); d.tell(gone, { ...say, cwd: "/no/such/folder" }); d.tell(home, { ...say, cwd: "~/web app" })
  d.tell(deep[1], ["outer"]); d.tell(deep[2], ["inner", "it's; rm -rf x"]); d.tell(apart[1], say); d.adapter("mine.json", { match: "mine", id_flags: ["--resume"], resume: ["mine", "--resume", "{id}"] }); d.tell(first, ["mine", "--resume", "2"])
  let r = d.save(); const c = t => r.of[t].cmd
  assert.deepEqual([c("obj"), r.of.obj.cwd], [say.cmd, "~/web app"]); assert.deepEqual([c("list"), r.of.list.cwd], [["my-tui", "--resume", "7"], "~/api"]); assert.deepEqual(c("keyed"), ["my-tui", "--resume", "42", "https://example.com/"]); assert.ok(!r.text.includes(key)); assert.ok(r.notes.includes("my-tui: left out something that looks like a secret."))
  for (const t of ["link", "old", "bad", "dir", "apart"]) assert.deepEqual(c(t), back, t)
  assert.equal(c("none"), undefined); assert.deepEqual([c("gone"), r.of.gone.cwd], [say.cmd, "~/api"]); assert.equal(r.of.home.cwd, "~/web app"); assert.deepEqual(c("deep"), ["inner", "it's; rm -rf x"]); assert.deepEqual(c("first"), ["mine", "--resume", "2"], "before the user's own adapter")
  for (const what of ["{", "null", "5", "[]", '{"cmd": "my-tui -r 1"}', '{"cmd": []}', '{"cmd": ["a", 5]}', '{"cmd": [""]}', '{"cmd": ["--x"]}', '{"cmd": ["a\\nb"]}', '["my-tui", "\\u0000"]', "[".repeat(9000), JSON.stringify(["a", "b".repeat(70000)])]) { d.tell(bad, what); assert.deepEqual(d.save().of.bad.cmd, back, what.slice(0, 40)) }
  // another chat in the same program, and then none
  d.tell(obj, { ...say, cmd: ["my-tui", "--resume", "43"] }); assert.deepEqual(d.save().of.obj.cmd, ["my-tui", "--resume", "43"]); rmSync(d.at("run/liftoff/resume", String(obj))); assert.equal(d.save().of.obj.cmd, undefined)
})
test("adapters of your own: more programs, instead of a built-in, and mistakes in them", async () => {
  const d = desk(), log = d.at("sessions"); mkdirSync(log); writeFileSync(join(log, "s_9.jsonl"), "")
  const mine = { match: "my-tui", id_flags: ["--resume", "-r"], fd_regex: "/sessions/([A-Za-z0-9_-]+)\\.jsonl$", resume: ["my-tui", "--resume", "{id}"], continue: ["my-tui", "--continue"] }
  await Promise.all([d.term("flag", ["my-tui", "-r", "x1"]), d.term("fd", ["node", "/x/my-tui.js"], { open: [join(log, "s_9.jsonl")] }), d.term("last", ["my-tui"]), d.term("claude", ["claude", "--resume", A]), d.term("two", ["other"]), d.term("codex", ["codex"]), d.term("only", ["only"])])
  d.adapter("50-mine.json", mine); d.adapter("60-more.json", [{ match: ["claude", "cl"], id_flags: ["--resume"], resume: ["wrap", "claude", "--resume={id}"] }, { match: "other", continue: ["other", "--last", "--token", "abc"] }, { match: "only", id_flags: ["-r"], resume: ["only", "{id}"] }])
  d.adapter("70-late.json", { ...mine, resume: ["late", "{id}"] }); d.adapter("notes.txt", "x")
  const bad = { "a.json": "{", "b.json": "[5]", "c.json": { match: "codex" }, "d.json": { ...mine, match: 5 }, "e.json": { ...mine, resume: ["my-tui"] }, "f.json": { ...mine, fd_regex: "(" }, "g.json": { ...mine, fd_regex: "x" }, "h.json": { ...mine, resume: "my-tui {id}" } }
  for (const [f, what] of Object.entries(bad)) d.adapter(f, what)
  const r = d.save(), c = t => r.of[t].cmd
  assert.deepEqual([c("flag"), c("fd"), c("last")], [["my-tui", "--resume", "x1"], ["my-tui", "--resume", "s_9"], ["my-tui", "--continue"]]); assert.deepEqual(c("claude"), ["wrap", "claude", "--resume=" + A]); assert.deepEqual([c("two"), c("codex"), c("only")], [["other", "--last"], ["codex", "resume", "--last"], undefined])
  for (const f of Object.keys(bad)) assert.equal(r.notes.filter(n => n.startsWith(`~/config/omarchy/liftoff/tuis.d/${f} is left out: `)).length, 1, f)
  assert.ok(!r.notes.some(n => /50-mine|60-more|notes\.txt/.test(n)))
})
test("what is saved is what is opened, in its folder, with a shell after it", async () => {
  const d = desk(); writeFileSync(d.at("bin/foot"), "#!/bin/sh\n"); chmodSync(d.at("bin/foot"), 0o755)
  await d.term("one", ["omp", "--resume", "sess42"], { cwd: "web app" }); d.run(["save", "--as", "Chats"])
  const r = JSON.parse(d.run(["open", "chats", "--new", "--dry-run", "--json"])).windows[0]; assert.equal(r.cwd, d.at("web app")); assert.deepEqual(r.run, ["foot", "--working-directory=" + d.at("web app"), "/bin/bash", "-ic", "omp --resume sess42; exec /bin/bash"])
  const m = /\{\n    "match"[\s\S]*?\n  \}/.exec(d.run(["help", "save"])); d.adapter("x.json", m[0]); assert.deepEqual(d.save().notes, [], "the example in the help works as it is")
})

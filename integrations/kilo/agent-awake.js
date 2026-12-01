// Agent Awake plugin for Kilo (CLI and Kilo desktop, 7.x).
// Kilo loads plugins in the OpenCode 1.x format: one file in ~/.config/kilo/plugins/
// that exports a function returning hooks. Kilo desktop runs its own `kilo serve`
// with the same config, so this one file covers both.
// While any session is busy, it keeps a `caffeinate -i` child process alive.
// The Agent Awake service sees a caffeinate owned by a kilo process and keeps the
// Mac awake (lid closed too). When all sessions go idle, it stops.
// On load it writes a heartbeat file, so the Agent Awake app can show that the
// plugin is really loaded, not just copied.
// Install: the Agent Awake app copies this file to ~/.config/kilo/plugins/agent-awake.js
import { spawn } from "node:child_process"
import { mkdirSync, writeFileSync } from "node:fs"
import { homedir } from "node:os"
import { join } from "node:path"

const busy = new Set()
let child

function update() {
  if (busy.size > 0 && !child) {
    const c = spawn("/usr/bin/caffeinate", ["-i", "-w", String(process.pid)], { stdio: "ignore" })
    c.on("error", () => { if (child === c) child = undefined })
    // Only forget the child that actually exited: an old child's late exit event
    // must not orphan the one that replaced it.
    c.on("exit", () => { if (child === c) child = undefined })
    child = c
  } else if (busy.size === 0 && child) {
    child.kill()
    child = undefined
  }
}

const END = new Set(["session.idle", "session.deleted", "session.error"])

function onEvent(event) {
  const type = event?.type
  const p = event?.properties ?? {}
  const id = p.sessionID ?? p.info?.id
  if (!id) return
  if (type === "session.status") {
    if (p.status?.type === "idle") busy.delete(id)
    else busy.add(id) // busy, retry
  } else if (END.has(type)) busy.delete(id)
  else return
  update()
}

function heartbeat() {
  try {
    const dir = join(homedir(), "Library", "Application Support", "agent-awake")
    mkdirSync(dir, { recursive: true })
    writeFileSync(join(dir, "kilo-plugin"), `loaded=${Math.floor(Date.now() / 1000)}\nversion=1\n`)
  } catch {}
}

export const AgentAwake = async () => {
  heartbeat()
  return { event: async ({ event }) => onEvent(event) }
}

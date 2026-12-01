// Agent Awake plugin for OpenCode 2.x.
// While any session is executing, it keeps a `caffeinate -i` child process alive.
// The Agent Awake service sees a caffeinate owned by an opencode process and
// keeps the Mac awake (lid closed too). When all sessions go idle, it stops.
// On load it writes a heartbeat file, so the Agent Awake app can show that the
// plugin is really loaded, not just copied.
// Install: the Agent Awake app copies this folder to ~/.config/opencode/plugins/agent-awake/
import { Plugin } from "@opencode/plugin"
import { spawn, type ChildProcess } from "node:child_process"
import { mkdirSync, writeFileSync } from "node:fs"
import { homedir } from "node:os"
import { join } from "node:path"

const busy = new Set<string>()
let child: ChildProcess | undefined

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

const START = new Set(["session.execution.started"])
const END = new Set([
  "session.execution.succeeded", "session.execution.failed", "session.execution.interrupted",
  "session.idle", "session.deleted", "session.error",
])

function onEvent(event: any) {
  const type = event?.type
  const p = event?.data ?? event?.properties ?? {}
  const id = p.sessionID ?? p.info?.id
  if (!id) return
  if (START.has(type)) busy.add(id)
  else if (END.has(type)) busy.delete(id)
  else return
  update()
}

function heartbeat() {
  try {
    const dir = join(homedir(), "Library", "Application Support", "agent-awake")
    mkdirSync(dir, { recursive: true })
    writeFileSync(join(dir, "opencode-plugin"), `loaded=${Math.floor(Date.now() / 1000)}\nversion=2\n`)
  } catch {}
}

export default Plugin.define({
  id: "agent-awake",
  setup(ctx: any) {
    heartbeat()
    const controller = new AbortController()
    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({ signal: controller.signal })) onEvent(event)
      } catch {}
    })()
    return () => {
      controller.abort()
      busy.clear()
      update()
    }
  },
})

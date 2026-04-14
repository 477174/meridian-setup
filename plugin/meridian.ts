/**
 * Meridian OpenCode plugin.
 *
 * Injects headers into every Anthropic API request so the proxy can:
 *   1. Track sessions reliably (x-opencode-session / x-opencode-request)
 *   2. Select the right model tier per agent (x-opencode-agent-mode)
 *      — primary agents get sonnet[1m] / opus[1m] (full 1M context)
 *      — subagents get sonnet / opus (200k, preserves rate-limit budget)
 *
 * Registered automatically by install.sh in ~/.config/opencode/opencode.json.
 */

type Plugin = (input: any) => Promise<{
  "chat.headers"?: (
    input: {
      sessionID: string
      agent: string | { name?: string; mode?: string }
      model: { providerID: string }
      message: { id: string }
    },
    output: { headers: Record<string, string> },
  ) => Promise<void>
}>

const MeridianPlugin: Plugin = async () => {
  return {
    "chat.headers": async (incoming, output) => {
      if (incoming.model.providerID !== "anthropic") return

      output.headers["x-opencode-session"] = incoming.sessionID
      output.headers["x-opencode-request"] = incoming.message.id

      const agent = incoming.agent as { name?: string; mode?: string } | string
      output.headers["x-opencode-agent-mode"] =
        typeof agent === "object" ? (agent.mode ?? "primary") : "primary"

      const rawName =
        typeof agent === "object" ? (agent.name ?? "unknown") : String(agent)
      // Strip non-ASCII (zero-width chars cause "Header has invalid value" in undici).
      output.headers["x-opencode-agent-name"] =
        rawName.replace(/[^\x20-\x7E]/g, "").trim() || "unknown"
    },
  }
}

export default MeridianPlugin

# Meridian Setup

One-click installer that configures [Meridian](https://github.com/rynfar/meridian)
as a transparent Claude Max bridge for [OpenCode](https://opencode.ai).

Works on **Linux** and **Windows + WSL2**.

---

## What it does

Meridian is a local HTTP proxy that sits between OpenCode (or any Anthropic
API client) and the official `claude` CLI. It forwards requests through the
Claude Code SDK so they use your existing **Claude Max** credentials
(`~/.claude/.credentials.json`) instead of an API key, which:

- Avoids Extra Usage billing that third-party clients normally incur.
- Unlocks Opus 1M context for free on Max plans.
- Keeps your OAuth token local — nothing leaves the machine except the normal
  Anthropic API calls `claude` already makes.

This repo bundles:

1. A hardened **systemd user service** that runs Meridian on loopback with a
   generated API key.
2. A drop-in **`~/bin/opencode` wrapper** that auto-starts Meridian, does a
   health check, and injects `ANTHROPIC_BASE_URL` + `ANTHROPIC_API_KEY`
   before `exec`ing the real OpenCode binary. Falls back to direct OAuth
   mode if Meridian is unreachable.
3. A tiny **OpenCode plugin** that tags every Anthropic request with session
   / agent metadata Meridian uses for routing.
4. Sensible defaults for `profiles.json`, `sdk-features.json`,
   `settings.json` (thin-bridge mode — OpenCode keeps its own memory and
   prompt handling).

---

## Prerequisites

- Linux or **WSL2 with systemd enabled** (see [docs/WSL.md](docs/WSL.md))
- `node >= 20` (via `nvm`, `mise`, or system package) + `npm`
- `curl`, `jq`, `openssl` (all in stock Ubuntu)
- The **`claude` CLI** installed and logged in to your Claude Max account
  ([setup guide](https://docs.claude.com/en/docs/claude-code/setup))
- An **OpenCode** binary on `$PATH` (or at `~/.opencode/bin/opencode`)

> **Why claude first?** Meridian delegates to the real `claude` binary for
> authentication. If `~/.claude/.credentials.json` doesn't exist, Meridian
> has nothing to bridge.

---

## Install

```bash
git clone https://github.com/RobertWsp/meridian-setup.git
cd meridian-setup
./install.sh
```

Flags:

| Flag | Default | Description |
|------|---------|-------------|
| `--yes` / `-y`    | off  | Non-interactive; assume yes to all prompts. |
| `--port N`        | 3456 | Port Meridian listens on (loopback only). |
| `--skip-systemd`  | off  | Don't install/start the user service. |
| `--skip-plugin`   | off  | Don't touch `opencode.json`. |
| `--dry-run`       | off  | Print actions without executing. |

After install:

```bash
opencode                      # routed through Meridian automatically
systemctl --user status meridian.service
curl -H "x-api-key: $(cat ~/.config/meridian-api-key.txt)" \
     http://127.0.0.1:3456/health
```

---

## Uninstall

```bash
./uninstall.sh
```

Removes the service, wrapper, plugin registration, configs, and (optionally)
the npm package. Leaves `~/.claude/` alone.

---

## File layout on disk

After `install.sh` runs:

```
~/.config/meridian/
├── profiles.json           # points to ~/.claude
├── sdk-features.json       # thin-bridge defaults for OpenCode
└── settings.json           # activeProfile = main
~/.config/meridian.env                # MERIDIAN_API_KEY (0600)
~/.config/meridian-api-key.txt        # raw key for the wrapper (0600)
~/.config/systemd/user/meridian.service
~/.config/opencode/plugin/meridian.ts # session/agent header injection
~/bin/opencode                        # transparent wrapper
~/.local/share/meridian/              # logs + telemetry SQLite
```

---

## How the wrapper works

```
 you type:  opencode "fix the test"
              │
              ▼
   ~/bin/opencode (this repo's wrapper)
              │
              ├── is meridian.service active? → start if needed
              ├── curl GET /health with x-api-key → ok?
              │     ├─ yes → export ANTHROPIC_BASE_URL + API_KEY
              │     └─ no  → unset them (fall back to direct OAuth)
              ▼
   exec ~/.opencode/bin/opencode "fix the test"
              │
              ▼
   OpenCode → http://127.0.0.1:3456/v1/messages
              │
              ▼
   Meridian → Claude Code SDK → claude binary
              │
              ▼
   Anthropic API (billed as Claude Max, not Extra Usage)
```

The wrapper never talks to Anthropic directly and the API key file is
readable only by you (`0600`). Meridian binds to `127.0.0.1` exclusively
and requires the key on every request.

---

## Windows + WSL2

See [docs/WSL.md](docs/WSL.md). In short:

1. Enable `systemd=true` in `/etc/wsl.conf` inside the distro.
2. `wsl --shutdown` from PowerShell, start a new session.
3. Run `./install.sh` as normal.

If you can't or don't want systemd, pass `--skip-systemd` and start Meridian
manually when you need it:

```bash
source ~/.config/meridian.env
node $(npm root -g)/@rynfar/meridian/dist/cli.js &
```

The wrapper will still detect and use it.

---

## Troubleshooting

See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

Quick checks:

```bash
systemctl --user status meridian.service
journalctl --user -u meridian.service -n 100 --no-pager
tail -f ~/.local/share/meridian/meridian.log
tail -f ~/.local/share/meridian/opencode-wrapper.log
```

---

## Security notes

- API key is **generated locally** with `openssl rand -hex 32` and never
  leaves your machine. Stored 0600.
- Meridian binds to `127.0.0.1` only — no external network exposure.
- The systemd unit uses `ProtectSystem=strict`, `ProtectHome=read-only`,
  `NoNewPrivileges`, `RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6`,
  and an explicit `ReadWritePaths` allowlist.
- The wrapper falls back to direct OAuth if Meridian is unreachable — your
  OpenCode commands keep working even if the service crashes.

---

## Credits

- [rynfar/meridian](https://github.com/rynfar/meridian) — the proxy itself.
- [opencode.ai](https://opencode.ai) — the agentic coding TUI.

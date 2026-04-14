# Troubleshooting

## Diagnostic commands

```bash
# Service state
systemctl --user status meridian.service
journalctl --user -u meridian.service -n 100 --no-pager

# Live logs
tail -f ~/.local/share/meridian/meridian.log
tail -f ~/.local/share/meridian/opencode-wrapper.log

# Health probe
curl -v -H "x-api-key: $(cat ~/.config/meridian-api-key.txt)" \
     http://127.0.0.1:3456/health

# What is `opencode` actually running?
type -a opencode
readlink -f ~/bin/opencode
```

---

## "Meridian unreachable — running opencode in direct mode"

The wrapper prints this when the `/health` probe fails. Walk through:

1. **Is the service running?**

   ```bash
   systemctl --user is-active meridian.service
   ```

   If not: `systemctl --user start meridian.service`.

2. **Did it crash on startup?**

   ```bash
   journalctl --user -u meridian.service -n 50 --no-pager
   ```

   Look for `EADDRINUSE` (port conflict), `ENOENT` on the CLI path, or
   missing env vars.

3. **Does the API key file exist and is it readable?**

   ```bash
   ls -la ~/.config/meridian-api-key.txt   # must be -rw------- (0600)
   ```

4. **Is the port free?**

   ```bash
   ss -ltnp | grep 3456
   ```

   If another process holds 3456, re-run `./install.sh --port 3457` (the
   wrapper respects `MERIDIAN_PORT` in the env, but it's simpler to
   reinstall with the new port baked in).

---

## "Unable to connect" on the second request

Symptom: first request works, second hangs or errors. Cause: keep-alive
timeout was set to 0, closing connections between requests.

Check the unit:

```bash
grep IDLE_TIMEOUT ~/.config/systemd/user/meridian.service
```

Should read `MERIDIAN_IDLE_TIMEOUT_SECONDS=600`. If it's 0 or missing,
re-run `./install.sh` to regenerate.

---

## `opencode` doesn't use the wrapper

```bash
which opencode
```

If this isn't `~/bin/opencode`, then `~/bin` isn't first on PATH. Fix by
adding to your shell rc:

```bash
export PATH="$HOME/bin:$PATH"
```

Source it (`source ~/.bashrc`) and try again.

---

## Account shows "Extra Usage" in billing

This shouldn't happen with the bundled `sdk-features.json` — it runs in
thin-bridge mode and uses `MERIDIAN_SONNET_MODEL=sonnet` (200k) instead
of `sonnet[1m]`. Verify:

```bash
grep SONNET_MODEL ~/.config/systemd/user/meridian.service
cat ~/.config/meridian/sdk-features.json
```

Opus 1M is free on Max plans, so that one is fine.

If you *do* want Sonnet 1M and accept the Extra Usage billing, change the
unit to `MERIDIAN_SONNET_MODEL=sonnet[1m]` and restart the service.

---

## Token refresh failed / 401 from Anthropic

Meridian delegates auth to the real `claude` binary. If `claude` itself
can't refresh:

```bash
claude  # runs interactively, triggers re-login if needed
```

Re-login via the browser flow, then:

```bash
systemctl --user restart meridian.service
```

---

## `MERIDIAN_API_KEY missing` in logs

The env file wasn't loaded. Check:

```bash
ls -la ~/.config/meridian.env       # must exist, 0600
systemctl --user cat meridian.service | grep EnvironmentFile
```

The unit should contain `EnvironmentFile=%h/.config/meridian.env`. If the
file is empty or missing, re-run `./install.sh` — it regenerates it
without touching the existing key file.

---

## OpenCode says "plugin not found" / TypeScript error

The plugin path in `~/.config/opencode/opencode.json` must exist and be
readable. Check:

```bash
jq '.plugin' ~/.config/opencode/opencode.json
ls -la ~/.config/opencode/plugin/meridian.ts
```

If the file is missing, re-copy it:

```bash
cp plugin/meridian.ts ~/.config/opencode/plugin/meridian.ts
```

---

## I installed OpenCode after Meridian and now the wrapper points to the wrong binary

The wrapper auto-detects the real `opencode` binary at each invocation
(scanning `~/.opencode/bin`, mise shims, and `$PATH`, skipping itself). No
reinstall needed — just make sure the new binary is on PATH or at
`~/.opencode/bin/opencode`.

---

## Resetting everything

```bash
./uninstall.sh --yes
./install.sh
```

This nukes the service, wrapper, plugin registration, and configs, then
reinstalls fresh. `~/.claude/` is untouched — you keep your Claude Max
credentials.

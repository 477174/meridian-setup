# WSL2 Setup Guide

Meridian runs fine inside WSL2, but the auto-start story needs a couple of
one-time tweaks on the Windows side. Do these **before** running
`./install.sh`.

## 1. Make sure you're on WSL2

From PowerShell:

```powershell
wsl -l -v
```

Your distro must show `VERSION 2`. If it says `1`, upgrade it:

```powershell
wsl --set-version <DistroName> 2
```

## 2. Enable systemd in the distro

By default WSL2 starts distros without `systemd`. Meridian's user service
needs it. Inside the WSL distro:

```bash
sudo tee /etc/wsl.conf >/dev/null <<'EOF'
[boot]
systemd=true

[user]
default=%USER%
EOF
```

Replace `%USER%` with your Linux username (or delete the `[user]` block —
it's optional, but nice to make sure you aren't booting as root).

## 3. Restart WSL

From **PowerShell** (not inside WSL):

```powershell
wsl --shutdown
```

Then open a new WSL terminal. Verify systemd is up:

```bash
systemctl --user show-environment | head
# Should print variables, not an error.
ps -p 1 -o comm=
# Should print: systemd
```

If you see `init` instead of `systemd`, double-check `/etc/wsl.conf` and
repeat step 3.

## 4. Enable user lingering

`./install.sh` does this automatically (`loginctl enable-linger $USER`),
but in case it's skipped — WSL sometimes denies it without sudo — you can
run it manually:

```bash
sudo loginctl enable-linger "$USER"
```

Linger keeps `systemctl --user` services alive even when you don't have an
active login session, so `meridian.service` survives closing the terminal.

## 5. Install Node.js

Any Node ≥ 20 works. If you don't already have one:

```bash
# Option A: nvm
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.39.7/install.sh | bash
source ~/.bashrc
nvm install --lts

# Option B: mise
curl https://mise.run | sh
mise use -g node@lts
```

Verify:

```bash
node --version   # v20+ or v22+
npm --version
```

## 6. Install the `claude` CLI and log in

```bash
npm install -g @anthropic-ai/claude-code
claude  # prompts browser login on first run — use your Claude Max account
```

Check that `~/.claude/.credentials.json` exists:

```bash
ls -la ~/.claude/.credentials.json
```

## 7. Install OpenCode

Any of the official methods work. Easiest:

```bash
npm install -g opencode-ai
```

Confirm it's on your PATH:

```bash
which opencode
```

Note: once the Meridian wrapper is installed at `~/bin/opencode`, you want
`~/bin` to come **before** the npm global bin on PATH so the wrapper wins.
`./install.sh` warns you if that's not the case.

## 8. Run the installer

```bash
git clone https://github.com/RobertWsp/meridian-setup.git
cd meridian-setup
./install.sh
```

## Common WSL2 gotchas

### `systemctl --user` says "Failed to connect to bus"

Your shell didn't get a proper user session. Open a fresh terminal after
`wsl --shutdown` and try again. If it persists:

```bash
loginctl list-sessions
# If empty, logout and log back in via `su -l $USER`.
```

### Clock drift after Windows sleep

WSL2's clock can skew when Windows resumes from sleep. This confuses
Meridian's token refresh. Fix:

```bash
sudo hwclock -s
```

Or install `ntpdate` and run it on resume.

### `/mnt/c` permissions look weird

Irrelevant for Meridian (everything lives under `$HOME`), but if you see
`000` perms on Windows-mounted files, add to `/etc/wsl.conf`:

```ini
[automount]
options = "metadata,umask=22,fmask=11"
```

Then `wsl --shutdown` and restart.

### Firewall blocks Meridian

Meridian binds to `127.0.0.1` so Windows Defender shouldn't interfere.
If it does, explicitly allow `node.exe` or the WSL network adapter in
Windows Firewall → Advanced → Inbound rules.

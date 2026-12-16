# DeskGate (`desk-gate` + `DeskGate.app`)

A native macOS **Dynamic Notch** desktop-control gatekeeper and multi-agent arbiter for **Codex** (Computer Use + `agent-desktop`), **Gemini / Antigravity** (`agent-desktop` + desktop MCP tools), and **Claude Code** (`Bash` `agent-desktop` + MCP tools).

## Why DeskGate?

When AI coding agents take over your mouse and keyboard, they normally do it with zero warning — interrupting whatever you're typing or colliding with another agent. DeskGate sits in front of desktop tool calls via native lifecycle hooks:

- **Hardware-fused Dynamic Notch HUD (never steals keyboard focus)**:
  - Fuses into your MacBook hardware notch with concave shoulder fillets and symmetric left/right wings so zero text ever hides behind the camera cutout.
  - Automatically falls back to a sleek floating black island `8px` below the menu bar on external non-notch displays (or choose corner Liquid Glass in Settings).
- **Focus-only gating by default**:
  - Silent headless `agent-desktop` Accessibility queries (`snapshot`, headless `click`, `set-value`, etc.) pass invisibly without interrupting you.
  - Physical cursor/focus takeover (**Codex Computer Use**, `agent-desktop --headed`, `launch --activate`, `focus-window`, `mouse-*`, `drag`, `hover`) drops the Dynamic Notch automatically.
- **Configurable Countdown, Ask Every Time & Waiting Timer (`+30s` / `+1m` / `+5m`)**:
  - Default **10s Auto-Countdown** with a circular ring so you can lift your hands, or tap **Allow**, **Deny**, or **+30s / +1m / +5m**.
  - Waiting collapses to compact notch wings (`Gemini waiting · 4m 59s  [+30s] [Allow] [×]`) and re-expands cleanly into a fresh countdown before acting.
- **Exclusive Single-Agent Headed Coordination (Cooperative Hook Enforcement)**:
  - Coordinates hooked agents so only one agent holds headed desktop control at a time across Codex, Gemini / Antigravity, and Claude Code.
  - If a second hooked agent requests headed control while another agent holds an active lease, it queues politely in the **Next in Line** notch view until the active turn finishes — and manual **Stop** / handoffs atomically revoke the previous lease. *(DeskGate is a cooperative lifecycle-hook gatekeeper rather than a kernel/OS-level input sandbox; agents must invoke desktop tools through their configured hooks.)*
- **Active Control Ear + Handback Confirmation**:
  - Compact notch ear (`Codex active  [Stop]`) while an agent holds a turn lease, followed by a subtle chime and handback flash (`Codex finished · Desktop is yours`) on turn completion.
- **Zero-Idle-Daemon Architecture**:
  - **`DeskGate.app`** is a normal 4-tab macOS SwiftUI Settings app (`General`, `Timing & Snooze`, `Agents & Hooks`, `Activity Log`). Closing/quitting it removes it from the Dock completely — while lifecycle hooks keep protecting your desktop in the background on demand.

## Install

### Option 1: Download `DeskGate.app` (macOS 14+)
1. Download the latest `DeskGate.dmg` (or `.zip`) from **GitHub Releases** and drag **DeskGate** into `/Applications`.
2. Open **DeskGate**, go to **Agents & Hooks**, and click **Install CLI & Hooks** (symlinks `~/.local/bin/desk-gate` and wires hooks for Codex, Gemini / Antigravity, and Claude Code).
3. **Codex one-time approval**: Codex `0.174+` requires user-level hooks in `~/.codex/hooks.json` to be explicitly trusted before they run — run `/hooks` in Codex CLI (or open **Codex app → Settings → Hooks**) and approve the DeskGate hooks.

### Option 2: Build from Source (Swift 6 / macOS 14+)
```bash
git clone https://github.com/kshirlz/DeskGate.git
cd DeskGate
./scripts/build-app.sh
desk-gate install-hooks --agent all
desk-gate doctor
```

## CLI & UI Inspection Flows

```bash
# Open Settings (optionally jump straight to a tab)
desk-gate settings
desk-gate settings --tab timing      # general | timing | agents | activity

# Non-destructive HUD state previews (never mutates config.json or active leases)
desk-gate preview tour               # Cycles through every HUD state automatically
desk-gate preview prompt --agent Codex
desk-gate preview manual --agent Gemini
desk-gate preview queued --agent Gemini
desk-gate preview snooze --agent Gemini
desk-gate preview active --agent Codex --duration 4
desk-gate preview done --agent Codex
desk-gate preview stopped --agent Codex

# Override placement for testing without changing config
desk-gate preview prompt --position top-right
desk-gate preview active --position notch --duration 3 --silent

# Full interactive live demo (Request -> Active Ear -> Done Flash)
desk-gate test --agent Codex

# Diagnostics, status & CLI configuration
desk-gate doctor
desk-gate status
desk-gate config
desk-gate config set mode manual            # 'countdown' (default) or 'manual'
desk-gate config set countdownSeconds 10    # 1-60 seconds
desk-gate config set snoozePresets 30,60,300
desk-gate config set exclusiveControl true  # single-agent headed lock
desk-gate config set gateHeadless false     # only prompt on cursor/focus takeover
desk-gate config set position notch         # notch (default) | top-right | bottom-right
desk-gate config set showOnAllDisplays true # mirror HUD across all connected displays
desk-gate config set enabled false          # temporarily bypass gating

# Emergency manual stop / release
desk-gate revoke
desk-gate release
```

## Packaging a Signed Release (Maintainers)

```bash
chmod +x scripts/release.sh
VERSION=1.0.0 \
SIGNING_IDENTITY="Developer ID Application: Your Team (TEAMID)" \
NOTARY_PROFILE="your-notarytool-profile" \
  ./scripts/release.sh
```

## Files & Hook Locations

- App bundle: `/Applications/DeskGate.app`
- CLI symlink: `~/.local/bin/desk-gate` → `/Applications/DeskGate.app/Contents/MacOS/desk-gate`
- Config: `~/.config/desk-gate/config.json`
- Event log: `~/.config/desk-gate/events.log`
- Codex hooks: `~/.codex/hooks.json`
- Gemini / Antigravity hooks: `~/.gemini/config/hooks.json` *(auto-linked into T3 Code Antigravity profile dirs)*
- Claude Code hooks: `~/.claude/settings.json`

## License

MIT — see [LICENSE](LICENSE).

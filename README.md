# recording-rig

A reusable, language-agnostic framework for recording deterministic Claude Code sessions —
tutorials, demos, screencasts, regression fixtures, anything you want repeatable.
Hook-driven coordination, no TUI scraping. See [`docs/design.md`](docs/design.md) for the rationale.

![me as me, framed by me](docs/assets/me-as-me-framed-by-me.jpg)


### Getting started — single-pane

![getting started](docs/assets/getting-started.gif)

> Agent runs `doctor.sh`, lists `examples/`, cats a spec. Spec: [`test-runs/tutorial-intro.json`](test-runs/tutorial-intro.json).

### Gated path — auto-answer `AskUserQuestion`

![gated path](docs/assets/gated.gif)

> Agent calls `AskUserQuestion` with `['production', 'staging', 'dev']`; rig sends `Down + Enter` to pick option 2 (`staging`); agent confirms `DEPLOY_TARGET-K7Q=staging`. `must_not_contain` blocks the other two answers, so the gate-navigation mechanism is provable end-to-end. Spec: [`test-runs/tutorial-gated.json`](test-runs/tutorial-gated.json).

### Two-pane path — companion observer subscribed to a hook sentinel

![two-pane path](docs/assets/two-pane.gif)

> Agent uses Bash to emit `JOB_ID=…`; `PostToolUse[^Bash$]` hook extracts it to a sentinel; companion `node observer.mjs` (right pane) waits on the sentinel, reads `JOB_ID` from env, prints lifecycle ticks. Spec: [`test-runs/tutorial-twopane.json`](test-runs/tutorial-twopane.json); observer: [`test-runs/observer.mjs`](test-runs/observer.mjs).

### Multi-command path — `agent.commands[]` across turns

![multi-command path](docs/assets/multi-command.gif)

> Three sequential prompts; rig deletes `turn-end` before each paste so per-command idle detection works. `must_contain_in_order` enforces strict reply ordering. Spec: [`test-runs/tutorial-multicmd.json`](test-runs/tutorial-multicmd.json).

## Quick start — as a Claude Code plugin

This repo is also a Claude Code plugin. Install it once and the rig becomes available
as skills and slash commands in any project:

```
/recording-rig:doctor                 verify prereqs
/recording-rig:author [out.json]      interactively author a spec
/recording-rig:record path/spec.json  run a recording
/recording-rig:diagnose <session>     forensics on a failed run
```

The skills (`record`, `author-spec`, `doctor`, `diagnose`) also trigger on natural prose
like "make a gif of this skill" or "diagnose my failed rig run".

## Quick start — as standalone scripts

```bash
# 1. Verify prereqs
bin/doctor.sh

# 2. Write a spec
cp examples/single-pane.json my-recording.json
$EDITOR my-recording.json

# 3. Record
bin/record.sh my-recording.json

# Outputs:
#   /tmp/<session>.cast   (lossless asciinema cast)
#   /tmp/<session>.gif    (agg-rendered GIF; only if validation passes)
```

## What the rig gives you

- **Hook-driven coordination.** A generated `--settings` file installs lifecycle hooks
  (`UserPromptSubmit`, `Stop`, `PreToolUse[AskUserQuestion]`, `PostToolUse`, `SessionStart`)
  that drop sentinel files. The driver watches sentinels, not pane text.
- **Multi-turn idle detection.** The `Stop` hook touches a `turn-end` sentinel every turn.
  Idle = mtime hasn't moved for N seconds. Works uniformly for single-turn and multi-turn flows.
- **Multi-command tutorials.** `agent.commands[]` runs commands in sequence; gates can target
  specific commands via `gates[].for_command`.
- **Reliable gate handling.** `AskUserQuestion` gates are handled by ordered gate decisions in
  the spec. The driver navigates to option N via (N−1) `Down` keypresses then `Enter`, holding
  for pre/post-Enter seconds for readability.
- **Consent sweep.** Before recording, an auxiliary tmux session (not captured) dismisses
  Claude's two interactive consent dialogs (`--dangerously-skip-permissions` legal accept;
  per-workspace trust). Skip with `SKIP_CONSENT_SWEEP=1`. This is the only place the rig
  does TUI screen-scrape, and it's outside the recorded window.
- **Autonomous termination.** Driver sends `/exit` (falling back to `C-c` + `C-d`) when work is
  done so the tmux pane dies, asciinema returns, and the recording completes without manual
  intervention. A backstop in `record.sh` also kills the session once the `agent-done` sentinel
  has been present long enough.
- **Two-pane lockstep (optional).** A companion pane can subscribe to backend state via
  sentinels emitted by the agent's `PostToolUse` hook. One drives, the other observes.
- **Validation gate.** Before rendering the GIF, parse the cast (ANSI/CSI escapes stripped) for
  required positive signals, optional in-order signals, and forbidden failure markers. Refuse
  to render on mismatch (override with `SKIP_VALIDATE=1`).

## Spec format

A tutorial is one JSON file. Fields:

```jsonc
{
  "session": "my-tutorial",            // [A-Za-z0-9._-]+; auto-generated if absent

  "agent": {
    // Either:
    "command": "/my-skill arg1",       // single slash command (or prose)
    // Or:
    "commands": ["/cmd-a", "/cmd-b"],  // sequence of commands across turns
    "cwd": ".",                        // working dir for `claude`; resolved to absolute path
    "extra_args": [],                  // extra args passed to `claude`
    "bypass_permissions": false        // pass --dangerously-skip-permissions
  },

  "hooks": {
    "capture_tools": [                 // PostToolUse matchers — each drops a sentinel
      {
        "name": "project-id",          // sentinel filename suffix
        "matcher": "^mcp__.*__start_research$",
        "jq": ".project_id // .projectId"
      }
    ]
  },

  "gates": [                           // ordered AskUserQuestion answers
    {
      "wait_for": "gate-pending",      // "turn-end-idle" | "gate-pending" | "<sentinel-name>"
      "answer_index": 1,               // 1-based option index; driver sends (N-1) Down + Enter
      "pre_enter_sec": 5,              // hold before Enter (readability)
      "post_enter_sec": 2,             // hold after Enter (resolution on camera)
      "for_command": "/cmd-a"          // optional: only consume after this command
    }
  ],

  "companion": {                       // optional second pane
    "command": "node",                 // executable (program name only when args[] is set)
    "args": ["my-observer.js"],        // optional; argv passed safely (%q-quoted) — use for
                                       //   any command with spaces, quotes, or shell metas
    "wait_for_sentinels": ["project-id"],
    "env": { "SUBSCRIBE_TO": "$project-id" }   // $name resolves /tmp/${SESSION}.name at spawn
  },

  "validate": {
    "must_contain": ["Research complete"],
    "must_contain_in_order": ["Phase 1", "Phase 2", "done"],   // optional ordering check
    "must_not_contain": ["step_aborted", "failure_reason"]     // defaulted if absent
  },

  "pacing": {
    "idle_seconds": 8,                 // Stop-mtime idle threshold (turn-end stable for N s)
    "turn_timeout_sec": 120,           // per-turn ceiling: if turn-end never progresses for this
                                       //   long, abort (Stop hook may not be firing)
    "session_max_sec": 1800,           // absolute upper bound on a single sentinel_wait_idle call
    "attach_gap_sec": 3,               // wait after asciinema start before driver pastes
    "agent_done_hold_sec": 4,          // kill-session backstop after agent-done
    "exit_hold_sec": 8,                // hold final frame before kill-session
    "tmux_size": "180x50"
  },

  "render": {                          // agg styling
    "font_size": 22,
    "line_height": 1.3,
    "theme": "monokai"
  }
}
```

Only `agent.command` or `agent.commands[0]` is required; everything else has sane defaults.
Preflight (in `record.sh`) rejects: bad SESSION characters, missing commands, and any
`companion.env` `$sentinel` reference not listed in `companion.wait_for_sentinels`.

### Desktop backend (`backend: "desktop"`)

macOS only. Instead of driving the `claude` CLI inside tmux, the desktop backend
AX-drives the **Claude Desktop** app (an isolated `Claude-Rig` profile) and captures the
window with ScreenCaptureKit. The model calls back through the bundled MCP **bridge**
(`rig_checkpoint` / `rig_turn_end` / `rig_ask` / `rig_emit`), which writes the sentinels
and a transcript; there is no asciinema cast. Requires the bridge `.mcpb` installed **and
enabled** in the `Claude-Rig` profile (see `docs/design.md`).

Surfaces. Claude.app merged Chat and Cowork into one tab, "Unified Claude" ([docs](https://claude.com/docs/third-party/claude-desktop/unified-claude)). It is on by default, but the docs tie it to the `desktopHome` setting (an admin switch) and to a Mac that can run Cowork's VM; without the VM, or with `desktopHome` set, the old split may still apply. The rig has two Desktop surfaces, `claude` (the `Claude` mode tab) and `code`, both on the `mcp-bridge`. `chat` and `cowork` stay accepted in specs as aliases of `claude`.

What a live run on 18.19841.1 (Claude-Rig profile, `desktopHome` unset) showed: the `Claude` radio and the `Write your prompt to Claude` composer resolved, `rig_checkpoint` and `rig_turn_end` reached the bridge in both runs (a chat tutorial and a file task), the validator passed on the tutorial run (the file-task run failed only on a `must_contain` that cannot match on the bridge route; that assertion has since been removed from the spec and the run has not been repeated), a file task raised no folder picker or permission dialog (the file lived in the session's cloud workspace), and no `audit.jsonl` was written. That is one run each, not a repeated-run result; RDR-001's intermittent bridge-drop finding (the `remoteMcpServersConfig` race) is kept as history for pre-Unified builds and has not been re-measured. **Not verified:** a Code → Claude hop, `rig_ask` gates on the `claude` surface, a second step in the same tab, and repeated runs.

This targets Claude.app **18.19841.1** (the build the selectors were read from). Earlier builds are not supported by the shipped files: see the CHANGELOG for what they need. The `claude` recordings below (a greeting and a file task) were re-recorded on 18.19841.1 and cropped to the conversation; the Code recording predates Unified Claude (Code on 18.19841.1 is GH #59) and was cropped in place.

**Claude, greeting** (`examples/desktop-chat.json`, `mcp-bridge`):

![desktop chat surface](docs/assets/desktop-chat.gif)

**Code** (`mcp-bridge`, working in a trusted folder; pre-Unified recording):

![desktop code surface](docs/assets/desktop-code.gif)

**Claude, file task** (`examples/desktop-cowork.json`, `mcp-bridge`; the file lives in the session's cloud workspace):

![desktop cowork surface](docs/assets/desktop-cowork.gif)

```jsonc
{
  "backend": "desktop",                // "cli" (default) | "desktop"
  "surface": "claude",                 // TOP-LEVEL. which Desktop surface to drive:
                                       //   "claude" | "code" → mcp-bridge (full gates/checkpoints)
                                       //   "chat" | "cowork" → aliases of "claude"
  "session": "rig-example-desktop-chat",
  "agent": { "command": "Reply with a one-sentence friendly greeting." },

  // Prepended to the FIRST command pasted into the composer — Claude.app has no
  // system-prompt CLI flag, so this is how the model learns to call the rig tools.
  // LEAD with "load the Recording Rig Bridge tools first": newer Claude.app (observed
  // v1.8555.2) lazy-loads extension tools, so a prologue that only says "call
  // rig_checkpoint" yields ZERO rig_* calls. Use a plain task request; a "you are
  // being recorded" framing trips injection-resistance (see docs/design.md).
  "system_prompt_prologue": "First, load the Recording Rig Bridge tools (rig_checkpoint, rig_turn_end) so they are available. Then write your greeting, immediately call rig_checkpoint with name \"greeted\", and as your final step call rig_turn_end.",

  "desktop": {
    "checkpoints": [                   // named rig_checkpoint calls to assert in the transcript
      { "name": "greeted", "required": true }   // required:true ⇒ must appear, in this order,
    ],                                           //   or validation FAILs and no GIF renders
    "render": { "crop": { "left": "22%" } }      // optional: insets the .mp4/.gif drop (see below)
  },

  "validate": {
    // For desktop, must_contain / must_contain_in_order / must_not_contain run against the
    // raw bridge-transcript JSONL (structured tool calls), NOT a rendered cast. The desktop
    // branch ALSO asserts every required checkpoint appears in order and the last call is
    // rig_turn_end. must_not_contain defaults to empty for desktop (the CLI terminal-error
    // markers don't map to the transcript).
    "must_contain": ["greeted"],
    "must_not_contain": []
  },

  "pacing": {
    "idle_seconds": 8,
    "turn_timeout_sec": 120,           // if the model skips rig_turn_end, record.sh synthesizes
                                       //   a fallback after this (a "soft miss"; logged for trend)
    "attach_gap_sec": 15,              // larger than CLI: wait for the cold app launch + attach
    "exit_hold_sec": 8,
    "tmux_size": "1280x800"            // reused as the recording WxH (W×H pixels)
  }
}
```

Desktop-specific behavior:

- **Artifacts**: `/tmp/${SESSION}.mov` (raw capture) → `.mp4` + `.gif` (rendered on validate-pass
  via `bin/render-webm.sh`), plus `/tmp/${SESSION}.bridge-transcript.jsonl`.
- **Crop** (`desktop.render.crop`, optional): insets of the captured frame that the `.mp4` and
  `.gif` drop; the raw `.mov` stays whole. Keys are `left`, `top`, `right`, `bottom` (a missing key
  is 0); each value is a whole number of pixels of the capture or a percent string of its width
  (`left`, `right`) or height (`top`, `bottom`), such as `"22%"`. The shipped Desktop specs use
  `{"left": "22%"}` so the GIF shows the conversation and not the sidebar, which lists the
  account's recent chats and name; at the 1280-point windows they use (a 2560 px capture) the
  sidebar's right edge is at 560 px, 21.875%. A cropped `.mp4` is re-encoded (H.264, CRF 18)
  instead of stream-copied. A malformed crop fails before the recording starts; a well-formed inset
  larger than the frame fails at render, after the recording, and the raw `.mov` is kept.
- **Soft miss**: if the model produces output but never calls `rig_turn_end`, the run still
  completes (synthesized fallback + GIF) and is recorded in
  `~/Library/Application Support/recording-rig/quality.jsonl`. `bin/doctor.sh` warns when the
  soft-miss rate exceeds 20% over the last 20 desktop runs (instruction drift).
- **No competing Claude.app** (`rr-re6`): recording requires that no *other* Claude.app instance is
  running. macOS activates per app-bundle, so a second instance keeps the foreground when
  `open -n -a Claude` launches the `Claude-Rig` instance — the Rig window stays backgrounded and its
  accessibility tree never materializes (the driver then times out). `record.sh` refuses while a
  non-Rig Claude.app main is running; `doctor` warns. Quit your primary Claude.app before recording,
  or set `RIG_ALLOW_COMPETING_CLAUDE=1` to override.
- **`gates[]`** work as in CLI, answered via the bridge's `rig_ask`.
- **Diagnose**: `/recording-rig:diagnose <session> [spec]` runs `bin/diagnose-desktop.sh` —
  checkpoint coverage, soft-miss trend, capture coverage, and bridge-log liveness.
- **Surfaces & coordination**: `claude` (aliases `chat`, `cowork`) and `code` use the **bridge**
  (`rig_*` tools → transcript). The `agent-transcript-tail` provider (turn-end is the
  `{"type":"result"}` line in the session `audit.jsonl`) is no longer selected for any surface;
  a spec can still ask for it with an explicit `coordination: "agent-transcript-tail"` (what a
  pre-Unified Cowork needs), and then `record.sh` preflight-rejects `gates[]` and `required`
  checkpoints (it can carry neither).
- **Assert with required checkpoints on the bridge route.** The bridge transcript holds tool calls
  (names, args, results), never the model's reply text, so `must_contain` on a reply string cannot
  pass there; `validate.mjs` warns when a bridge run uses `must_contain`, `must_contain_in_order` or
  `must_not_contain`.
- **Example specs**: `examples/desktop-chat.json`, `examples/desktop-code.json`,
  `examples/desktop-cowork.json` (a file task on the `claude` surface; the name is historical).
  The Phase 4 gate recorded each 10× clean on pre-Unified builds.
- **Selectors drift with Claude.app upgrades.** The driver locates the surface switch and the
  composer through `bin/desktop-ax-selectors.json`: each surface has an ordered `nav[]` of
  elements to press (role + `description` and/or `title`) and a `composer`. When a run dies at
  `armWait timed out ... waiting for <selector>`, re-discover with `bin/ax-dump <rig-pid>` and
  edit the JSON — no rebuild. The `claude` and `code` entries match Claude.app 18.19841.1, where the
  top-left `Mode` radio group holds `Claude` and `Code`, one press each (`chat` and `cowork` resolve
  to `claude`). The file carries one build's locators, not alternatives, so 1.46388 and earlier need
  the previous entries (a `Chat and Cowork` radio, then a `Chat` or `Cowork` radio by title) from the
  git history, plus `coordination: "agent-transcript-tail"` in a CoWork spec, since `cowork` no
  longer defaults to it (GH #57).

A one-turn tutorial on the `claude` surface that explains the backend from inside the app, recorded on
18.19841.1 with [`test-runs/tutorial-desktop-chat.json`](test-runs/tutorial-desktop-chat.json): the
model writes all three sections in one block, then calls the three checkpoints in order and
`rig_turn_end` (calling a tool between sections made the app show a section twice):

![desktop chat tutorial](docs/assets/desktop-tutorial.gif)

#### Multi-surface choreography (`steps[]`)

A single desktop recording can tour **multiple surfaces in one continuous capture** by
giving an ordered top-level `steps[]` instead of a single `surface` + `agent.command`. Each
step is one turn on one surface; the driver navigates to the step's tab, drives the command,
waits for that surface's turn-end, then advances — all within one window capture (the tab
switches are recorded). `steps[]` supersedes the single-surface fields; omit it and a legacy
single-surface spec behaves exactly as before.

```jsonc
{
  "backend": "desktop",
  "steps": [
    { "surface": "code",   "system_prompt_prologue": "…load the bridge tools…", "command": "write /tmp/…/shared-fact.txt" },
    { "surface": "claude", "system_prompt_prologue": "…load the bridge tools…", "command": "read the file back and report what you observe" }
  ],
  "desktop": { "checkpoints": [ { "name": "wrote-shared", "required": true } ], "trusted_folders": ["/tmp/…"] }
}
```

Coordination is **per step** — a recording may mix providers (every default surface is the
bridge now; a step can still force `agent-transcript-tail` with an explicit `coordination`).
`record.sh` runs the turn-end watch for each step's surface in turn (handshaking with the
driver via `step-K-submitted` / `step-K-done` sentinels). Validation targets the **bridge
transcript** whenever any step used the bridge (it carries those steps' checkpoints); a spec
with no bridge step validates the `audit.jsonl` instead. Chat and CoWork are one tab, so when two
consecutive steps name different surfaces whose selectors resolve to the same `nav` (`chat` then
`cowork`, both `claude` in the shipped file) the driver skips the second nav press and drives the
composer in place. A custom selectors file that gives `cowork` its own `nav` still navigates, and
two steps with the same name navigate each time. Whether a second step in the same tab continues
the conversation is not yet verified live.
`examples/desktop-tiers.json` is the worked example: it walks Code → Claude to show what each
surface can and cannot see across the filesystem and session boundaries (not yet recorded live on
18.19841.1).

![desktop multi-surface tiers](docs/assets/desktop-tiers.gif)

> One recording, one continuous capture. **Code** writes `/tmp/rig-tiers-demo/shared-fact.txt`
> and narrates the host-filesystem fact vs a session-only note; **Claude** tries to read the
> file and reports what it can reach — the boundary a shared tier (e.g. Nexus T2/T3) bridges.
> The GIF above predates Unified Claude and shows the earlier Code → Chat → CoWork walk.
> Spec: [`examples/desktop-tiers.json`](examples/desktop-tiers.json).

#### One-time manual setup (per `Claude-Rig` profile)

The bridge and the Code working folder are **not** scriptable end-to-end; do these once:

- **Enable the bridge connector.** The `recording-rig-bridge.mcpb` must be both installed *and*
  **enabled** in the `Claude-Rig` profile's Connectors UI. An installed-but-disabled bridge looks
  exactly like the lazy-load miss — the model makes **no** `rig_*` calls and the run fails with an
  empty transcript. (Needed for every surface now that Chat and CoWork are the one `claude` surface.)
- **Select the Code working folder once.** The Code surface needs a working folder chosen in its
  native "Open folder…" panel, which is **not** AX-drivable — without it the surface hangs waiting
  for one mid-recording. The choice persists in the profile, so it's a one-time step.
  `desktop.trusted_folders` only pre-seeds *trust* (it writes `localAgentModeTrustedFolders` in the
  profile `config.json`); it does **not** select the folder. The `claude` tab needs none of this in
  the one live run on 18.19841.1: a file task raised no folder picker or permission dialog, and the
  file lived in the session's cloud workspace, not on the host. So a multi-surface spec such as
  `examples/desktop-tiers.json` should not expect the `claude` step to see a host path the Code step
  wrote (a Code → Claude hop is not yet verified live).

**Stage Manager is handled automatically.** macOS Stage Manager repositions/animates windows on
focus changes, which corrupts a multi-surface capture (ScreenCaptureKit follows the shrinking
window). `record.sh` detects it, disables it for the recording, and restores it on exit (including
on interrupt). Set `SKIP_STAGE_MANAGER_TOGGLE=1` to opt out (e.g. you've already excluded Claude-Rig
in your window manager).

## Architecture

```
record.sh                                              // entry point
  ├─ preflight (tools, spec sanity, env↔wait coherence)
  ├─ render-hooks.sh   // spec → claude --settings file (jq, no sed on JSON body)
  ├─ sentinel_clear_all
  ├─ tmux-session.sh   // spawn detached tmux, optional split for companion pane
  │     ├─ pane 0: claude --settings=<rendered-hooks> [--dangerously-skip-permissions]
  │     └─ pane 1: <companion command, env sourced from /tmp/${SESSION}.companion-env>
  ├─ watcher (background) // exit on all-panes-dead OR agent-done + hold
  ├─ asciinema rec (background, attached to session)
  ├─ ATTACH_GAP_SEC sleep so asciinema is capturing before the first keystroke
  ├─ driver.sh         // paste each command, navigate gates, send /exit
  ├─ validate.mjs      // strip ANSI, check must_contain + order + must_not_contain
  └─ agg               // render GIF iff validation passes (params from spec.render)
```

## Prerequisites

`tmux`, `jq`, `asciinema`, `agg`, the `claude` CLI logged in, Node 20+ (for the validator).
Plus whatever your tutorial's own stack needs. Run `bin/doctor.sh` to verify.

The **desktop backend** additionally needs (macOS): `ffmpeg` (render), `swiftc` (builds
`bin/desktop-driver`), the Claude Desktop app, the bridge `.mcpb` installed + enabled in the
`Claude-Rig` profile, and Accessibility + Screen Recording permission. `gifski` is optional
(higher-quality GIFs). `bin/doctor.sh` checks all of these.

## See also

- [`docs/design.md`](docs/design.md) — design rationale and failure modes.
- `examples/single-pane.json` — minimal one-pane tutorial.
- `examples/two-pane.json` — lockstep agent + companion.
- `examples/gated.json` — `AskUserQuestion` gates.
- `examples/desktop-chat.json` — desktop backend (`claude` surface) with a required checkpoint.

# Vaulto apps working together

Vaulto Note and [Vaulto Island](https://github.com/dirusanov/vaulto-island) are
independent apps. Each works on its own; when both run, the MacBook notch shows
dictation in progress.

## Dictation state protocol (version 1)

Vaulto Note posts to `DistributedNotificationCenter.default()` with
`object = "com.vaultonote.mac"`:

| Notification | userInfo | When |
|---|---|---|
| `com.vaulto.dictation.state` | `v: 1`, `phase: "recording"`, `started: <seconds since 1970>` | recording started |
| `com.vaulto.dictation.state` | `v: 1`, `phase: "transcribing"` | recording finished, Whisper is running |
| `com.vaulto.dictation.state` | `v: 1`, `phase: "idle"`, `outcome: "done" \| "none"` | text delivered, or cancelled / no speech / error |
| `com.vaulto.dictation.level` | `level: 0…1` | microphone level, at most 12 per second while recording |

Distributed notifications are visible to every process of the user, so the
protocol carries **state only — never audio or text**. Keys may be added in later
versions; listeners ignore unknown keys and phases.

## Who shows the indicator

- Vaulto Note → Settings → General → *Show dictation in the notch* (on by default)
  controls broadcasting.
- When it's on, Vaulto Island is running, and the island's own *Show dictation next
  to the notch* switch is on, Vaulto Note hides its bottom recording panel. In any
  other case the panel stays, so there is always exactly one indicator.
- Messages such as "copied to the clipboard" always use Vaulto Note's panel.

## Discovery

Each app detects the other by bundle identifier (`com.vaultonote.mac`,
`com.vaulto.island`) through Launch Services. If the other app isn't installed,
its settings show a short description and a link to the latest GitHub release —
nothing is downloaded automatically.

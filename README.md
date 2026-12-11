<p align="center">
  <img src="docs/banner.png" alt="Vaulto Island — a free, open-source Dynamic Island for your MacBook notch" width="100%">
</p>

<p align="center"><img src="docs/icon.png" alt="Vaulto Island icon" width="128"></p>

<h1 align="center">Vaulto Island</h1>

<p align="center">
  <b>Your MacBook notch, finally useful.</b><br>
  A native Dynamic Island for macOS: next meeting countdown, one-click join, music, system stats.<br>
  Free and open source. No account, no tracking — it talks only to its update feed and, if you connect one, your own Mattermost server.
</p>

<p align="center">
  <a href="https://github.com/dirusanov/vaulto-island/releases/latest"><img src="https://img.shields.io/github/v/release/dirusanov/vaulto-island?label=Download&style=for-the-badge&color=0066FF" alt="Download"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-000?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-000" alt="Universal binary">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/notarized-Developer%20ID-0066FF" alt="Notarized">
  <img src="https://img.shields.io/github/license/dirusanov/vaulto-island" alt="MIT license">
  <img src="https://img.shields.io/github/stars/dirusanov/vaulto-island?style=social" alt="Stars">
</p>

---

## Why Vaulto Island

- **Never miss a call.** The notch counts down to your next meeting — `12:05`, then a green pulsing `0:42`, then a shrinking ring while it runs. Hover and hit **Join**.
- **Works with the calendars you already have.** Google, iCloud, Exchange, Outlook — anything added in *System Settings → Internet Accounts*. No OAuth, no Google Cloud project, nothing to sign in to.
- **Knows 50+ meeting services.** Google Meet, Zoom, Teams, Webex, Slack, Jitsi, Whereby, Around, FaceTime and many more — including regional ones like Yandex Telemost and VK Calls. Zoom and Teams open straight in their apps.
- **Feels native.** One spring for the whole island, no jumping windows, no overshoot. Clicks next to the island pass through to the menu bar.
- **Private.** Everything stays on your Mac. The app checks GitHub for a new version once a day and, only if you sign in to Mattermost, talks to your own Mattermost server — no analytics, no account.

## What it does

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/compact-countdown.png" alt="Countdown to the next meeting in the notch"></td>
    <td width="50%"><img src="docs/screenshots/compact-live.png" alt="A shrinking ring and time left while a meeting runs"></td>
  </tr>
  <tr>
    <td align="center"><sub>15 minutes before a meeting the notch grows wings with a live countdown</sub></td>
    <td align="center"><sub>During the meeting: a shrinking ring and the time left (orange at 5 min, red in the last minute)</sub></td>
  </tr>
</table>

<p align="center">
  <img src="docs/screenshots/calendar.png" alt="Expanded island: next meeting card with join buttons and the rest of the day" width="820"><br>
  <sub>Hover the notch: what's next, how soon, and a join button per meeting link. The rest of today below it.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/music-and-meeting.png" alt="Music player next to the meeting card" width="820"><br>
  <sub>Something playing? The player slides in next to your agenda — Music, Spotify, browsers, anything in Control Center. Click the cover to jump to the app or browser tab.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/timers.png" alt="Timers tab: a countdown, a Pomodoro focus, a stopwatch task and today's progress" width="820"><br>
  <sub>Timers, Pomodoro and a stopwatch in one tab. The bottom line is today: pomodoros toward your goal, task time, streak.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/progress.png" alt="Progress: daily goal ring, streak, week bars and tasks" width="820"><br>
  <sub>Progress: the goal for today, your streak, the week and where the time went.</sub>
</p>

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/quiet-day.png" alt="A clear day: time, date and a Calendar button"></td>
    <td width="50%"><img src="docs/screenshots/upcoming.png" alt="Upcoming events grouped by day"></td>
  </tr>
  <tr>
    <td align="center"><sub>Nothing on today? Just the time and date — no nagging about Monday</sub></td>
    <td align="center"><sub>Tap Calendar for the week ahead, grouped by day</sub></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/screenshots/event-details.png" alt="Event details"></td>
    <td width="50%"><img src="docs/screenshots/system.png" alt="CPU, memory and disk"></td>
  </tr>
  <tr>
    <td align="center"><sub>Tap any event for details, all its links and “Open in Calendar”</sub></td>
    <td align="center"><sub>CPU, memory and free disk at a glance</sub></td>
  </tr>
</table>

## Features

| | |
|---|---|
| ⏱ **Meeting countdown** | Wings around the notch from 5–30 min before a meeting (you choose). Seconds in the last minute, a progress ring while it runs. Back-to-back meetings hand over automatically. |
| 🎥 **One-click join** | A button per meeting link, labelled with the service. Outlook SafeLinks and Google redirect links are unwrapped. |
| 🙈 **Dismiss early** | Meeting ended early or you're skipping it? Hit ×. Changed your mind — *Restore*. |
| 🍅 **Timers & Pomodoro** | One click for Pomodoro, a stopwatch for a task, or a 5–30 min timer (or your own, with a name). Pause, +1/+5 min, skip a phase. The ring and time sit next to the notch; when time is up the island rings and peeks, with *Again* and *+5 min*. Optional soft tick before the end and background sound while you work: clock ticking, ticking with rain, white/pink/brown noise. |
| 👥 **Meetings that aren't in your calendar** | A call someone pinged you about, a chat at 15:00: add it in the island (now or later today, any length, optional call link). It gets the same countdown, reminders and *Join* button as calendar events — and stays only in the island. |
| 📈 **Progress** | A daily goal ring, a streak, the week in bars and time per task — with a short note on what you got done in each session. Pomodoros and stopwatch tasks count; kitchen timers and meetings don't. Half a year at a glance in Settings. History stays on your Mac. |
| 🟢 **Meeting started** | When a meeting begins, the island opens for a few seconds with its name and a *Join* button, and the notch glows for the first minute — hard to miss even deep in work. Adjustable in Settings. |
| 🔔 **Gentle reminders** | 10 and 5 minutes before (configurable) the island bounces (or peeks for 2.5 s) with a soft trackpad tap — and, if you like, a sound. It never steals focus. |
| 🪞 **Camera mirror** | Check your hair before the call — right from the notch. The camera runs only while the mirror is visible. |
| 💬 **Messages** | Sign in to Mattermost (password or token) and direct messages, group chats and @mentions show up in the notch: avatar, sender, the message and *Open*. The island peeks for 3 s — or just bounces during dictation, meetings, calls and full-screen presentations, with the text hidden until you click — and stays silent on the lock screen and screen saver, while Mattermost is in front or you're on Do Not Disturb. Read it anywhere and the banner goes away. A badge by the notch keeps count: **red** for direct messages and mentions, **blue** for everything else (muted channels don't count), with how long the oldest one has been waiting — show both, only red, or none. |
| 🎙 **Dictation** | With [Vaulto Note](https://github.com/dirusanov/vaulto-note-mac) (free offline Whisper dictation), the notch shows a red dot, your voice level and a timer while you speak, then a checkmark when the text lands. |
| 🎵 **Now Playing** | Artwork and equalizer in the notch, full controls when expanded. Click the cover to jump to what's playing — the app, or the exact browser tab (Chrome, Brave, Edge, Arc, Safari…). Some sites ignore next/previous from outside the browser (YouTube on a single video); the island notices and offers to open the tab instead. |
| 🗂 **Several players in one browser** | Chrome, Brave, Edge, Arc and Safari report only one tab to macOS. The island follows what you turned on last — start Yandex Music and it controls Yandex Music, go back to YouTube and it switches — and doesn't jump to whatever keeps playing in the background. To tell tabs of one browser apart it needs access: the player offers *Brave tabs · Turn On* (two clicks), and Settings → Media → Browser tabs shows each browser's status and the one menu item left to click (*Allow JavaScript from Apple Events*: Chrome/Brave/Edge — View → Developer; Safari — Develop menu). Without it, the island works through macOS. |
| 📊 **System** | CPU, memory, free disk; battery appears only when charging or low. |
| 🗓 **Your calendars only** | Hide work or family calendars from the island in Settings. Declined, all-day and 4-hour “blocks” are never treated as meetings. |
| 🌍 **English & Russian** | Follows your system language, switchable on the fly. 12/24-hour time as in macOS. |
| 💻 **Any Mac** | Fits the real notch size on MacBook Pro/Air; on Macs without a notch it becomes a small pill under the menu bar. |

## Install

**With [Homebrew](https://brew.sh)** — one line:

```bash
brew install --cask dirusanov/tap/vaulto-island
```

The app updates itself (it checks daily and asks before installing); `brew upgrade --cask vaulto-island` works too.

**Or download the app:**

1. [Download Vaulto Island (zip)](https://github.com/dirusanov/vaulto-island/releases/latest/download/Vaulto-Island.zip) — it unzips itself in Safari.
2. Open **Vaulto Island.app** — if it's not in *Applications* yet, it offers to move itself there. It's signed with Developer ID and notarized by Apple, so it opens like any App Store app.

**First launch:** allow **Calendar** access when asked — that's the only permission it needs. The island lives in your notch and in the menu bar (a screen with the island and the Vaulto bolt); there's no Dock icon. It starts automatically when you log in — turn that off in *Settings → General* if you like.

> 🎙 **Dictate a lot?** Add [Vaulto Note](https://github.com/dirusanov/vaulto-note-mac) (`brew install --cask dirusanov/tap/vaulto-note`) — free offline Whisper dictation that shows up right in the notch.

> **Calendars missing?** Vaulto Island reads what macOS Calendar sees. Add your Google/Outlook account in *System Settings → Internet Accounts* and make sure Calendar.app shows the events.

## Build from source

Requires macOS 14+ and Xcode 16 (Swift 6 toolchain).

```bash
git clone https://github.com/dirusanov/vaulto-island.git
cd vaulto-island
./build.sh                       # → build/Vaulto Island.app (universal, signed if you have a Developer ID)
open "build/Vaulto Island.app"
```

No Developer ID? The script falls back to ad-hoc signing, which is fine for running locally.

### Demo mode

Made-up events and music, no calendar access needed — great for UI work and screenshots:

```bash
ISLAND_DEMO=1 ISLAND_DEMO_MUSIC=1 .build/release/VaultoIsland     # a meeting in 6 minutes + music
ISLAND_DEMO=live .build/release/VaultoIsland                     # a meeting in progress
ISLAND_DEMO=empty ISLAND_DEMO_TIMERS=1 ISLAND_TAB=timers .build/release/VaultoIsland   # timers, Pomodoro, an off-calendar meeting
scripts/make-docs.sh                                     # regenerate every image in docs/
```

## How it works

- A fixed-size, borderless, non-activating `NSPanel` sits over the notch and **never resizes**. The island inside is pure SwiftUI: size, shape, shadow and content animate on a single spring, so there's no window-vs-content jitter.
- While the cursor is outside the island the panel ignores mouse events, so the menu bar under it keeps working.
- Calendars come from **EventKit** — whatever is synced to macOS. Meeting links are detected with patterns derived from [MeetingBar](https://github.com/leits/MeetingBar) (MIT).
- Now Playing on macOS 15.4+ uses [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) (BSD-3-Clause), bundled in the app.

Deeper design notes (in Russian): [docs/DEVELOPMENT-NOTES.ru.md](docs/DEVELOPMENT-NOTES.ru.md).

## Privacy

| Permission | Why | Required |
|---|---|---|
| Calendars | Show upcoming events and meeting links | Yes |
| Camera | The mirror tab, only while it's open | No |
| Automation (your browser) | Switch to the playing tab when you click the player, and — if you turned on *Allow JavaScript from Apple Events* in the browser — see which media tab is really playing and press play/pause/skip in it | No |

Vaulto Island never records audio itself. The dictation indicator only listens for state notifications from Vaulto Note.

No analytics, no crash reporting. Vaulto Island makes only two kinds of network requests itself:

- the update check: once a day it downloads a small signed feed from GitHub Releases (turn it off in *Settings → General*);
- Mattermost, only after you sign in under *Settings → Messages*: one HTTPS connection to **your** server for new messages (plain http is refused, redirects are never followed). Your password is never stored — only the session (or token) in the macOS Keychain; it appears as *VaultoIsland* in Mattermost's active sessions, and *Sign Out* revokes it. Messages stay in memory only: nothing is written to disk or logs. The server address is stored in the Keychain together with the session, so the session can only ever go to the server you signed in to. While the mic is in use (a call), a full-screen app is in front, the display is mirrored, you've been away for 5 minutes, or the screen is locked, a message never pops up by itself and its text, sender and channel stay hidden until you click; the island also asks macOS to keep itself out of screen recordings while a message is shown.

Opening a meeting link simply hands it to your browser or the meeting app.

If a browser allows JavaScript from Apple Events, the island runs a small script only in tabs of media sites (YouTube, Yandex Music, VK, SoundCloud…) to read the player state — playing or paused, title and artist — and to press play/pause/skip. It never reads other tabs, page content or cookies, and sends nothing anywhere.

## Roadmap

- [x] Homebrew cask (`dirusanov/tap`)
- [x] Auto-updates (Sparkle)
- [ ] Music-only compact wings polish, lyrics
- [ ] Drag-and-drop shelf for files
- [ ] More languages — PRs welcome

## Part of the Vaulto family

Vaulto Island is a sibling of **[Vaulto Note for Mac](https://github.com/dirusanov/vaulto-note-mac)** — free, offline Whisper dictation: hold a key, speak, and the text appears in any app. Same principles: native, private, open source.

Install both and your dictation moves into the notch:

<p align="center">
  <img src="docs/screenshots/dictation.png" alt="A Vaulto Note recording shown in the notch: red dot, voice level and timer" width="720">
</p>

The apps share only the recording state (recording / transcribing / done and the microphone level) through macOS notifications — never your text or audio. Each app works fine without the other. Details: [docs/ECOSYSTEM.md](docs/ECOSYSTEM.md).

## Contributing

Issues and pull requests are welcome. Maintainers: see [docs/RELEASING.md](docs/RELEASING.md). Please run `./build.sh` before sending a PR, and attach a screenshot (demo mode is perfect for that) for any UI change.

## License

[MIT](LICENSE) © Dmitrii Rus. Third-party components are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

*Not affiliated with Apple. “Dynamic Island” is used descriptively.*

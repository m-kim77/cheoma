# Cheoma (처마)

English · [한국어](README.ko.md)

<p align="center">
  <img src="docs/images/overview.png" width="760" alt="Cheoma's dashboard hanging from the MacBook notch, showing CPU, GPU, memory, power, network and storage">
</p>

A **cheoma** is the long, curved eave of a traditional Korean house. It shades the rooms from sun and rain. People hang everyday things under it, like dried persimmons, and a wind chime at its tip rings when the wind blows.

Cheoma does the same for your MacBook's notch:

- **Shelters the clutter.** Menu bar icons hidden behind the notch drop down in a panel right under it, ready to click.
- **Rings the chime.** Charger, unlock, overheating, low memory and low battery show up as small alerts around the notch.
- **Watches the weather inside your Mac.** Hover over the notch to see CPU, GPU, memory, power, network, storage, temperatures and the apps using the most.
- **Keeps things cool.** Set fan speeds yourself: a fixed RPM per fan, or a temperature curve.
- **Takes dictation.** Hold a key and talk, and the words are typed into the app you're using. Speech stays on your Mac.
- **Calls you back to the agents.** See which Claude Code, Codex, OpenCode, pi, Hermes or Antigravity CLI (agy) session is waiting for you, answer it from the notch, and keep an eye on your subscription limits.

**[Download Cheoma](https://github.com/m-kim77/cheoma/releases/latest/download/Cheoma.zip)** · free and open source · Apple Silicon · macOS 14 or later · the interface is in Korean (this page translates every label)

> **Beta.** So far Cheoma has been tested on one Mac: a MacBook Pro (M5 Max) on macOS 26. If something doesn't work on yours, please [open an issue](https://github.com/m-kim77/cheoma/issues).

## Install

1. Install Cheoma with [Homebrew](https://brew.sh):

   ```sh
   brew install --cask m-kim77/tap/cheoma
   ```

   Or download [`Cheoma.zip`](https://github.com/m-kim77/cheoma/releases/latest/download/Cheoma.zip), double-click it to unzip, and drag `Cheoma.app` into your Applications folder.
2. Open Cheoma. The first time, macOS asks whether to open an app downloaded from the internet: click **Open**. Cheoma is signed with a Developer ID and notarized by Apple.
3. Cheoma lives in the menu bar and has no Dock icon. Two items appear there: `⌄` and a thin `|` divider. Hover over the notch to open the dashboard.

Then turn on what you need:

- **Hidden icons**: click `⌄` › **권한 허용…** (Allow access…) and switch on Cheoma under Accessibility.
- **Fan control**: open the dashboard › **팬** (Fans) tab › **도우미 설치** (Install helper), and enter an administrator password.
- **Start at login**: right-click `⌄` › **로그인 시 열기** (Open at login).

## Using Cheoma

### Notch dashboard

Move the pointer onto the notch and the dashboard opens. Move away and it closes.

<p align="center">
  <img src="docs/images/graphs.png" width="760" alt="Graphs tab with CPU, GPU, power and network over the last minute, with a hover readout">
</p>

| Tab | What it shows |
|---|---|
| 개요 · Overview | CPU (per core), GPU, memory, power, network, storage |
| 그래프 · Graphs | CPU, GPU, power and network over 1 min, 10 min, 1 h or 24 h. Hover for exact values. History survives restarts |
| 전력 · Power | Whole system, CPU, GPU, Neural Engine, memory, display, rest of the SoC and other; battery health |
| 온도 · Thermal | CPU, GPU, SSD and battery temperatures, fan RPM, 10-minute temperature graph |
| 팬 · Fans | Fan control (below). Hidden on Macs without fans |
| 앱 · Apps | Apps using the most CPU, CPU power and memory, with helper processes grouped into their app |
| 에이전트 · Agents | Coding agents running in your terminal (below) |

The columns button at the top right switches the shape between **기본** (Basic, rounded) and **광화문** (Gwanghwamun, the main gate of Gyeongbokgung Palace in Seoul).

<p align="center">
  <img src="docs/images/gwanghwamun.png" width="760" alt="The dashboard set in the stone base of a black Gwanghwamun gate silhouette">
</p>

### Hidden menu bar icons

When the menu bar is full, macOS hides the icons that don't fit behind the notch, and there is no way to reach them. Click `⌄` to list them in a panel under the menu bar, then click one to open it.

- **Hide icons on purpose**: in the panel, click **정리** (Arrange). Hold ⌘ and drag icons in the menu bar to the left of `|`, then click **완료** (Done). To bring one back, ⌘-drag it to the right of `|`.
- **Right-click an icon** in the panel for **열기** (Open), **Finder에서 보기** (Show in Finder) and **종료** (Quit that app). An app's own right-click menu can't be opened this way, because macOS only lets the Accessibility API press icons.
- Cheoma presses icons through the Accessibility API. It never moves your pointer or rearranges your icons.

### Alerts

<p align="center">
  <img src="docs/images/alerts.png" width="460" alt="Alerts beside the notch: charging 90%, overheating, very low memory, battery 10%">
</p>

Small alerts appear beside the notch for about three seconds, without sound:

- Charger connected or disconnected, and screen unlocked
- Warnings: overheating, low memory, and battery at 20% and 10%. Each kind shows at most once every 10 minutes, unless it gets worse. Turn them off with right-click `⌄` › **경고 알림** (Warning alerts).
- Your own messages, sent from Terminal (see [Alerts from Terminal](#alerts-from-terminal))

### Fan control

<p align="center">
  <img src="docs/images/fans.png" width="760" alt="Fans tab in temperature mode: current RPM of two fans and a temperature-to-RPM curve">
</p>

Pick a mode in the **팬** (Fans) tab. Cheoma remembers it and applies it again the next time it starts.

- **자동** (Auto): macOS controls the fans. This is the default.
- **고정** (Fixed): set an RPM with the slider.
  - Turn off **좌우 같이** (Link) to set each fan separately.
  - **지금 속도 저장** (Save current speed) keeps up to four speeds you can apply with one click.
  - **멈춤** (Stop) stops the fans, if your Mac allows it.
- **온도별** (By temperature): drag eight points from 30 to 100 °C to draw a temperature-to-RPM curve.
  - **곡선** (Smooth) blends between points. **계단** (Stepped) holds each speed until the next point.
  - Points in the grey band at the bottom leave that range to macOS. **기본값** (Default) restores the starting curve.

Safety:

- Manual speeds only last while Cheoma runs. When it quits, crashes or stops responding for 20 seconds, the fans go back to automatic. Time asleep doesn't count.
- The fans also go back to automatic when the CPU passes 95 °C, or 85 °C while they are stopped. Cheoma then shows Auto and tells you.
- If handing the fans back to macOS fails, the helper keeps trying every 2 seconds.
- If the fans don't reach the speed you set within 8 seconds, Cheoma switches back to automatic and tells you.
- The helper can only set each fan between its own minimum and maximum speed, or hand control back to macOS.
- The helper only talks to the Cheoma it was installed for, checked by code signature.

### Coding agents

The **에이전트** (Agents) tab watches the coding agents running in your terminal: Claude Code, Codex, OpenCode, pi, Hermes and Antigravity CLI (agy). You can see which one is waiting for you without hunting through windows.

<p align="center">
  <img src="docs/images/agents.png" width="760" alt="Agents tab: a list of agent sessions with their state, and a Claude Code session asking to proceed with three numbered choices">
</p>

- **State**: each session shows **작업 중** (Working), **선택 기다림** (Waiting for a choice) or **입력 기다림** (Waiting for input). When an agent asks something or finishes its turn, an alert appears beside the notch. Hover over the alert to open that session.
- **Answer from the notch**: see the agent's screen, pick a numbered choice, or type a reply. **터미널로 가기** (Go to terminal) brings its window to the front. In Terminal.app tabs Cheoma can only send text and Return; tmux sessions get every key.
- **Subscription limits**: the bar at the top shows how much of its 5-hour and weekly limits each Codex, Claude and Antigravity account has used. While the tab is open, Cheoma asks the `claude`, `codex` and `agy` you have installed for the current numbers, so what you use in the desktop apps, on the web or on another device counts too. No model is called. The people button lists every account with its email, plan and model-specific limits, and says when one needs signing in again. In the Settings window you can show Claude as an estimated API cost instead.
- **Several Claude accounts**: Cheoma finds `~/.claude` and every `~/.claude-*` folder you use with `CLAUDE_CONFIG_DIR`, and labels each session with its account. Codex works the same way with `~/.codex` and `~/.codex-*` folders used with `CODEX_HOME`.
- **Add an account**: Settings › 계정 › 계정 추가 makes the next `~/.claude-accountN` or `~/.codex-accountN` folder, appends `alias claudeN=…` (or `codexN`) to your shell file, and starts the login in Terminal.
- **Antigravity limits**: the 5-hour and weekly limits of the Antigravity CLI account (Gemini, Claude · GPT) come from `agy usage --json`. It takes more than 5 seconds to answer, so Cheoma also asks once after it starts and again after you use `agy`, even while the tab is closed. `agy` starts your MCP servers each time it is asked and has no setting to skip them.
- **Local models**: when Ollama, LM Studio (with its server on), Unsloth Studio or a llama.cpp `llama-server` is running, the accounts view shows which models are loaded and how much memory they use. The usage strip shows them too when there is room.
- **Only the agents you use**: turn off any agent in Settings › 에이전트 and it leaves the session list, the launcher, the usage strip and alerts.
- **New agent**: **+** starts an agent in a folder you pick, in a new tmux session. For Claude Code and Codex you can pick the account; by default it's the one with the most room left in its limits.
- **Resume**: click a session under **최근 기록** (Recent) and choose **이어서 하기** (Resume). To move a conversation to another Claude account, for example when one runs out, choose that account instead. Cheoma copies the conversation there and leaves the original in place. Claude Code may ask whether you trust the folder the first time that account opens it.
- Drag the **크기 조절** (Resize) handle at the bottom right to set the tab’s width and height. The tab remembers its size the next time you open the app. Double-click the handle to restore the default.
- **Text size**: the 가 buttons in the gear pane, or the Settings window, make the text 115%, 130% or 150% bigger. The tab grows with it. The terminal preview has its own size: **−** and **+** at its top-right corner go from **맞춤** (Fit, shrinks so the longest line fits) up to 20 pt, wrapping lines that don't fit.

To set it up, click the gear button in the Agents tab:

- **Terminal 연결** (Connect Terminal) lets Cheoma read and answer sessions in Terminal.app tabs. tmux sessions don't need it.
- **모두 연결** (Connect all) adds Cheoma's hooks so alerts arrive the moment something happens. For Claude Code it edits `settings.json` in each config folder, and also sets the status line if you don't have one, which shows the limits there and records them as you go. For Codex it sets `notify` in `config.toml` if nothing else uses it. Other settings are left alone, and the original file is kept as `.cheoma-backup`. **연결 해제** (Disconnect) in Settings › 에이전트 (Agents) removes only Cheoma's entries.
- New agents and resuming need tmux: `brew install tmux`.

Claude Code also runs on its own sometimes while you're away: it compacts an idle conversation before its cache expires, and writes a recap for when you come back. Both use a little of your plan. Cheoma shows these as waiting, without alerts. To turn them off, add `"idleCompaction": false` to `settings.json`, and turn off recaps in `/config`.

### Dictation

Hold a key, talk, and let go: what you said is typed into the app you were using. It's off until you turn on **받아쓰기 사용** (Use dictation) in Settings › 받아쓰기 (Dictation).

- **Key**: right ⌥ by default, or right ⌘ or fn in Settings. With **두 번 눌러 계속 듣기** (Double-press to keep listening) on, a quick double press keeps listening until you press it again. Esc cancels, and the Esc doesn't reach the app underneath. Up to 2 minutes at a time.
- **Engine**: **Apple 음성 인식** (Apple speech recognition, macOS 26 or later) shows the words in the notch as you speak. **Whisper** uses `whisper-cli` (`brew install whisper-cpp`) and a `ggml-*.bin` model in `~/models` or one you pick, and is better at Korean mixed with English terms. Both run on your Mac.
- **용어집** (Glossary): one entry per line, `heard → written` to replace, or a single word to help the engine. Common developer terms are built in, so 도커를 becomes Docker를.
- **Paste**: Cheoma pastes with ⌘V, or through the Edit menu in Chromium and Electron apps. In password fields and during secure input it only copies to the clipboard. **붙여넣은 후 클립보드 복원** (Restore clipboard after pasting) puts your clipboard back; on macOS 26 that needs Cheoma allowed under Paste from Other Apps.
- Locking the screen or going to sleep throws away what's being heard. The **테스트** (Test) field at the bottom of the Dictation settings lets you try it first.

### Right-click menu

Right-click `⌄` in the menu bar:

| Menu item | Meaning |
|---|---|
| 가려진 아이콘 보기 | Show hidden icons |
| \| 왼쪽 아이콘 숨기기 | Hide icons left of \| |
| 노치 알림 테스트 | Test notch alert |
| 경고 알림 (과열·메모리·배터리) | Warning alerts (heat, memory, battery) |
| 로그인 시 열기 | Open at login |
| 노치 모양 › 기본 / 광화문 | Notch shape › Basic / Gwanghwamun |
| 설정… (⌘,) | Settings… : general, agents, accounts and updates in one window |
| 업데이트 확인… | Check for updates… : checks now and opens Settings › 업데이트 (Updates) |
| 종료 | Quit |

### Alerts from Terminal

```sh
/Applications/Cheoma.app/Contents/MacOS/Cheoma --notify "Build done" --symbol hammer.fill --color green
```

`--symbol` takes any SF Symbol name. `--color` takes green, red, orange, yellow, blue, purple, pink, cyan, teal, white or gray. Messages are cut at 40 characters.

To hear back when a long job finishes:

```sh
make && /Applications/Cheoma.app/Contents/MacOS/Cheoma --notify "Build passed" --symbol checkmark.circle.fill --color green \
     || /Applications/Cheoma.app/Contents/MacOS/Cheoma --notify "Build failed" --symbol xmark.circle.fill --color red
```

## Permissions

| Permission | Why | Where |
|---|---|---|
| Accessibility | To read and press menu bar icons hidden behind the notch, and for dictation to catch its key and paste in other apps | `⌄` › 권한 허용…, or System Settings › Privacy & Security › Accessibility |
| Microphone | To hear you while the dictation key is held (only if you turn dictation on) | Settings › 받아쓰기 › 권한 |
| Paste from Other Apps (macOS 26) | To put your clipboard back after dictation pastes (optional) | Settings › 받아쓰기 › 붙여넣기 |
| Automation › Terminal | To read and answer agent sessions in Terminal.app tabs (only if you use the Agents tab) | Agents tab › gear › Terminal 연결 |
| Administrator password, once | To install the fan helper, a small background service that runs as root and sets fan speeds | Fans tab › 도우미 설치 |

The dashboard, sensors and alerts need no permission.

## Privacy

The only thing Cheoma itself sends over the network is the update check. Shortly after launch and then once a day, it asks GitHub for the latest release (`api.github.com/repos/m-kim77/cheoma/releases/latest`). The request carries the app name and version (`Cheoma/0.3.1`) and, like any web request, your IP address. Nothing else: no analytics, no accounts, and everything Cheoma measures stays on your Mac.

To turn the check off, switch off **자동으로 업데이트 확인** (Check for updates automatically) in Settings › 업데이트 (Updates). Cheoma itself then makes no network requests.

To show your subscription limits, Cheoma also runs the `claude`, `codex` and `agy` you have installed. They contact Anthropic, OpenAI and Google with the sign-in they already have, as when you run `/usage` yourself, and may make other requests of their own. No model is called, and Cheoma does not send your sign-in anywhere. While the limits are on screen, `claude` and `codex` are asked about once a minute and `agy` about every 5 minutes. At other times only `agy` is asked: once after Cheoma starts, then at most every 15 minutes and only if you have used `agy` since. To stop this, switch off **CLI에서 한도 확인** (Check limits with the CLIs) in Settings › 에이전트 (Agents). The limits then come only from what terminal sessions leave on your Mac.

The Agents tab reads files the agents keep on your Mac (session status, conversation logs and the account and limit info they save) and terminal screens. It changes agent settings only when you click **모두 연결** (Connect all), and copies a conversation only when you resume it in another account.

Dictation listens only while the key is held. Speech is turned into text on your Mac and dropped right after, and nothing is sent anywhere.

## Update

When a new version is out, a **새 버전 0.2.0** (New version) alert slides out of the notch once. Click it to open the release page. Settings › 업데이트 (Updates) shows what changed, with a **다운로드** (Download) button. **지금 확인** (Check now) there, or right-click `⌄` › **업데이트 확인…**, checks right away. If you turned the check off, click **Watch** › **Custom** › **Releases** at the top of this page instead.

If you installed Cheoma with Homebrew, run this. Homebrew quits Cheoma, replaces it and opens it again.

```sh
brew upgrade --cask cheoma
```

Otherwise, replace it by hand:

1. Quit Cheoma: right-click `⌄` › **종료** (Quit).
2. Download the new [`Cheoma.zip`](https://github.com/m-kim77/cheoma/releases/latest/download/Cheoma.zip), replace `Cheoma.app` in Applications, and open it.

Your permissions, settings and graph history are kept. When the fan helper itself has changed, the Fans tab shows **다시 설치** (Reinstall): click it and enter your password. What changed in each version is in the [changelog](CHANGELOG.md).

To switch an existing copy to Homebrew, quit Cheoma, move the old `Cheoma.app` to the Trash, and run the install command above. Your settings stay.

### From 0.3.0 or earlier

Those versions weren't signed with a Developer ID, so macOS treats 0.3.1 as a different app. You need to do this once:

- **Hidden icons and dictation**: in System Settings › Privacy & Security › Accessibility, select Cheoma, remove it with `−`, and allow it again. Or run `tccutil reset Accessibility io.github.m-kim77.cheoma`. Dictation also asks for the microphone again.
- **Fan control**: in the Fans tab, click **다시 설치** (Reinstall) and enter your password.

## Uninstall

1. If you connected coding agents: Settings › 에이전트 (Agents) › **연결 해제** (Disconnect). Left in place, the hooks do nothing once the app is gone.
2. If you installed the fan helper: in the Fans tab, choose **자동** (Auto) and click **도우미 제거** (Remove helper) at the bottom right.
3. Right-click `⌄`: turn off **로그인 시 열기** if it is on, then click **종료**.
4. Move `Cheoma.app` to the Trash, or run `brew uninstall --cask cheoma` if you installed it with Homebrew.
5. To remove settings, graph history, the log and the permission entry:

   ```sh
   defaults delete io.github.m-kim77.cheoma
   rm -rf ~/Library/Application\ Support/Cheoma ~/Library/Logs/Cheoma.log
   tccutil reset Accessibility io.github.m-kim77.cheoma
   ```

With Homebrew, `brew uninstall --zap --cask cheoma` removes the app, the fan helper, settings, graph history and logs in one go.

If you deleted the app before removing the fan helper:

```sh
sudo launchctl bootout system/io.github.m-kim77.cheoma.fanhelper
sudo rm /Library/LaunchDaemons/io.github.m-kim77.cheoma.fanhelper.plist /Library/PrivilegedHelperTools/io.github.m-kim77.cheoma.fanhelper
```

## Troubleshooting

- **I can't find `⌄`**: on a crowded menu bar, Cheoma's own items can end up behind the notch too. Quit a menu bar app or two, then hold ⌘ and drag `⌄` to the right, nearer the clock. macOS remembers where you put it.
- **Hidden icons don't respond**: in System Settings › Privacy & Security › Accessibility, remove Cheoma with `−` and allow it again. This is needed once after [updating from 0.3.0 or earlier](#from-030-or-earlier).
- **The dashboard doesn't open**: point at the notch itself. Macs without a notch get a small black notch at the top center of the screen.
- **A value shows "—"**: per-component power (IOReport) and the power, temperature and fan sensors (SMC) are interfaces Apple doesn't document. If a macOS update blocks one, only that value goes blank.
- **Logs**: `~/Library/Logs/Cheoma.log`, and `/var/log/io.github.m-kim77.cheoma.fanhelper.log` for the fan helper.

Something else? [Open an issue](https://github.com/m-kim77/cheoma/issues).

## Notes

- Fan control is tested on a MacBook Pro (M5 Max). M1 and M2 Macs may handle manual fan control differently; if the fans don't follow, Cheoma goes back to automatic within 8 seconds. MacBook Air has no fans, so it has no Fans tab.
- Other apps' frame rates aren't available through public APIs, so only the display's refresh rate is shown.
- The Apps tab shows only your own processes. System processes such as WindowServer and kernel_task can't be read without root. "CPU power" is the CPU energy macOS measures for each process, so it doesn't include power used by the GPU. GPU use per app isn't shown, because the numbers macOS gives for it aren't always right.
- Cheoma uses about 0.2% CPU with the dashboard closed and about 1% with it open. Watching about 15 agent sessions adds about 0.5%.

## Build from source

Requires an Apple Silicon Mac with Xcode or the Xcode Command Line Tools (Swift 5.9 or later).

```sh
git clone https://github.com/m-kim77/cheoma.git
cd cheoma
scripts/build-app.sh --install   # release build → ~/Applications/Cheoma.app
open ~/Applications/Cheoma.app
```

- The script signs with the first Developer ID Application or Apple Development certificate in your keychain, so the Accessibility permission survives rebuilds. With neither, it signs ad-hoc and you have to allow Accessibility again after every build. Set `SIGN_IDENTITY` to pick a certificate, or `SIGN_IDENTITY=-` to force ad-hoc signing.
- It builds with two jobs by default (`JOBS=2`) to keep the fans quiet.
- For quick runs during development, `swift build && .build/debug/Cheoma` starts the app without a bundle. Launch at login isn't available that way.
- `scripts/test.sh` runs the unit tests. XCTest comes with Xcode, so the script uses Xcode's toolchain when only the command line tools are selected.

Developer options:

| Option | What it does |
|---|---|
| `--stats` | Print sensor readings for 3 seconds without UI |
| `--menubar-items` | List menu bar icons and whether they are hidden |
| `--render <folder>` | Save the notch UI as PNGs and check that every tab fits its open size (debug builds, no screen recording permission needed) |
| `--render <folder> --only live --window` | Draw only the agents tab, with this Mac's real sessions and limits (`agents` and `settings` draw those screens with sample data) |
| `--usage` | Print the limits the CLIs report, token use, estimated cost and recent sessions |
| `--bench [seconds] [tab]` | Measure sensor read times, CPU usage, graph draws and layout passes per state, and the cost of each opening and closing |
| `--notify "text" [--symbol name] [--color green]` | Show an alert in the running app |

Project layout:

```
Sources/
├── Cheoma/              the app
│   ├── Notch/           notch window, shapes, dashboard tabs
│   ├── MenuBar/         menu bar items (⌄, |) and the hidden icons panel
│   ├── Stats/           sensors (CPU, GPU, memory, network, disk, power, thermal, per-app usage) and history
│   ├── Fans/            talking to and installing the fan helper
│   ├── Events/          charger and unlock events, warning alerts
│   ├── Agents/          finding coding agent sessions, reading their screens and usage, hooks, tmux and Terminal
│   ├── Settings/        the Settings window
│   ├── Updates/         checking GitHub for a new release
│   └── Debug/           --render previews and --bench
├── CheomaShared/        SMC access and the fan helper's XPC protocol, shared by both
└── CheomaFanHelper/     the root fan helper
```

Development notes are in Korean: [progress](docs/PROGRESS.md), [technical notes](docs/NOTES.md) and [distribution plan](docs/DISTRIBUTION.md).

## License

[GPL-3.0](LICENSE). If you distribute a modified version, you must share its source under the same license. Please don't use the name "Cheoma" or its icon for forks.

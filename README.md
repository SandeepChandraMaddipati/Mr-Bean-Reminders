# Mr Bean Reminders

A small macOS menu bar app that sends you gentle reminders. Mr Bean waves and
the message sits in a white box beside him.

Made with love, by Sandeep Maddipati.

## Install

1. Open `dist/MrBeanReminders.dmg`.
2. Drag **Mr Bean Reminders** to the Applications folder.
3. Open the app. The first time, right-click the app, then choose **Open**, then **Open**.
   The app is signed locally, not by Apple, so macOS asks once.
   You can also run:
   `xattr -dr com.apple.quarantine "/Applications/Mr Bean Reminders.app"`

The app has no Dock icon. It runs in the menu bar: click the bell icon.

## Features

### Reminders
- Blink your eyes — every 10 sec.
- Drink water — every 1 hr.
- Look far away — every 30 min.
- Take a break — every 2 hr. This is the old Relax reminder too.
- Fix your posture and roll your shoulders — every 45 min.
- Add your own reminder: emoji, title, message and interval.
- Each reminder has its own switch, so you can turn it off without deleting it.
- Each interval is set in sec, min or hr. Edit it and the new time starts at once.
- Each row shows the time to the next reminder (e.g. "in 3s"), so you can see the new interval working.
- Play the reminder at once with the ▶ button in Settings.
- **Confirm** per reminder. Off: the card goes after 3 seconds. On: the card stays until you click **Done**.
- **Repeat** per reminder: **Every** (sec, min, hr), **Weekly** (pick one or more days and a time), or **Monthly** (pick days, e.g. 1 and 15, and a time). Weekly and monthly fire at the chosen time.
- Defaults: Drink water, Take a break and Fix your posture wait for **Done**. A **Vitamin D tablet** reminder comes every Wednesday at 11:00 and waits for **Done**.

### The reminder card
- Comes to the top center of the screen the first time.
- Shows above all normal app windows.
- Stays for 3 seconds, with a thin progress bar.
- If two reminders fall at the same time, both come: the cards show one after the other.
- Has a × button to close it early.
- Small size: 306 × 46.
- A small drag handle sits on the right edge of the card. Press it and drag the card anywhere.
  The card stays up while you drag, and the place is saved. Next reminders come to that place,
  also after a restart.
- Menu item **Show a reminder now** shows a test card.
- **Reset card position** in Settings sends the card back to the top center.

### Pause all
- Pause for 1 hour, 3 hours, 2 days or 3 days.
- Custom pause: any number of hours or days (1 to 365).
- Resume at any time from Settings or from the menu bar.
- The menu shows "Paused until <time>". The bell icon changes to a crossed bell.
- A pause stays in place after a restart until the time runs out.

### Screen sharing
- The card never goes into a screen share, recording or screenshot. macOS leaves it out
  of every capture, so other people on a Teams, Zoom or Meet call never see it.
- Reminders keep coming during a call or a screen share. You see the card; other people do not.
- Option **Also hide reminders on my screen during a share**, off by default. Turn it on
  if you want the card hidden on your own screen too during a share or a call.
- Runs of screen share and remote control apps count at once: Screen Sharing,
  TeamViewer, AnyDesk, RustDesk, OBS.
- Meeting apps (Teams, Zoom, Webex, Meet, Discord, Slack, FaceTime) count while they use
  the microphone, which is true for the whole call and needs no extra permission.
- A window title also counts when it shows "is sharing", "sharing toolbar" or
  "Screen Recording". Window titles need the Screen Recording permission, so this is
  only a fallback.
- If you turn on the hide option, a card that falls during a share is kept, not dropped.
  It comes as soon as the share ends.
- After the Mac sleeps, the timers start again from that moment, so a pile of old cards
  does not come at once.
- This is a best guess. macOS has no official signal for an active screen share.
- Settings shows "Screen share: none" or the reason, so you can see why a card is hidden.

### If a card does not come
- Settings shows "Last card: <time> · <title>" and a **Show log file** button.
- The log is at `~/Library/Logs/MrBeanReminders.log`. It lists each card, each held card and each wake.
- Turn off **Hide reminders while screen sharing** to rule out the screen share check.
  For a sure result, use **Pause all** during a sharing call.

### Start at login
- On by default. The app sets the login item on each launch.
- Toggle it in Settings. If macOS blocks the login item, Settings tells you where to add it.

### Data and privacy
- No internet, no account, no analytics, no screen recording.
- All data stays on your Mac, in the app's own settings store.

### Install on another Mac
- Open the DMG, then drag **Mr Bean Reminders** into **Applications** before you open it.
- The app is signed locally, not by Apple. If macOS says it cannot check the app:
  right-click the app, choose **Open**, then choose **Open** again.
- If it still does not open, run in Terminal:
  `xattr -dr com.apple.quarantine "/Applications/Mr Bean Reminders.app"`
- The picture for Mr Bean is read from inside the app bundle. The app needs no other file.

### Other
- Universal build: runs on Apple Silicon and Intel Macs.
- Needs macOS 13 or later.
- Settings footer: "Made with love, by Sandeep Maddipati".

## Build from source

Needs Xcode Command Line Tools with Swift 6 or later.

```bash
./build.sh
```

The script compiles a release build for arm64 and x86_64, makes
`dist/Mr Bean Reminders.app`, adds the icon, signs it locally, and writes
`dist/MrBeanReminders.dmg`.

## Project layout

- `Sources/MrBeanReminders/AppDelegate.swift` — menu bar item, menu, settings window.
- `Sources/MrBeanReminders/ReminderStore.swift` — reminder data, schedule, pause, saving.
- `Sources/MrBeanReminders/PanelController.swift` — floating card, drag, saved place.
- `Sources/MrBeanReminders/ReminderCardView.swift` — the card design.
- `Sources/MrBeanReminders/SettingsView.swift` — the settings window.
- `Sources/MrBeanReminders/ScreenShareDetector.swift` — screen share check.
- `Sources/MrBeanReminders/LaunchAtLogin.swift` — login item.
- `Sources/MrBeanReminders/Resources/mrbean.jpg` — Mr Bean picture.

## Test mode (for developers)

Run the app binary with an environment variable:

```bash
MB_SELFTEST=1 "dist/Mr Bean Reminders.app/Contents/MacOS/MrBeanReminders"
```

It prints the reminder count, the screen share state and the card place, then quits.
To save a picture of the card, add `MB_RENDER=/tmp/card.png`.

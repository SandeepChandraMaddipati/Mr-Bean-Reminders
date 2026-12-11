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
- Take a break — every 2 hr.
- Fix your posture and roll your shoulders — every 45 min.
- Add your own reminder: emoji, title, message and interval.
- Each reminder has its own switch, so you can turn it off without deleting it.
- Each interval is set in sec, min or hr. Edit it and the new time starts at once.
- Each row shows the time to the next reminder (e.g. "in 3s"), so you can see the new interval working.
- Play the reminder at once with the ▶ button in Settings.

### The reminder card
- Comes to the top center of the screen the first time.
- Shows above all normal app windows.
- Stays for 3 seconds, with a thin progress bar.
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
- Option **Hide reminders while screen sharing**, on by default.
- Checks for meeting apps: Zoom, Microsoft Teams, Webex, BlueJeans, GoToMeeting,
  Screen Sharing, QuickTime Player, OBS, TeamViewer, AnyDesk, RustDesk.
- Checks window titles for: "Meet -", "Zoom Meeting", "Teams Meeting",
  "Webex Meeting", "is sharing", "is presenting", "Screen Recording", "Screen Sharing".
- This is a best guess. macOS has no official signal for an active screen share.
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

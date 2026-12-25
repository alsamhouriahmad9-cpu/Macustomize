<p align="center"><img src="docs/icon.png" width="128" alt="Macustomize icon"></p>

<h1 align="center">Macustomize</h1>

<p align="center">Turn your MacBook's notch into a Dynamic Island, and make the top of your screen your own.</p>

---

## What it does

- **Music in the notch.** Spotify, Apple Music, YouTube in Chrome or Safari, and other players (podcasts, video apps). Cover art, controls and sound bars around the notch; synced lyrics when the island is open.
- **Search and switch.** A tiny search on the song card (Spotify or YouTube), and one-click buttons to jump back to Spotify or YouTube.
- **Focus timer.** A Pomodoro timer with focus and break colors, and optional ambient sounds (rain, fire, waves).
- **Shelf.** Drag files onto the notch to keep them handy; drag them out again when you need them.
- **Corner stash.** Rest the pointer in the top-left corner and click the little Stash tab, or drag a file to the corner: a pocket for files you want to keep (copies go to Documents › Stash).
- **Trackpad edges** (newer than the 2.1 download; use install option 1). Hold a key (right ⌘, or one you pick) and slide the trackpad's left edge for brightness or the right edge for volume, or tap the top edge for the tools you choose, up to eight: copy text from anything on screen (or a QR code's link), screenshots, screen recording, a color picker, switching speakers, keeping the Mac awake, light/dark mode, locking, opening an app or running a shortcut.
- **Draw to open** (also newer than 2.1). Hold right ⌥ (or a key you pick) and draw a shape on the trackpad to open the app you chose for it. Your drawing glows in the notch as you go.
- **Digital time** (newer than 2.1). A glowing digital clock and the date on the closed notch, making way for the music when a song plays.
- **Dock tune-up** (newer than 2.1). Gaps between apps, no recent apps, and instant hide and show.
- **Clipboard history.** The text you copy, ready to copy again. Anything a password manager marks as secret is skipped.
- **Live activities.** Charging animation, battery, AirPods and Bluetooth connections, AirDrop arrivals, screenshots.
- **Easy to start.** A short welcome guide on first launch helps you pick a look, the features you want and how the island opens.
- **Your settings everywhere.** Settings sync through iCloud Drive to every Mac signed in to your Apple ID. No account to make.
- **Light on your Mac.** Usually well under 2% CPU.

## Install

There are two ways. Both end up with the same kind of app in your Applications folder.

### Option 1: Build it on your Mac (no warning)

macOS only blocks apps that were downloaded, so one built on your own Mac from this source code opens normally. In Terminal:

```bash
git clone https://github.com/alsamhouriahmad9-cpu/Macustomize.git && cd Macustomize && ./build.sh && open /Applications/Macustomize.app
```

You need Apple's free Command Line Tools. If you don't have them, run `xcode-select --install` first.

### Option 2: Download it (one extra step)

1. Download **Macustomize.zip** from the [latest release](../../releases/latest) and open it.
2. Drag **Macustomize** into your **Applications** folder.
3. Open it. macOS says it *"could not verify Macustomize is free of malware."* Click **Done**, not Move to Trash.
4. Open **System Settings** › **Privacy & Security**, scroll to the bottom and click **Open Anyway** next to Macustomize. Confirm with your password or Touch ID.

You only do this once.

### Why does macOS warn about it?

Apple only checks apps from people with a paid developer membership. This is a free project without one, so **Apple hasn't checked it**. The warning means "not checked", not "malware found". You don't have to take my word for it:

- **Read the code.** All of it is in this repository, and Option 1 runs exactly what you see here.
- **Check the download.** The release page shows the SHA-256 of Macustomize.zip. Compare it with `shasum -a 256 ~/Downloads/Macustomize.zip`.
- **Scan it.** Upload the zip to a scanner such as [VirusTotal](https://www.virustotal.com) before you open it.
- **Say no.** Every permission below is asked for by macOS, and you can refuse any of them. Only the feature that needs it stops working.

Macustomize lives in the menu bar (the icon with the three sliders). Click it for Settings.

**Needs:** macOS 14 Sonoma or later. Made for Macs with a notch; on other Macs it shows as a pill at the top of the screen.

### Permissions it may ask for

- **Automation** (Spotify, Music, Chrome, Safari): to show what's playing and control it.
- **Bluetooth**: to show when your AirPods or other devices connect.
- **Screen Recording** (optional): only for the trackpad edge's screenshot, recording and text tools.

There are no ads, accounts or tracking. The app goes online to look up lyrics (LRCLIB), song details (Deezer) and cover art (Spotify, YouTube), and to reach Spotify if you sign in. Settings sync through your own iCloud Drive.

Some features (trackpad edges, brightness, now playing) use private parts of macOS that Apple doesn't document, so a macOS update could break them.

### Spotify sign-in (optional)

For your playlists and in-island search, Macustomize signs in to Spotify with a free key you make yourself (Settings › Music explains how, in about two minutes). No password goes through Macustomize; the sign-in is kept in your Keychain.

## Build it yourself

Option 1 above does this. You only need Apple's Command Line Tools, not Xcode. `./build.sh` builds the app, signs it and installs it to /Applications. `./build.sh --no-install` only builds it. `tools/make-release.sh` makes the download zip for a release.

## Credits

- Ambient sounds from [OpenGameArt.org](https://opengameart.org), all CC0 (public domain): [Rain (loopable)](https://opengameart.org/content/rain-loopable), [Fireplace sound loop](https://opengameart.org/content/fireplace-sound-loop), [Sea and river wave sounds](https://opengameart.org/content/sea-and-river-wave-sounds).
- Synced lyrics from [LRCLIB](https://lrclib.net).

Macustomize isn't made by or affiliated with Apple. Mac and MacBook are trademarks of Apple Inc.

## License

[MIT](LICENSE)

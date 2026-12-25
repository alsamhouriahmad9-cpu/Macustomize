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
- **Trackpad edges.** Hold a key (right ⌘, or one you pick) and slide the trackpad's left edge for brightness or the right edge for volume, or tap the top edge for five tools you choose: copy text from anything on screen (or a QR code's link), screenshots, screen recording, a color picker, switching speakers, keeping the Mac awake, light/dark mode, locking, opening an app or running a shortcut.
- **Clipboard history.** The text you copy, ready to copy again. Anything a password manager marks as secret is skipped.
- **Live activities.** Charging animation, battery, AirPods and Bluetooth connections, AirDrop arrivals, screenshots.
- **Easy to start.** A short welcome guide on first launch helps you pick a look, the features you want and how the island opens.
- **Your settings everywhere.** Settings sync through iCloud Drive to every Mac signed in to your Apple ID. No account to make.
- **Light on your Mac.** Usually well under 2% CPU.

## Install

1. Download **Macustomize.zip** from the [latest release](../../releases/latest) and open it.
2. Drag **Macustomize** into your **Applications** folder.
3. Open it. The first time, macOS shows a warning (see below). That's expected.

### "Apple could not verify Macustomize is free of malware"

**Macustomize is safe.** macOS shows this for every app that isn't from the App Store or a paid Apple developer account. Macustomize is free and made without one, so Apple hasn't checked it. The full source code is right here for anyone to read.

To open it, once:

1. In the warning, click **Done**. Don't click Move to Trash.
2. Open **System Settings** › **Privacy & Security**.
3. Scroll to the bottom. Next to *"Macustomize" was blocked to protect your Mac*, click **Open Anyway**.
4. Click **Open Anyway** again and enter your password or use Touch ID.

That's it: from now on it opens like any other app, and a short welcome guide helps you set it up.

<details>
<summary>Prefer Terminal?</summary>

After moving the app to Applications, run this once, then open it normally:

```bash
xattr -dr com.apple.quarantine /Applications/Macustomize.app
```
</details>

Macustomize lives in the menu bar (the icon with the three sliders). Click it for Settings.

**Needs:** macOS 14 Sonoma or later. Made for Macs with a notch; on other Macs it shows as a pill at the top of the screen.

### Permissions it may ask for

- **Automation** (Spotify, Music, Chrome, Safari): to show what's playing and control it.
- **Bluetooth**: to show when your AirPods or other devices connect.
- **Screen Recording** (optional): only for the trackpad edge's screenshot, recording and text tools.

Everything stays on your Mac, apart from looking up lyrics (LRCLIB) and song details (Deezer), and Spotify if you sign in.

### Spotify sign-in (optional)

For your playlists and in-island search, Macustomize signs in to Spotify with a free key you make yourself (Settings › Music explains how, in about two minutes). No password goes through Macustomize; the sign-in is kept in your Keychain.

## Build it yourself

You only need Apple's Command Line Tools (`xcode-select --install`), not Xcode.

```bash
./build.sh
```

That builds the app, signs it and installs it to /Applications. `./build.sh --no-install` only builds it. `tools/make-release.sh` makes the download zip for a release.

## Credits

- Ambient sounds from [OpenGameArt.org](https://opengameart.org), all CC0 (public domain): [Rain (loopable)](https://opengameart.org/content/rain-loopable), [Fireplace sound loop](https://opengameart.org/content/fireplace-sound-loop), [Sea and river wave sounds](https://opengameart.org/content/sea-and-river-wave-sounds).
- Synced lyrics from [LRCLIB](https://lrclib.net).

Macustomize isn't made by or affiliated with Apple. Mac and MacBook are trademarks of Apple Inc.

## License

[MIT](LICENSE)

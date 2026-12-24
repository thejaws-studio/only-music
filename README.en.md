[中文](README.md) | **English**

# OnlyMusic

Play only music on your Bluetooth speaker. Voice messages, videos and alerts stay on the Mac.

- Starts working as soon as the speaker connects, and steps aside when it disconnects.
- Touches only the music apps you choose. Chats, calls and browsers are left alone.
- Walks you through setup in four steps that check themselves off.
- No drivers and no network access. Sound is never saved or uploaded.
- Free and open source, in English and Chinese.

Requires macOS 14.4 or later, on Apple silicon or Intel.

<img src="docs/home-en.png" width="640" alt="Home page: music goes to the speaker, everything else stays on the Mac">

(Screenshot from a test machine. The BlackHole devices are virtual sound cards used for testing. You will see your own speaker and Mac.)

## Install

1. Download [OnlyMusic.zip](https://github.com/thejaws-studio/only-music/releases/latest/download/OnlyMusic.zip), unzip it, and drag OnlyMusic into Applications.
2. Open it. The app isn't notarized by Apple, so macOS blocks it the first time. Click Done.
   Then open System Settings → Privacy & Security, scroll down to Security, click Open Anyway, and confirm.
3. Follow the four steps in Get Started: connect the speaker, choose it, click Allow, and play a song.

While music plays, macOS shows a purple dot in the menu bar. It means an app is receiving system audio, so OnlyMusic is working.

## Update

1. Quit the old version: click the speaker icon in the menu bar, then Quit. Finder can't replace the app while it's open.
2. Download the new version, drag it into Applications to replace the old one, and open it. Your settings are kept.
3. macOS treats each new version as a new app, so you need to click Open Anyway and Allow once more.
   If the volume keys change your speaker, also click Allow on the Home page to give that permission again.

## What to expect

| When you… | This happens |
|---|---|
| Connect the speaker | Music plays on the speaker. Everything else stays where it was |
| Close the window | It keeps working. Open it again from the Dock or the menu bar |
| Press the volume keys | They change the other sounds on the Mac by default. You can point them at the speaker, see below |
| Switch the Mac's output to the speaker yourself | It pauses instead of fighting you. Switch away or click Resume Music Only to continue |
| Disconnect the speaker | Music returns to the Mac |
| Turn it off or quit | Every system setting it changed is put back |

Apple Music, Spotify, NetEase Cloud Music and QQ Music work out of the box, and you can add other players.
You can add a browser too, but then all of the browser's sound goes to the speaker.

Open at login, the Dock icon and the app language are in Settings.

Everything you use day to day is under the speaker icon in the menu bar: the main switch, the speaker and its volume, which apps play on it, and what the volume keys control.

<img src="docs/panel-en.png" width="320" alt="Menu bar panel: main switch, speaker volume, app list and volume keys">

### Change the speaker with the volume keys

On the Home page or in the menu bar panel, choose what the volume keys control:

- **Auto**: the speaker while music plays, and the Mac the rest of the time.
- **Speaker**: always the speaker while it's connected.
- **Mac**: the keys work as usual.

The first two need one more permission. macOS asks whether the app may control your Mac, because only then can it take over keys.
OnlyMusic registers for system keys such as volume and brightness only. It can't see what you type.

## Troubleshooting

The Help page in the app lists fixes by problem. If you're still stuck, click Copy Diagnostics and paste it into a new [issue](../../issues).
It contains device names, app names and recent activity. Bluetooth addresses are masked, and there is no audio in it.

## How it works

Since macOS 14.2, Apple offers a public interface (Core Audio process taps) that lets one app receive another app's sound, with your permission.
OnlyMusic takes the sound of your music apps, silences it at its usual output, and sends it to the speaker. The sound only passes through memory.

If the app crashes or is force quit, macOS undoes all of this by itself and music returns to the default output.

## Build it yourself

```bash
Scripts/make-app.sh
open dist/OnlyMusic.app
```

- `swift test` runs the unit tests. The decision logic in `Sources/SpeakerLogic` doesn't depend on macOS, so it can be tested on Linux too.
- `Scripts/translations.py check` finds missing translations. To add a language, copy `Resources/en.lproj`, rename it to the language code, and translate the right-hand side.
- `Scripts/e2e.py` plays two sounds on a real Mac and records the speaker side to check for leaks.
  It edits the system permission database, so run it only on the disposable machines of GitHub Actions.

## Credits

The engine that receives and redirects sound comes from [AudioSplit](https://github.com/Ramch16/AudioSplit) (MIT). See `Sources/AudioSplitEngine/README.md` for the changes.

OnlyMusic is released under the MIT License.

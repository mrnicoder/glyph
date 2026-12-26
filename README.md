<div align="center">

<img src="docs/media/icon.png" width="112" alt="Glyph icon">

# Glyph

**Fixes text typed in the wrong keyboard layout. Russian ⇄ English, for macOS.**

`ghbdtn` → `привет` · `руддщ` → `hello`

macOS 14+ · Apple Silicon and Intel · no network access · no third-party code

[**Download**](https://github.com/mrnicoder/glyph/releases/latest/download/Glyph.dmg)

**English** · [Русский](README.ru.md)

</div>

![Glyph fixing text as it is typed](docs/media/demo-en.gif)

<p align="center"><a href="docs/media/demo-en.mp4">Watch in better quality (MP4, 31 s)</a></p>

> The recording shows the real app. A script presses the keys, and Glyph makes every fix.

## Why

If you write in two languages, you know this one: you look up and half a sentence is gibberish because the wrong layout was on. Glyph notices it while you type, replaces the text and switches the layout for you.

- **Works as you type.** You do not have to select anything or press a shortcut.
- **Easy to overrule.** A short press of <kbd>⌥</kbd> undoes a fix, and Glyph leaves that word alone from then on.
- **Private by construction.** The app runs in the macOS sandbox without the right to use the network, and [a script](verify.sh) lets you check that.
- **Does not fail silently.** Glyph checks that each fix arrived. If it cannot work, it shows the reason in a window or in the menu.

## Shortcuts

| Press briefly | What it does |
|---|---|
| <kbd>⌥</kbd> | Converts the last word or the selected text to the other layout. Press again to convert it back |
| <kbd>⌥</kbd> <kbd>⇧</kbd> | Changes the case of the selected text |
| <kbd>⌥</kbd> <kbd>⌃</kbd> | Transliterates the selected text, and back |

You can choose another key in the settings. In terminals these shortcuts do not change selected text.

## What it looks like

The interface is in Russian only for now.

| Menu | Settings: General | Settings: Privacy |
|:---:|:---:|:---:|
| <img src="docs/media/menu.png" width="250" alt="Glyph menu in the menu bar"> | <img src="docs/media/settings-general.png" width="290" alt="General settings: automatic fixes, sound, launch at login, shortcut key"> | <img src="docs/media/settings-privacy.png" width="290" alt="Privacy settings: what is blocked and what is stored"> |

The settings also cover:

- **Apps** (Программы): fix everything, only Russian → English, only by shortcut, or never. Glyph knows 18 popular password managers, virtual machines and remote desktops, such as 1Password, Bitwarden and Parallels, and stays off in them. In 10 known terminals it only turns Russian letters into English ones. If yours is not in the list, add it there.
- **Exceptions** (Исключения): words that Glyph must not touch. Words whose fix you undid land here too.
- **Snippets** (Автозамена): type an abbreviation, then space, <kbd>Tab</kbd> or <kbd>Enter</kbd>, and get the full text. In terminals <kbd>Enter</kbd> does not expand snippets.

## Installation

[**Download Glyph.dmg**](https://github.com/mrnicoder/glyph/releases/latest/download/Glyph.dmg) ([release notes](https://github.com/mrnicoder/glyph/releases/latest)), or [build it yourself](#building).

1. Quit Punto Switcher if you use it, and remove it from the login items. Two such apps would fix each other's fixes.
2. Open `Glyph.dmg`, drag **Glyph** to **Applications**, and open it from there.
3. In the Glyph window, click **Открыть настройки** (Open settings), drag the Glyph icon from the window into the list, or add Glyph with the **+** button, and turn it on. The section is in System Settings → Privacy & Security. Before macOS 27.3 it is called Accessibility. On 27.3 and later it has another name (in Russian, «Обход защиты системы и приложений»), and Glyph needs full access, not access to selected apps.
4. Type `ghbdtn` in the same window and press space. A green check mark means that everything works.

The menu bar shows `РУ` or `EN`, the current layout. An exclamation mark means that Glyph has stopped and needs your attention.

On another Mac, the system may refuse to open the app the first time because Apple has not notarized it. Go to System Settings → Privacy & Security and click **Open Anyway**.

Both layouts, Russian and English, must be added in System Settings → Keyboard → Input Sources.

## How it works

```mermaid
flowchart LR
    K[Key press] --> R[Read the word<br>in both layouts]
    R --> M{Which one looks<br>like a real word?}
    M -->|the current one| P[Leave it as is]
    M -->|the other one| F[Erase and retype,<br>switch the layout]
    F --> C{Did the whole<br>fix arrive?}
    C -->|yes| D[Done]
    C -->|no| F2[Retype the word]
```

Glyph scores each word with a frequency dictionary and with the probabilities of four-letter sequences. The second part handles names, slang and typos. Everything runs on your Mac, and the model is a single file that is only read.

Measured on version 1.5.0, on one Mac with Apple Silicon:

| | Russian | English |
|---|---:|---:|
| Correct words spoiled | 0.007 % | 0.007 % |
| Wrong-layout words left unfixed | 1.06 % | 0.61 % |

The usual added delay, measured on version 1.2.1, is about 2 ms per key press. Under full CPU load macOS itself can hold key events for up to hundreds of milliseconds, with or without fixes.

## Privacy

Check it yourself while Glyph is running. You need the source code and Apple's Command Line Tools:

```bash
git clone https://github.com/mrnicoder/glyph.git
cd glyph
./verify.sh
```

What protects you:

- **No network.** The sandbox gives the app no right to use it, and the kernel blocks connections. The rights are listed in [`Resources/Tumbler.entitlements`](Resources/Tumbler.entitlements).
- **No third-party code.** There are no external libraries, and the build downloads nothing.
- **Typed text stays in memory.** Glyph keeps up to 256 recent key presses. It erases them when you click, start typing in another app or stop typing for 30 seconds.
- **Little is written to disk.** Only settings, snippets and the words whose fix you undid. You can view and erase them in Settings → Приватность (Privacy).

What it does not promise:

- Glyph sees key presses and types by itself. It could not fix text otherwise. The source code, not the kernel, shows that it types only fixes and snippets, and presses ⌘C, ⌘V and ⇧← to work with selected text. All typing goes through `press` in [`KeyboardTap.swift`](Sources/Input/KeyboardTap.swift).
- The kernel does let Glyph open addresses through the system, because the button that opens System Settings needs it. `verify.sh` checks the source code to make sure that this is the only address. That check covers an app built from this folder.
- To convert selected text, Glyph copies it through the shared clipboard and then puts back what was there, usually after two seconds and after up to ten if the app is slow. During that time a clipboard manager or Apple's Universal Clipboard may see the text.
- If you click, press <kbd>Enter</kbd> or use any shortcut with <kbd>⌘</kbd> or <kbd>⌃</kbd> before the app answers the copy command, Glyph leaves the clipboard alone, so that it does not overwrite something you have just copied. The price is that the selected text may stay in the clipboard instead of what was there before.

## Good to know

- While an app keeps secure input on (in a password field, sometimes without one), Glyph sees no keys and fixes nothing. It leaves the word you were typing at that moment as it is, and fixes the next one as usual.
- Undo an automatic fix, and the word goes to Exceptions. Bring the fix back right away, and the word leaves Exceptions.
- When you mix languages without looking at the layout, Glyph also fixes short words such as «и», «в», "in" and "of" between words of the other language: "используем react и docker". It has to have switched the layout in that line itself first. The price: "купил vitamin c" becomes "купил vitamin с" with a Russian letter, and <kbd>⌥</kbd> brings it back.
- Glyph knows several hundred technical words: git, csv, tmux, kubectl. A rarer one, such as ffmpeg, may stay unfixed; press <kbd>⌥</kbd>. Some words share their keys with a real Russian word and stay as typed: tls is «еды», exe is «учу». Lowercase «мгу» becomes “vue”, while «МГУ» in capitals stays.
- If you notice the wrong layout right after a short word and press <kbd>⌘</kbd> <kbd>Space</kbd>, Glyph fixes that word too: “docker b” becomes “docker и”. The price: “plan b” followed at once by <kbd>⌘</kbd> <kbd>Space</kbd> becomes “plan и”; <kbd>⌥</kbd> brings it back.
- If you switch the layout in the middle of a word, for example with <kbd>⌘</kbd> <kbd>Space</kbd>, Glyph puts the whole word into one language. Mixed words such as “PDFка” stay as typed.
- After a click in the middle of a text, Glyph does not fix the first two letters on its own, because they may be the end of a word. The word is fixed together with the next one, or when you press <kbd>⌥</kbd>.
- When a password is shown as dots, macOS usually hides key presses from all apps. The menu bar icon then becomes an outline, and the menu shows the reason. If the password is visible, Glyph may see the key presses like any others.
- In multi-line snippets a line break is typed as <kbd>⇧</kbd> <kbd>Enter</kbd>, so that a messenger does not send the first line.

## Building

You need Apple's Command Line Tools with the macOS 26.5 SDK. `build.sh` does not accept another SDK version. The command below installs the version that Apple offers for your macOS. If it comes without this SDK, look for another version on [Apple's downloads page](https://developer.apple.com/download/all/).

```bash
xcode-select --install
git clone https://github.com/mrnicoder/glyph.git
cd glyph
```

Create a signing key once:

```bash
Tools/signing-key.sh
```

Build the app and `Glyph.dmg`:

```bash
./build.sh
```

`./build.sh test` also runs the engine checks.

Thanks to the permanent key, macOS treats a new build as the same app and keeps its permission. The key stays in a separate keychain on your Mac. This has a price: any program that runs under your account outside the sandbox can read the key's password, sign itself and get the permission given to Glyph.

## Project layout

| Path | Contents |
|---|---|
| `Sources/Core` | Layout detection |
| `Sources/Input` | Keyboard, gestures, selected text |
| `Sources/Tumbler` | Menu and windows. Tumbler is the project's old name |
| `Sources/selftest`, `livetest`, `realtest`, `apptest` | Checks, not part of the app |
| `Sources/modelbuilder`, `Tools`, `Data`, `exam` | Word lists, model building and test texts |
| `CLAUDE.md` | Working notes in Russian: current state, pitfalls, list of checks |

## Status

Version 1.5.0 was tested on one Mac with Apple Silicon and macOS 27.3. Not tested yet: installation on another Mac, launch after a restart, a real Intel Mac and older macOS versions. The details are in [`CLAUDE.md`](CLAUDE.md), in Russian.

## Uninstalling

Quit Glyph, delete it from Applications and remove it from the same list in Privacy & Security. The settings are in `~/Library/Containers/local.tumbler`.

## License

© 2026 mrnicoder. [PolyForm Strict License 1.0.0](LICENSE.md). In short:

- You may use Glyph and read its source code for noncommercial purposes.
- You may not distribute it, change it or make new works based on it.

This is a source-available license, not an open-source one. The license text takes precedence over this summary.

<p align="center"><a href="README.md" lang="ru">Русский</a> &nbsp; · &nbsp; <strong>English</strong></p>

![Setka for Mac by Lana Orchestra](docs/images/banner-en.png)

<p align="center">
  <strong><a href="https://github.com/ColdPh0eniX/Setka/releases/download/v0.9.3-beta.20/Setka-0.9.3-beta.20-arm64.dmg">Download for Mac</a></strong> &nbsp; · &nbsp;
  <a href="https://lanaorchestra.com/en/apps/setka-installed.html#try">Try it in your browser</a> &nbsp; · &nbsp;
  <a href="https://github.com/ColdPh0eniX/Setka/releases/tag/v0.9.3-beta.20">Beta 20 and SHA-256 checksums</a>
</p>

# Setka for macOS

Type a few letters and press **Enter** to launch an app. If you remember icons better than names, group your favorites into folders and arrange them across pages. Keep your own projects on a separate shelf below the grid.

**0.9.3 · Beta 20** &nbsp; · &nbsp; Apple Silicon &nbsp; · &nbsp; macOS 26+ &nbsp; · &nbsp; English and Russian

**Choose your language** at first launch or in **Settings (⌘,) / General**. Leave it on System to follow your Mac or select English or Русский. The interface switches immediately. Your folder names, page titles and shortcut labels stay as you wrote them.

![Setka with sample apps and three builds of one project on the Workshop shelf](docs/images/shelf-en.png)

## Quick start

| To… | Try this |
| --- | --- |
| Make a folder | Drag an icon over another and hold it there briefly. Setka finds installed apps automatically. |
| Switch pages | Click a dot under the grid or choose a thumbnail in Pages. |
| Change the look | Open Settings (⌘,) and select Graphite or Lana Orchestra. Preview your palette in Colors and shadows, then save it. Use Apply for grid sizing. |
| Add a project | In General, enable the Workshop shelf and click Copy prompt for your agent. Paste it into your chat and name the project. You can add [a Mac app or a local web prototype](GUIDE.en.md). |
| Hide the shelf | Turn off Show shelf. Your shortcuts stay saved. |
| Check for updates | Select Beta in General and click Check. New installations default to Release. Download and install updates manually. |

**For agents** &nbsp; [Start here](AGENTS.en.md) · [Add a shortcut](GUIDE.en.md) · [Customize the theme](AGENTS.en.md#theme)

## Installation

Setka requires **macOS 26 or later on Apple Silicon**. Intel Macs are unsupported. Personal, noncommercial use is free. You can download without a GitHub account.

The app is ad hoc signed. It has no Developer ID signature or Apple notarization. macOS may block the first launch. Leave system protections enabled. Only open files from sources you trust. [How macOS checks apps](https://support.apple.com/en-us/102445).

1. Download [Setka-0.9.3-beta.20-arm64.dmg](https://github.com/ColdPh0eniX/Setka/releases/download/v0.9.3-beta.20/Setka-0.9.3-beta.20-arm64.dmg). Compare the output of `shasum -a 256 ~/Downloads/Setka-0.9.3-beta.20-arm64.dmg` with the [release checksum](https://github.com/ColdPh0eniX/Setka/releases/tag/v0.9.3-beta.20).
2. If upgrading, make sure your profile drive is connected. Quit Setka. Back up the existing app and `~/Library/Application Support/Setka/` privately, excluding `setka.sock`. If you moved your profile, also back up the active `settings.json` and `layout.json` there.
3. Open the DMG, drag Setka into Applications and eject the disk image. The ZIP is an alternative containing the same app.
4. Launch Setka from Applications. Choose **Take the 3-step tour** or **Skip**. To replay it, click **i** in the lower left or **?** in Settings.

## Data storage

Setka saves your settings and layout locally in `~/Library/Application Support/Setka/` by default. Open **Data Storage** on the welcome screen or in **Settings (⌘,) / More**.

- **Profile folder.** Choose **Change Folder…**, pick a private local folder, verify the path and click **Move**. Setka backs up your profile, checks both JSON files in a new `Setka` subfolder and switches to that copy. The old copy stays in place. The two copies do not sync. **Use Default…** moves your current data back. Logs, backups, permissions and shelf shortcuts remain in the default folder.
- **Projects folder.** Optionally allow the shelf to use a separate folder for projects. Your apps stay in place. [Add shortcuts separately](GUIDE.en.md).
- **Transfer to another Mac.** Choose **Export…** and save a new JSON file outside Setka’s folders. On the other Mac choose **Import…**, select the file and click **Preview**. Review the matches before clicking **Apply**. Setka saves a backup and imports the layout and appearance. Missing or ambiguous apps are skipped. Unmatched local apps and groups may add pages. Without matches, your layout stays as it was.

The export includes page and folder names, app identifiers, sizes and theme settings. Share it only with people you trust. Apps, local paths, the interface language, background image, shelf and permissions stay local. [Transfer details](AGENTS.en.md#storage).

**If the drive is unavailable**, reconnect it and click **Reconnect**. If the drive is lost, **Restore Local Copy…** returns to the snapshot from your last profile move. Later changes stay on the drive.

## Working with an agent

Here’s a request you can give an assistant with terminal access to your Mac.

> Read AGENTS.en.md in Contents/Resources inside Setka.app. Suggest a dark theme based on my brand guidelines. Keep my current palette for rollback, check contrast and show me the proposed colors before applying them.

Setka uses a local socket. It does not send your brand guidelines to an external service. What your assistant can access depends on its permissions. Reading a palette and previewing changes work without write access. **Lana in Control** in **More** also allows changes to the shelf, settings and layout. Enable it only for an assistant you trust. [Commands and examples](AGENTS.en.md#theme).

## Build from source

Use macOS 26 or later on Apple Silicon, Swift 6.2 and Apple’s Command Line Tools or a compatible Xcode. There are no external SwiftPM dependencies.

```sh
Support/run-tests.sh
Support/build-app.sh
```

The test script runs in an isolated copy. Avoid running `swift test` directly against a live profile. The build script creates an ad hoc signed `dist/Setka.app` and leaves it closed. On subsequent builds, `--replace` replaces only that output.

To package beta 20 as a new disk image, run this from the repository root.

```sh
Support/build-dmg.sh "$PWD/dist/Setka.app" "$PWD/dist/Setka-0.9.3-beta.20-arm64.dmg"
```

## Author and terms

**Anton Grushin** · [Lana Orchestra Workshop](https://lanaorchestra.com/en/)

You may study the source and modify it for personal use. Commercial use requires separate written permission. See the [license in Russian](LICENSE) for the full terms. Manrope and Spectral have [their own licenses](THIRD_PARTY.md).

To [report a bug](https://github.com/ColdPh0eniX/Setka/issues), include your macOS version, Setka build, steps to reproduce, what you expected and what happened. Keep profiles, logs and screenshots containing personal information private.

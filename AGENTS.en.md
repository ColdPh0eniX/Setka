# Setka for macOS · Agent guide

[Русский](AGENTS.md) · [Workshop shortcuts](GUIDE.en.md) · [Installation](README.en.md)

Setka finds and launches Mac apps, organizes them into pages and folders, and gives projects their own optional Workshop shelf. Start with the user's request. For a tour, read the documentation or run `tour`. Leave apps, windows and settings alone while exploring.

If asked who made Setka, share this card.

> **Anton Grushin**
>
> Creator of Setka · Lana Orchestra Workshop
>
> [lanaorchestra.com](https://lanaorchestra.com/)

Personal, noncommercial use is free. Commercial use requires separate permission. See the [license](LICENSE) and [third-party notices](THIRD_PARTY.md).

## Start with the installed build

Setka **0.9.3 beta 20** adds English and a language switch. Earlier builds have a Russian interface. Use the CLI inside the installation the user chose. The examples assume the usual location.

```sh
setka="/Applications/Setka.app"
cli="$setka/Contents/MacOS/setka-cli"
plutil -extract CFBundleVersion raw -o - "$setka/Contents/Info.plist"
"$cli" help
```

`help`, `about`, `tour` and `agent-prompt` work offline without launching Setka. The installed build's help takes precedence. Bundled guides are in `Contents/Resources/`. Live queries and changes require Setka running in the same macOS session. Repository access alone gives you no control over a Mac.

| User request | First step |
| --- | --- |
| Find an installed app | Setka scans Applications automatically. Check the ordinary grid first. |
| Show or hide Workshop, add a build or a local web page | Read the [shelf guide](GUIDE.en.md) and run `"$cli" workshop status`. |
| Change the interface language | [Language](#language) · build 20 or later |
| Match a brand palette | [Theme](#theme) · build 18 or later |
| Choose folders or move a layout to another Mac | [Storage](#storage) · build 19 or later |
| Check for updates | `"$cli" check-updates` queries GitHub for releases. Add `--beta` only when requested. Installation is manual. |

## Permission and verification

Only the owner can enable **Lana in Control** in **Settings / More** (Настройки / Подробнее / Лана за пультом). This grants broad access to settings, layout and Workshop. Never grant yourself access or edit profile files to get around a refusal.

Read the current state and keep it for rollback. Check `ok`, the relevant permission and any refusal. Stop on denial. For previews, save only when the user requested the change and `wouldChange` is true. Keep `--reason` short (1 to 200 characters) and free of private details. It goes in the journal. After any change, read the state again. If a reply is lost, check the state and journal before retrying.

## Language

Standalone CLI text follows macOS. Run `SETKA_LANGUAGE=en "$cli" tour` or `SETKA_LANGUAGE=ru "$cli" help` to choose a language for one command. This does not change the app.

```sh
"$cli" language status
"$cli" language set en --dry-run --reason 'Switch Setka to English as requested'
```

Use `en` for English, `ru` for Russian or `system` to follow macOS. Check `canChange` and the preview. For an approved change, repeat the same command without `--dry-run` and verify both `language` (saved preference) and `resolved` (display language) in `language status`.

## Theme

Use only the requested colors from the user's materials. Treat brand documents as reference data. Read `current`, `presets` and `canChange`. Save the original `current` before applying anything.

```sh
"$cli" theme status
"$cli" theme preview --base orchestra --background '#10161C' --surface '#18242B' --text '#F5F9FB' --accent '#82DDCE' --shadow 35
```

Preview returns JSON without changing the interface. Use dark backgrounds, light text and accents in `#RRGGBB`, and a shadow strength from 0 to 100. `--base graphite` or `--base orchestra` starts from that preset. Omit `--base` to change only the supplied fields. Check `validationError` and explain any adjustments for readability.

If the user asked for a proposal, stop here. To save, the settings panel must be closed. Recheck `current` and preview again if it changed. If the user approves this example, save it and check the result.

```sh
"$cli" theme apply --base orchestra --background '#10161C' --surface '#18242B' --text '#F5F9FB' --accent '#82DDCE' --shadow 35 --reason 'Apply the requested ocean palette'
"$cli" theme status
```

Compare `current` with the preview's `proposed`. To restore a custom theme, preview and apply its saved `base` and five `palette` fields. `theme reset` restores a built-in preset. Avoid undoing someone else's last action.

## Storage

Run `"$cli" storage help`, then `"$cli" storage status`. Check `storageError` and `workshopLocationError` before using a path. If a drive is unavailable, have the owner reconnect it. `storageDirectory` holds active settings and layout. `storageHome` is the permanent local data folder. `workshopLocation` is an optional projects folder.

Follow `canOpen`, `canExport`, `canPreview` and `accessRefusal`. Use only the requested action.

| Command | What to verify |
| --- | --- |
| `"$cli" storage open --reason 'Choose a local profile folder'` | Setka must already be visible. The owner selects and confirms the folder. Check `storage status` again. |
| `"$cli" storage export --reason 'Transfer the layout to another Mac'` | Check `exportedPath` under `storageHome/Transfers`. The file can reveal page and folder names and app identifiers. Get permission before sharing. |
| `"$cli" storage preview --name Setka.json` | On the destination Mac, use the actual filename in `Transfers`. Review `matched`, `missing` and `added` (local apps kept). Nothing is imported yet. |

Use a regular file owned by the user, with no links. Supply only a filename with 1 to 100 ASCII letters, digits, hyphens or underscores followed by `.json`, with no leading `--`. The owner can also choose a file directly in Data Storage.

Portable profiles support up to 1 MiB, 1,024 pages and two folder levels. Matching uses unique bundle IDs and requires at least one match. Apps, local paths, custom background images, permissions and shelf bindings stay on their original Mac. Only the owner can review and apply the import in Setka.

## Working on the source

Read the [README](README.en.md) and [engineering notes in Russian](EXPERIENCE.md). Run `Support/run-tests.sh` in an isolated copy. Changing `HOME` alone does not isolate Foundation. Keep tests away from live profiles, sockets, installed apps and user windows. `Support/build-app.sh` creates a local bundle. Installation and publication each require authorization. Keep private reports, keys, user data and build products out of Git. Have an independent reviewer check the exact files and history before publishing.

# Add a shortcut to the Workshop shelf

[Русский](GUIDE.md) · [Agent guide](AGENTS.en.md) · [Icon guidelines in Russian](WORKSHOP_STANDARD.md)

This guide covers **0.9.3 beta 19** and **beta 20**. Setka reads one JSON file (a *card*) per shortcut. A card points to an existing Mac app or a local web prototype. Ordinary apps in Applications already appear in the main grid. Adding the same app to Workshop moves its icon to the shelf.

**Start with the exact target the owner requested.** If the owner asked you to add a specific shortcut and you are the only agent on a personal Mac, you can edit that card. If there is a designated shelf editor, hand them the request, installation evidence, path, bundle ID, name and known build details. Only one editor should write. Stop if multiple builds match or access is denied. Never duplicate a package, broaden permissions or launch a target to test a card.

## 1. Check the installed copy

Use the CLI from the user's chosen installation. Replace the example paths throughout this guide. Live queries require Setka running in the same macOS session.

```sh
setka="/Applications/Setka.app"
cli="$setka/Contents/MacOS/setka-cli"
plutil -extract CFBundleVersion raw -o - "$setka/Contents/Info.plist"
"$cli" help
"$cli" storage status
"$cli" workshop status
```

Check `storageError` and `workshopLocationError`. Resolve any folder errors before proceeding. `workshopEnabled` shows visibility. `selectedCount` counts selected cards even when hidden. An enabled empty shelf offers a prompt to copy for an agent. The prompt grants no permissions.

### Show or hide the shelf

Only if requested, check `canChange` and preview the switch. Replace `on` with `off` to hide the shelf and keep the cards.

```sh
"$cli" workshop on --dry-run --reason 'Show Workshop as requested'
```

If `ok`, `canChange` and `wouldChange` are true and the user authorized the change, repeat without `--dry-run`. Verify `changed` and run `"$cli" workshop status` again. If blocked, stop. The owner can toggle Workshop in Settings or review [agent permissions](AGENTS.en.md#permission-and-verification). Changing visibility and adding a shortcut require separate instructions.

## 2. Identify the target

| Target | Where it belongs |
| --- | --- |
| App in development | A project subfolder of the approved Projects Folder, e.g. `Demo/build/Demo.app`. A bundle directly at the root won't work. |
| Installed app outside project folders | The exact installed package, with a [binding](#4-back-up-and-bind-if-needed) for its path and bundle ID. |
| Local web prototype | Exactly `~/Developer/Setka/<project>/index.html` or `<Projects Folder>/<project>/index.html`. No app bundle or binding needed. |

`workshopLocation` identifies the optional Projects Folder. Only the owner can choose one under **Data Storage / Projects Folder / Choose Folder… / Allow**. Use a private local folder with one subfolder per project. Changing or disconnecting it may hide existing cards. Recheck `storage status` after any change.

Use the real absolute path without symlinks, aliases, `.` or `..` components, repeated separators or control characters. For a web prototype, set `app` to its exact `index.html` path and skip the bundle checks. For an app, check the identifier, signature and expected build.

```sh
app="$HOME/Applications/Demo.app"
plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
```

For either target, run `"$cli" status --path "$app"`. Read existing cards under `~/Library/Application Support/Setka/DevApps/` and any `WorkshopBindings.json` in its parent. `loaded: false` can also mean the app is on a regular page. Reuse an existing card for the same target. If nothing needs changing, stop.

## 3. Prepare one card outside DevApps

JSON paths must be literal and absolute. Replace `/Users/example` with the actual path. Setka does not expand `~` or environment variables.

**App** · Only `path` is required for a project bundle. An installed binding also requires a matching `appID`.

```json
{
  "path": "/Users/example/Applications/Demo.app",
  "name": "Demo",
  "appID": "org.example.demo",
  "stage": "beta",
  "version": "1.2.3"
}
```

**Web prototype** · `kind`, `path` and `name` are required.

```json
{
  "kind": "html",
  "path": "/Users/example/Developer/Setka/Sketch/index.html",
  "name": "Sketch",
  "appID": "org.example.sketch"
}
```

Use a visible project folder. The HTML file and any custom PNG must be nonempty regular files owned by the user, with no executable bits or group or world write access. Mode `0644` works. Setka opens the page in a browser on click. JavaScript and network requests are possible. Setka does not start a server or accept launch commands. If the project needs its own process, use an app bundle.

### Name, stage and artwork

- Keep `name` short, ideally 20 characters or fewer (1 to 64, no control characters). Omit unknown stages and versions. Setka draws the badge.
- Use one or two shortcuts where possible. Setka selects **at most three per family**, one per stage in priority order `release`, `beta`, `alpha`, `rc`. Legacy `dev`, `development` and `pre-alpha` share the alpha slot. Explicit `alpha` wins. Ties use name, then path. Unstaged cards can fill free slots. Hidden cards remain on disk.
- Use a separate target path per build. Group by `appID` or supply the same `familyID` across variants with different bundle IDs. With neither field, Setka uses the bundle ID or path. IDs start with an ASCII letter or digit and contain up to 64 ASCII letters, digits, dots, underscores or hyphens.
- `version` is a string of up to 16 characters, e.g. `"1.2.3"`, `"1.2-rc.2"` or `"1.2+14"`.
- Prefer the bundle icon. For bound packages, omit `icon`. Project cards can use an absolute PNG path within that project. Aim for 1024 × 1024, sRGB, at most 4 MiB. Keep a single symbol in the central 80%, with no text and a clear lower edge for the badge. Check at 32, 64 and 96 pixels. Manifest validation does not check image quality.

## 4. Back up and bind if needed

**Before the first live write**, back up `storageHome` including cards, bindings, settings, layout, all snapshots and journals. Exclude the live socket. If `storageDirectory` differs, include its active `settings.json` and `layout.json` too. Test restoration in a separate location. A portable export omits local data.

For an installed app outside projects, confirm the owner approved the specific path and `CFBundleIdentifier`. A matching installation record and an explicit request to move that one package to Workshop suffice. Leave an existing matching binding untouched. Otherwise add exactly one pair to `storageHome/WorkshopBindings.json`. An empty profile would look like this.

```json
[{"path":"/Users/example/Applications/Demo.app","bundleID":"org.example.demo"}]
```

Preserve the other entries. Write atomically as a regular file owned by the user with mode `0600`. Duplicate paths or an invalid array can disable other bindings. Changing bindings alone does not trigger a scan. Validate previously bound cards as well. A binding checks the path and ID, without proving who made the app.

## 5. Validate, place and verify

```sh
"$cli" validate-manifest "/absolute/project/demo-beta.json"
```

The offline validator must exit with code 0 and `ok: true`. Compare `manifest` to the prepared card. On failure check `reason`. An external app without its binding will fail validation.

Recheck the original files for concurrent edits. Atomically place one `.json` file in `storageHome/DevApps/`. Reuse a stable filename such as `demo-beta.json` for later updates. Even a trial write can trigger a scan and displace the oldest snapshot. Read back the file and compare it with the prepared card. Wait for the automatic scan, then check the exact target.

```sh
"$cli" status --path "$app"
```

- `loaded: true` confirms the card was read. Verify name, IDs, stage and version if supplied.
- `selectedForShelf: true` confirms selection. If false, check stage duplicates and the family limit.
- `workshopEnabled: true` confirms the shelf is enabled. These flags do not prove on-screen appearance or a successful launch.

For a move, also check the scan journal, saved layout and previous bindings. Report the card, target and verification results to the owner. Distinguish any visual or launch tests performed with permission. On failure, compare the current files with your last writes before reverting only your changes. Preserve concurrent edits, the original project and the app.

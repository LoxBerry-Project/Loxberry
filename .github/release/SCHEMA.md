# Release notes schema

Every LoxBerry release has notes in the same shape. They are written in
English, for LoxBerry users (not for developers).

## Who writes what

- **You (or Claude Code, see [PROMPT.md](PROMPT.md))** write only the block
  for the new version into `.github/release/notes/<version>.md`.
- **The workflow "Release vorbereiten"** builds the full release text around it:
  the backup warning on top, the pre-release hint (only for a pre-release),
  all blocks of the previous release below, and "Known Issues" and
  "Migration Notes" at the end, both taken from the previous release.
- **Known Issues and Migration Notes** are edited by hand in the release
  draft on GitHub. The next release takes them over from there. Edit them
  after the last run of "Release vorbereiten": running it again for the same
  version replaces the draft, and changes made in it are gone.

Do not put the warning, the pre-release hint, older versions, Known Issues or
Migration Notes into the notes file.

## The notes file

```markdown
## 🆕 What's New in <version> (<Kind> Release)

<One paragraph: what this release is about, in two or three sentences.
End with: "It also contains all changes of <previous version> and the
releases before, listed further below.">

### <Area>

- **<Short title>**: <what was wrong or missing, and what is different now> (#<issue or PR>)
- ...

### <Next area>

- ...
```

Rules:

- **First line** exactly `## 🆕 What's New in <version> (<Kind> Release)`.
  `<Kind>` is `Bugfix` when the last number of the version is not 0
  (`4.0.1.8`); for the first version of a new series the owner says which.
  The workflow refuses a file with any other first line.
- **Areas** (`###`), most important for users first. Use these names:
  Security, Updates, PHP, Apache, Web server settings, MQTT Gateway V2,
  MQTT Gateway V1, MQTT Finder, System Time, Plugin System, Remote Connect,
  Web Terminal, Healthcheck, Network & Boot, Backup, Logging, Notifications,
  UI (LoxBerry Design System), Libraries.
  Add a new name only if none of them fits.
- **One bullet per change** a user can notice: bold short title, colon, then
  the effect. Describe what users see and what changed for them, not how the
  code works. Name settings and pages as they appear in the WebUI
  (e.g. *System → Services*).
- **References**: issue or PR numbers in brackets at the end, `(#1617)`.
  Several: `(#1617, #1627)`.
- **Leave out** changes users cannot notice: tests, CI, refactorings,
  comments, typos in code.
- If the release needs an update script (`sbin/loxberryupdate/update_v<version>.pl`),
  say in a bullet what it does on the LoxBerry.

## Example

```markdown
## 🆕 What's New in 4.0.1.7 (Bugfix Release)

This bugfix release repairs the PHP version on LoxBerrys where an update switched the command line to PHP 8.4, and keeps broken package sources of plugins from failing the LoxBerry update. It also contains all changes of 4.0.1.6 and the releases before, listed further below.

### PHP

- **Command line PHP switched to 8.4**: the PHP metapackages depend on the newest PHP at packages.sury.org. Upgrading them installed PHP 8.4, and the command line PHP switched to it - plugins running PHP scripts (e.g. Miniserver Backup) failed. Apache was not affected.
- **Repair**: the update sets the command line PHP back to the version Apache runs (7.4 if Apache runs none).

### Updates

- **Broken package sources of plugins no longer fail the update**: LoxBerry Update now counts an error only if a source LoxBerry needs is broken; a broken source of anybody else is logged as a warning (#1617).
```

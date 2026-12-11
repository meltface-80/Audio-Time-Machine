# Claude Instructions for Audio Time-Machine for LMS

Audio Time-Machine is a Lyrion Music Server (LMS) plugin that plays your library by date: **On This Day** (music
released on today's month and day in past years), **Time-Travel Drift** (a date that moves forward as you listen) and
**Historical Charts & Radio** (era stations from your library, Wikipedia's number ones for a date, and chart CSVs you
add). Its screens are Lyrion's own menus, styled by the Material skin: an app in My Apps, items that can be pinned to
Home, and a settings page under Settings > Plugins. The two specifications it was built from are
`Lyrion_AudioTimeMachine_Plugin_Spec.pdf` and `_v2.pdf` (the owner has them); where this repository differs from them,
the owner chose it (see CHANGELOG.md).

If something is unclear, ask the owner. Do not decide on your own. Do not presume to know best.

---

## 1. Branches: a branch per step, merged to `main`

* **`main`** is what releases are cut from. Nothing is committed to it directly.
* Each step, bug or feature is a branch of its own, cut from the latest `main`, named for what it does
  (e.g. `03-resolver`).
* It goes into `main` by a pull request you open and merge yourself once the tests are green: **Squash and merge**,
  one cohesive commit per step.
* Commit messages and PR descriptions say *what* and *why*, without chatter.

## 2. Versions, tags and releases: by a release PR, when the owner says

* **The owner decides when the version changes.** Never bump a version on your own; if you think a new version is
  due, ask.
* **A release is a merge of its own.** It is cut when there is a working version, by a release PR merged to `main`:
  it sets the version in `AudioTimeMachine/install.xml` and `Plugin.pm` and renames `## Unreleased` in `CHANGELOG.md`
  to `## vX.Y.Z` (the first is `v0.0.1`). On that merge the Release workflow tests the commit (`prove -lr t`, and
  the plugin in a real Lyrion 9.0, 9.1 and 9.2), tags it `vX.Y.Z`, builds `AudioTimeMachine.zip` and publishes the
  release with the zip. Nothing is tagged or published unless every test is green.
* **Nothing else tags.** Any other merge leaves the version as it is (already tagged, or with no section of its own),
  so the Release workflow releases nothing. No other workflow, hook or script creates a tag or release.
* Any workflow that releases filters its tags:
  ```yaml
  on:
    push:
      tags:
        - 'v*.*.*'
  ```
* The version is the same everywhere it is shown: `AudioTimeMachine/install.xml`, `AudioTimeMachine/Plugin.pm`
  (`VERSION`), `repo.xml` (version, zip url and its `sha`), `CHANGELOG.md`'s heading.
* `repo.xml` lives at the root of `main`; Lyrion installs from its raw GitHub address. After a release, `repo.xml` is
  updated to that release's zip and checksum on a branch of its own, merged to `main`.

## 3. Changelog

* What each merged change does goes in `CHANGELOG.md` under `## Unreleased`; a release renames it to the version.

## 4. Lyrion's one thread

* LMS runs every plugin on one thread that also feeds the players. Nothing here may block it: no `sleep`, no blocking
  HTTP (only `Slim::Networking::SimpleAsyncHTTP`), long loops cut into timers.
* Heavy work (reading the library and the files' tags, MusicBrainz, Wikipedia, choosing tracks, speaking bumpers) is
  done by helper programs in `AudioTimeMachine/bin/`, started with Lyrion's own perl through `HelperManager.pm`
  (Proc::Background, a job file in, a JSON file out written to a temporary file and renamed). Lyrion's thread only
  starts them and reads their answer. Helpers open Lyrion's `library.db` read-only.
* A timer that does real work first checks `Plugins::AudioTimeMachine::Nested::later` (it may fire inside Lyrion's
  own work).
* Every player's state is its own (`PlayerState.pm`): a new start bumps its `epoch_id` and an answer for an older
  epoch is dropped; `is_resolving` stops a second helper for the same player; the plugin's own playlist changes never
  set off its own playlist hooks.
* Other plugins (Material) are never changed; every call into them is guarded (enabled, the function exists, failures
  caught).

## 5. Quality gates

* **`prove -lr t` is green before every push**; CI runs it on every push and pull request.
* **The real-Lyrion test is green before every merge and every release.** `xt/real-lyrion.t` installs the plugin's zip
  into a real Lyrion, scans a library of tagged FLAC files, connects a squeezelite player and plays every feature as
  Material does. CI runs it on Lyrion 9.0, 9.1 and 9.2 (`.github/workflows/real-lyrion.yml`) on every push and pull
  request, and the Release workflow runs it again before it tags. It needs a Lyrion checkout (`LYRION_SRC`) and skips
  without one, so a change to what Lyrion plays or shows is checked there, and gets a check of its own in it.
* **A test proves something:** break the code once and watch the test fail before trusting it.
* A test is never skipped, disabled or loosened to get green; find the cause.
* Every module stays under 400 lines; a module that would grow past it is split first.
* Each module opens with a comment saying what it is.
* Mark nothing as done or fixed that has not been checked.

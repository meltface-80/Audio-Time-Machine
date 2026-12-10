# Changelog

## Unreleased

- The plugin's skeleton: Lyrion finds it as Audio Time-Machine (Lyrion 9 or later), with its icon in My Apps; tests run with `prove -lr t`, and on every push and pull request.
- How it is released: merging a release PR that sets a new version to `main` makes the Release workflow tag it, test it, build AudioTimeMachine.zip and publish the release; the README says how to install it.
- Released under the MIT licence; the licence is in the repository and in AudioTimeMachine.zip.

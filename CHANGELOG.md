# Changelog

## Unreleased

- The plugin's skeleton: Lyrion finds it as Audio Time-Machine (Lyrion 9 or later), with its icon in My Apps; tests run with `prove -lr t`, and on every push and pull request.
- How it is released: merging a release PR that sets a new version to `main` makes the Release workflow tag it, test it, build AudioTimeMachine.zip and publish the release; the README says how to install it.
- Released under the MIT licence; the licence is in the repository and in AudioTimeMachine.zip.
- The date index (timemachine_index.db, in Lyrion's cache folder), built by a helper program off Lyrion's thread from Lyrion's library, opened read-only. Each track's release date comes from its file's own tags (FLAC/Ogg ORIGINALDATE and DATE, MP3 TDOR and TDRC, including ID3v2.3's TORY/TYER/TDAT, MP4 ©day), the original release before a reissue's; an album's tracks share its day; tracks with no date of their own keep Lyrion's year. A file is read again only when it changed. Optionally, MusicBrainz is asked (at most once a second, by the album's release id when the files carry one, else by artist and title) for albums still without a day, and every answer is kept so nothing is asked twice. No dataset is bundled.

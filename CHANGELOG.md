# Changelog

## Unreleased

- The plugin's skeleton: Lyrion finds it as Audio Time-Machine (Lyrion 9 or later), with its icon in My Apps; tests run with `prove -lr t`, and on every push and pull request.
- How it is released: merging a release PR that sets a new version to `main` makes the Release workflow tag it, test it, build AudioTimeMachine.zip and publish the release; the README says how to install it.
- Released under the MIT licence; the licence is in the repository and in AudioTimeMachine.zip.
- The date index (timemachine_index.db, in Lyrion's cache folder), built by a helper program off Lyrion's thread from Lyrion's library, opened read-only. Each track's release date comes from its file's own tags (FLAC/Ogg ORIGINALDATE and DATE, MP3 TDOR and TDRC, including ID3v2.3's TORY/TYER/TDAT, MP4 ©day), the original release before a reissue's; an album's tracks share its day; tracks with no date of their own keep Lyrion's year. A file is read again only when it changed. Optionally, MusicBrainz is asked (at most once a second, by the album's release id when the files carry one, else by artist and title) for albums still without a day, and every answer is kept so nothing is asked twice. No dataset is bundled.
- Choosing what plays, by a helper program off Lyrion's thread, from the date index:
  - On This Day: tracks or whole albums released on a month and day in past years, shuffled or oldest first, with genres left out as set.
  - Time-Travel Drift: tracks from around a date, the window widened from days to the month and then the year when the library has nothing nearer, never a track already played.
  - Era stations from the library: 60s pirate radio (1964–67), 70s radio, 80s FM, 90s and 00s radio.
  - Charts: a week's chart from CSV files you put in a folder (date, region, position, artist, title), played as a countdown; otherwise Wikipedia's UK or US number ones up to the date, read from its lists of number ones (CC BY-SA) and kept in Lyrion's cache folder (a past decade's list is fetched once; this decade's once a week). Each chart song is found in the library by artist and title, allowing for "The", credits shared with others, "Part II" written as "Part 2" and small differences in spelling, never a song with other numbers in its title; of several copies, the one released nearest the chart's year.
  - Bumpers between years ("December 10, 1973"), spoken by espeak-ng, espeak or piper if the server has one (evened out with SoX when it is there), kept so the same words are spoken once.

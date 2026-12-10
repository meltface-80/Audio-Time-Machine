# Changelog

## Unreleased

- repo.xml, for installing from Lyrion's Manage Plugins: points at v0.0.1's AudioTimeMachine.zip and its sha1.

## v0.0.1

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
- The helper programs are started from Lyrion with its own perl and watched without holding its thread: their answer is read when they end. A program that takes too long, or stops making progress, is stopped and the reason logged. Starting a job again under the same name stops the old one. The programs write nothing to Lyrion's log, and the plugin's files go in an AudioTimeMachine folder of Lyrion's cache.
- Each player keeps its own state: a new start drops any answer still coming for the last one, only one helper chooses for a player at a time, the plugin's own playlist changes are not mistaken for yours, a track is not chosen twice in one start, and more tracks are asked for when three or fewer are left. Drift's clock moves only while the player plays (a week, a month or a year of dates for each hour played).
- Playing: a start loads what the resolver chose. Library tracks are queued by id in order, a spoken bumper as its own file (FLAC titled with its words when SoX is there), and a bumper with no voice is shown on the player's screen as the next track starts. Replacing the playlist yourself ends the mode. Drift adds the next few tracks, for the date it has reached, when three or fewer are left.
- Commands, for Lyrion's CLI and JSON-RPC: `audiotimemachine otd_play [date:] [unit:]`, `drift_play [start_date:] [rate:week|month|year]`, `start [date:] [region:UK|US]` (a chart), `random [decade:]`, `station station:pirate_60s|radio_70s|fm_80s|radio_90s|radio_00s`, `stop`, `status` and `reindex`.
- The date index is built a minute after Lyrion starts when there is none or Lyrion has scanned since, ten seconds after each scan, and on `reindex`.
- My Apps > Audio Time-Machine:
  - On This Day and Time-Travel Drift each open with a play item, Pin to Home and their quick settings (tracks or albums, the genres left out, the year span, bumpers; Drift's start date, speed, source and genres).
  - Historical Radio & Charts: the five era stations, UK and US number ones on this day, a random day of a decade, the chart for a typed date, and the chart region.
  - Library Date Index: how many tracks have a release day, and building it again.
- One-tap shortcuts (`timemachine://otd`, `drift`, `station/…`, `chart/…`, `random/…`) play their mode when played, so they can be favourites and pinned to Material's Home. Pin to Home (`audiotimemachine otd_pin` / `drift_pin`) adds On This Day or Drift to your Favourites and to the Home menu of SqueezePlay controllers, and is kept across restarts.
- A settings page (Settings > Plugins > Audio Time-Machine) for all of these, plus MusicBrainz, Wikipedia (credited, with its CC BY-SA licence), the folder of your chart files, the speech program, and building the date index again.
- Era sound (experimental, off unless chosen, not yet heard on a real server): tracks played through Lyrion's own SoX as 1960s AM radio, 1980s FM radio or worn vinyl, for everything or for the era stations only (60s and 70s as AM, 80s and 90s as FM). Files SoX can't read (such as AAC) play as they are.

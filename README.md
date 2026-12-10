<div align="center">

<img width="600" alt="MusicD" src="docs/musicd.jpeg" />

**Audio Time-Machine for Lyrion** · a MusicD project

</div>

A Lyrion Music Server plugin that plays your library by date. It has three ways to play:

- **On This Day:** music released on today's month and day in past years.
- **Time-Travel Drift:** a date that moves forward as you listen.
- **Historical Radio & Charts:** era stations, and the UK or US number ones for a day.

Everything it plays comes from your own library.

## Install

1. In Lyrion, open **Settings > Manage Plugins**. Under *Additional Repositories*, add:

   ```
   https://raw.githubusercontent.com/meltface-80/Audio-Time-Machine/main/repo.xml
   ```

2. Apply, find **Audio Time-Machine** in the list, tick it, apply again, and restart Lyrion when it asks.

You need Lyrion 9 or later, and a library whose files carry release dates. A minute after Lyrion starts, the plugin
builds its date index. It builds it again after each library scan.

## Where it is

- **My Apps > Audio Time-Machine** has these items:
  - **On This Day** and **Time-Travel Drift**. Each has a play item, *Pin to Home*, and its quick settings.
  - **Historical Radio & Charts**. It holds:
    - the five era stations (60s pirate radio, 70s radio, 80s FM, 90s and 2000s radio);
    - UK and US number ones on this day;
    - a random day of a decade;
    - the chart for a date you type.
  - **Library Date Index**. It shows how many tracks have a release day and can build the index again.
- **Pin to Home** adds the mode to your Favourites, so you can put it on Material's Home. It also adds the mode to the
  Home menu of SqueezePlay controllers.
- **Settings > Plugins > Audio Time-Machine** holds every setting.

On This Day plays tracks or whole albums, shuffled or oldest first. You can leave genres out. Drift starts from a date
you choose and moves a week, a month or a year of dates for each hour played. The clock only runs while the player is
playing. When three or fewer tracks are left, Drift adds more. Replacing the playlist yourself ends the mode.

## How dates are found

The plugin reads each track's release date from its file's tags. When a tag gives an original release date, that date
is used, so a reissue counts by when the music first came out. Tracks without a day keep the year Lyrion already has.
For albums that still have no day, MusicBrainz is asked at most once a second. You can turn this off. Then the
Music & Artist Information plugin is asked, when it is installed (also MusicBrainz, so only when that is on), and for an
album added to the library from Qobuz, TIDAL, Deezer or Spotify, that service, which keeps a day Lyrion doesn't.

## Charts

- **Wikipedia's lists of UK and US number-one singles** are read when first needed and kept in Lyrion's cache folder.
  They are used under [CC BY-SA](https://creativecommons.org/licenses/by-sa/4.0/) and credited on the settings page.
- **Your own chart files** can be put in a folder you set. Each file is a CSV with the columns `date,region,position,artist,title`.
  It has a header line first, one row per song for each week, and dates written as `YYYY-MM-DD`. When a file covers
  a date, that week's whole chart is played as a countdown.

Each chart song is matched to your library by artist and title. A song you don't have is found on a streaming
service when one is signed in on the server (below); otherwise it is skipped.

## Streaming services

Qobuz, TIDAL, Deezer and Spotify (Spotty) can play what your library hasn't, through their own Lyrion plugins. The
services are asked in the order set on the settings page (Qobuz, TIDAL, Deezer, Spotify unless you change it) until one
has it. *From streaming services: Off* turns it off.

- **Charts:** a chart's songs you don't own are played from them, in the chart's order.
- **On This Day, Drift and the era stations:** albums you don't have are mixed in, the share set (50% unless you
  change it; more when your library has too little for the date). The plugin keeps a catalog of them with their
  release days: your artists' albums and those of artists like the ones you have most of (from ListenBrainz), from
  Music & Artist Information when it is installed and from MusicBrainz, built off Lyrion's thread a little each hour.
  One track of each is played, or the whole album when On This Day plays full albums. Either kind can be turned off
  on the settings page or in the Radio & Charts menu.

## Bumpers

Between years, a short bumper such as "December 10, 1973" is played. To speak it, the server needs espeak-ng, espeak, or
piper with a voice model. SoX is used to even out the voice when it is installed. Without a speech program, the words
are shown on the player's screen instead.

## Era sound (experimental)

Tracks can be played through Lyrion's own SoX as 1960s AM radio, 1980s FM radio or worn vinyl. You can apply this to
everything, or only to the era stations, each in its own era's sound. It is **off** unless you choose it. Files SoX can't read, such as AAC, play as they are.

## What it sends where

- **MusicBrainz** receives artist and album names, or an album's MusicBrainz release id, for albums whose release day
  is missing, and your artists' names, for the catalog of their albums; through Music & Artist Information too, when
  it is installed.
- **ListenBrainz** receives the MusicBrainz ids of the artists you have most of, for artists like them.
- **Wikipedia** receives requests for its lists of number ones.
- **Your streaming services** receive searches (artist and title) for songs your library hasn't, and lookups of the
  albums you added from them, through their own Lyrion plugins.

Nothing touches your music files or Lyrion's database; the plugin only reads them. The library is read, and tracks
are chosen, by helper programs off Lyrion's own thread, so playback never waits on them.

[What changed](CHANGELOG.md).

## Licence

MIT. See [LICENSE](LICENSE).

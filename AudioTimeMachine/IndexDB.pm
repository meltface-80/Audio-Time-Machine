package Plugins::AudioTimeMachine::IndexDB;

# THE PLUGIN'S OWN DATABASE, timemachine_index.db in Lyrion's cache folder (spec v2 §2.1): every audio track of the
# library with the most exact release date known for it, its genres, and what MusicBrainz said about each album (asked
# once, kept). Only the helper programs open it: tm_db_indexer.pl writes a new one beside it and renames it over the
# old (so a reader never sees half of one), tm_resolver.pl reads it. Lyrion's own thread never does.
#   connect($path, $readonly)   a DBI handle (busy_timeout 5000 ms; read-only opens with mode=ro)
#   create($dbh)                the tables and indexes, in an empty database
#   uri($path)                  a path as an SQLite file: URI

use strict;
use warnings;

our $VERSION_SCHEMA = 1;

our @SCHEMA = (
	q{CREATE TABLE IF NOT EXISTS indexed_tracks (
		track_id      INTEGER PRIMARY KEY,   -- Lyrion's tracks.id
		album_id      INTEGER NOT NULL,      -- Lyrion's albums.id (0 when the track has none)
		url           TEXT NOT NULL,
		norm_artist   TEXT NOT NULL,
		norm_album    TEXT NOT NULL,
		norm_title    TEXT NOT NULL,
		release_year  INTEGER,               -- e.g. 1973
		release_month INTEGER,               -- 1..12, NULL when unknown
		release_day   INTEGER,               -- 1..31, NULL when unknown
		date_source   TEXT,                  -- 'tag' | 'album' | 'musicbrainz' | 'library' (Lyrion's year only)
		secs          REAL,
		bitrate       INTEGER,
		lossless      INTEGER DEFAULT 0,
		tracknum      INTEGER,
		disc          INTEGER,
		file_ts       INTEGER,               -- the file's time as Lyrion scanned it: its tags are read again when it changes
		tag_year      INTEGER,               -- the date the file's tags gave, kept to skip reading them again
		tag_month     INTEGER,
		tag_day       INTEGER
	)},
	q{CREATE TABLE IF NOT EXISTS track_genres (
		track_id   INTEGER NOT NULL,
		genre_name TEXT NOT NULL,            -- lowercase, for the genre exclusion
		PRIMARY KEY (track_id, genre_name)
	)},
	q{CREATE TABLE IF NOT EXISTS mb_cache (
		album_key  TEXT PRIMARY KEY,         -- "mbid:<release id>" or "<norm_artist>\t<norm_album>"
		date       TEXT NOT NULL,            -- YYYY-MM-DD, YYYY-MM, YYYY, or '' when MusicBrainz had no match
		looked_at  INTEGER NOT NULL
	)},
	q{CREATE TABLE IF NOT EXISTS album_info (
		album_id   INTEGER PRIMARY KEY,      -- Lyrion's albums.id
		mbid       TEXT,                     -- its MusicBrainz release id, when the files carry one
		artist     TEXT,                     -- what MusicBrainz is asked with
		title      TEXT,
		extid      TEXT                      -- the service it was added from, e.g. qobuz:album:123 (Lyrion 9's albums.extid)
	)},
	q{CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)},
	q{CREATE INDEX IF NOT EXISTS idx_otd_lookup ON indexed_tracks (release_month, release_day, release_year)},
	q{CREATE INDEX IF NOT EXISTS idx_drift_lookup ON indexed_tracks (release_year, release_month, release_day)},
	q{CREATE INDEX IF NOT EXISTS idx_norm_match ON indexed_tracks (norm_artist, norm_title)},
	q{CREATE INDEX IF NOT EXISTS idx_album_group ON indexed_tracks (album_id, release_month, release_day)},
	q{CREATE INDEX IF NOT EXISTS idx_genre_name ON track_genres (genre_name)},
	q{CREATE INDEX IF NOT EXISTS idx_title ON indexed_tracks (norm_title)},
);

sub uri {
	my $p = shift;
	$p =~ s{\\}{/}g;
	$p =~ s/([%?#])/sprintf('%%%02X', ord $1)/ge;
	return $p =~ m{^[A-Za-z]:/} ? "file:///$p" : "file:$p";
}

sub connect {
	my ($path, $readonly) = @_;
	require DBI;
	my $dsn = 'dbi:SQLite:uri=' . uri($path) . ($readonly ? '?mode=ro' : '');
	my $dbh = DBI->connect($dsn, '', '', { RaiseError => 1, PrintError => 0, AutoCommit => 1, sqlite_unicode => 0 })
		or die "$path didn't open\n";
	$dbh->sqlite_busy_timeout(5000);
	$dbh->do('PRAGMA query_only = 1') if $readonly;
	return $dbh;
}

sub create {
	my $dbh = shift;
	$dbh->do($_) for @SCHEMA;
	$dbh->do('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', undef, 'schema', $VERSION_SCHEMA);
}

1;

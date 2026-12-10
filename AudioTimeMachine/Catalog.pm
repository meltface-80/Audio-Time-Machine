package Plugins::AudioTimeMachine::Catalog;

# MUSIC THE LIBRARY HASN'T, WITH ITS RELEASE DATES: catalog.db in the plugin's cache folder, for a mode to play from a
# streaming service. It holds the studio albums of the library's artists and of artists ListenBrainz finds similar
# to the library's most-held ones, each with MusicBrainz's first release date. Runs only in the helper program
# tm_catalog.pl, off Lyrion's thread; the resolver only reads it. Built a little at a time: an artist's albums are
# asked for once and again after FRESH; each run goes on until its time is up.
#   connect($path, $readonly)
#   libraryArtists($lmsDbh)      the library's artists, most-held first: [{ name, norm, mbid, tracks }]
#   sync($dbh, \@artists)        the library's artists are the catalog's own; those gone from it, and their albums, go
#   toAsk($dbh, %o)              artists whose albums are to be asked for (own first, then similar): [{ norm, name, mbid }];
#                                o: own, similar (0 leaves them out), max, now
#   saveAlbums($dbh, $norm, \@albums, $via, $mbid)   an artist's albums ([{ title, date, mbid }]) in place of what was kept
#   importMai($dbh, \%mai)       what the Music & Artist Information plugin found ({ norm => { at, albums } }), saved
#   similar($dbh, $lb, $mb, %o)  similar artists of the SEEDS most-held own artists (their ids found first), PER_SEED each,
#                                asked again after SIMILAR_FRESH; how many seeds were asked about
#   albumsFor($dbh, $mb, %o)     the albums of the artists toAsk lists, from MusicBrainz, until [until]: { asked, done }

use strict;
use warnings;
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::IndexBuild ();
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::Normalizer;

use constant FRESH         => 90 * 86400;
use constant SIMILAR_FRESH => 30 * 86400;
use constant SEEDS         => 25;
use constant PER_SEED      => 5;

our @SCHEMA = (
	q{CREATE TABLE IF NOT EXISTS artists (
		norm       TEXT PRIMARY KEY,         -- the artist's normalized name
		name       TEXT NOT NULL,
		mbid       TEXT,                     -- its MusicBrainz id, once known ('' when MusicBrainz has none)
		source     TEXT NOT NULL,            -- 'own' (in the library) or 'similar'
		rank       INTEGER,                  -- own: 1 the most-held; similar: its seed's rank
		seed       TEXT,                     -- similar: the own artist's norm it is like
		score      REAL,
		looked_at  INTEGER,                  -- when its albums were last asked for
		via        TEXT                      -- 'musicbrainz' or 'mai'
	)},
	q{CREATE TABLE IF NOT EXISTS albums (
		artist_norm TEXT NOT NULL,
		norm_title  TEXT NOT NULL,
		title       TEXT NOT NULL,
		mbid        TEXT,
		date        TEXT NOT NULL,           -- YYYY-MM-DD, YYYY-MM or YYYY
		year        INTEGER NOT NULL,
		month       INTEGER,
		day         INTEGER,
		PRIMARY KEY (artist_norm, norm_title)
	)},
	q{CREATE TABLE IF NOT EXISTS seeds (mbid TEXT PRIMARY KEY, looked_at INTEGER NOT NULL)},
	q{CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT)},
	q{CREATE INDEX IF NOT EXISTS idx_cat_day ON albums (month, day, year)},
	q{CREATE INDEX IF NOT EXISTS idx_cat_year ON albums (year, month, day)},
);

sub connect {
	my ($path, $ro) = @_;
	my $dbh = Plugins::AudioTimeMachine::IndexDB::connect($path, $ro);
	unless ($ro) { $dbh->do($_) for @SCHEMA }
	return $dbh;
}

sub _mbid { my $m = shift // ''; my ($id) = $m =~ /([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})/i; $id ? lc $id : undef }

sub libraryArtists {
	my $lms = shift;
	# Lyrion's roles: ARTIST 1, ALBUMARTIST 5
	my $rows = $lms->selectall_arrayref(q{SELECT c.name, c.musicbrainz_id, COUNT(DISTINCT ct.track) AS n FROM contributors c
		JOIN contributor_track ct ON ct.contributor = c.id AND ct.role IN (1, 5) JOIN tracks t ON t.id = ct.track AND t.audio = 1
		AND } . $Plugins::AudioTimeMachine::IndexBuild::NOT_OURS . q{ GROUP BY c.id ORDER BY n DESC, c.name});
	my (@out, %seen);
	for my $r (@$rows) {
		my ($name, $mbid, $n) = @$r;
		utf8::decode($name) unless utf8::is_utf8($name);
		my $norm = Plugins::AudioTimeMachine::Normalizer::artist($name);
		next if !length $norm || $norm eq 'various artists' || $seen{$norm}++;
		push @out, { name => $name, norm => $norm, mbid => _mbid($mbid), tracks => $n };
	}
	return \@out;
}

sub sync {
	my ($dbh, $artists) = @_;
	my %own = map { ($_->{norm} => 1) } @$artists;
	$dbh->begin_work;
	my $up = $dbh->prepare(q{INSERT INTO artists (norm, name, mbid, source, rank) VALUES (?, ?, ?, 'own', ?)
		ON CONFLICT(norm) DO UPDATE SET name = excluded.name, source = 'own', seed = NULL, rank = excluded.rank,
		mbid = COALESCE(excluded.mbid, artists.mbid)});
	my $rank = 0;
	$up->execute($_->{norm}, $_->{name}, $_->{mbid}, ++$rank) for @$artists;
	for my $gone (@{ $dbh->selectcol_arrayref(q{SELECT norm FROM artists WHERE source = 'own'}) }) {
		next if $own{$gone};
		$dbh->do('DELETE FROM albums WHERE artist_norm = ?', undef, $gone);
		$dbh->do('DELETE FROM artists WHERE norm = ?', undef, $gone);
	}
	$dbh->commit;
}

sub toAsk {
	my ($dbh, %o) = @_;
	my $now = $o{now} // time();
	my @src = grep { $o{$_} // 1 } qw(own similar);
	return [] unless @src;
	my $rows = $dbh->selectall_arrayref(sprintf(q{SELECT norm, name, mbid FROM artists WHERE source IN (%s)
		AND (looked_at IS NULL OR looked_at < ?) ORDER BY source = 'similar', rank, score DESC LIMIT ?}, join(',', map { "'$_'" } @src)),
		undef, $now - FRESH, $o{max} || 1000);
	return [ map { { norm => $_->[0], name => $_->[1], mbid => $_->[2] } } @$rows ];
}

sub saveAlbums {
	my ($dbh, $norm, $albums, $via, $mbid) = @_;
	$dbh->begin_work;
	$dbh->do('DELETE FROM albums WHERE artist_norm = ?', undef, $norm);
	my $ins = $dbh->prepare(q{INSERT OR REPLACE INTO albums (artist_norm, norm_title, title, mbid, date, year, month, day) VALUES (?, ?, ?, ?, ?, ?, ?, ?)});
	my %earliest;   # of several of the same name, the first
	for my $a (@{ $albums || [] }) {
		my ($y, $m, $d) = Plugins::AudioTimeMachine::Dates::parse($a->{date} // '');
		my $nt = Plugins::AudioTimeMachine::Normalizer::title($a->{title} // '');
		next unless $y && length $nt;
		next if $earliest{$nt} && $earliest{$nt} le $a->{date};
		$earliest{$nt} = $a->{date};
		$ins->execute($norm, $nt, $a->{title}, $a->{mbid}, $a->{date}, $y, $m, $d);
	}
	$dbh->do('UPDATE artists SET looked_at = ?, via = ?, mbid = COALESCE(?, mbid) WHERE norm = ?', undef, time(), $via, $mbid, $norm);
	$dbh->commit;
}

sub importMai {
	my ($dbh, $mai) = @_;
	return 0 unless ref $mai eq 'HASH';
	my $n = 0;
	for my $norm (keys %$mai) {
		my $m = $mai->{$norm};
		next unless ref $m eq 'HASH' && ref $m->{albums} eq 'ARRAY' && @{ $m->{albums} };
		my ($at) = $dbh->selectrow_array('SELECT looked_at FROM artists WHERE norm = ?', undef, $norm);
		next if !defined $at && !$dbh->selectrow_array('SELECT 1 FROM artists WHERE norm = ?', undef, $norm);
		next if $at && $at >= ($m->{at} // 0);
		saveAlbums($dbh, $norm, $m->{albums}, 'mai');
		$n++;
	}
	return $n;
}

sub similar {
	my ($dbh, $lb, $mb, %o) = @_;
	my $now = $o{now} // time();
	my $seeds = $dbh->selectall_arrayref(q{SELECT norm, name, mbid, rank FROM artists WHERE source = 'own' ORDER BY rank LIMIT ?}, undef, SEEDS);
	my %byId;
	for my $s (@$seeds) {
		my ($norm, $name, $mbid, $rank) = @$s;
		if (!defined $mbid) {   # its id, found once ('' when MusicBrainz has none)
			last if $o{until} && time() >= $o{until};
			$mbid = $mb->artist($name);
			next unless defined $mbid;
			$dbh->do('UPDATE artists SET mbid = ? WHERE norm = ?', undef, $mbid, $norm);
		}
		next unless length $mbid;
		my ($at) = $dbh->selectrow_array('SELECT looked_at FROM seeds WHERE mbid = ?', undef, $mbid);
		$byId{$mbid} = [$norm, $rank] unless $at && $at > $now - SIMILAR_FRESH;
	}
	return 0 unless %byId;
	my $sim = $lb->similar([ sort keys %byId ]) or return 0;
	my $own = { map { ($_ => 1) } @{ $dbh->selectcol_arrayref(q{SELECT norm FROM artists WHERE source = 'own'}) } };
	$dbh->begin_work;
	my $ins = $dbh->prepare(q{INSERT INTO artists (norm, name, mbid, source, rank, seed, score) VALUES (?, ?, ?, 'similar', ?, ?, ?)
		ON CONFLICT(norm) DO NOTHING});
	for my $seed (keys %$sim) {
		my ($snorm, $rank) = @{ $byId{$seed} || next };
		my $n = 0;
		for my $r (@{ $sim->{$seed} }) {
			my $norm = Plugins::AudioTimeMachine::Normalizer::artist($r->{name});
			next if !length $norm || $own->{$norm};
			$ins->execute($norm, $r->{name}, $r->{mbid}, $rank, $snorm, $r->{score});
			last if ++$n >= PER_SEED;
		}
		$dbh->do('INSERT OR REPLACE INTO seeds (mbid, looked_at) VALUES (?, ?)', undef, $seed, $now);
	}
	$dbh->commit;
	return scalar keys %$sim;
}

sub albumsFor {
	my ($dbh, $mb, %o) = @_;
	my %r = (asked => 0, done => 0);
	for my $a (@{ toAsk($dbh, %o) }) {
		last if $o{until} && time() >= $o{until};
		my $mbid = $a->{mbid};
		if (!defined $mbid) {
			$mbid = $mb->artist($a->{name});
			$r{asked}++;
			next unless defined $mbid;
			$dbh->do('UPDATE artists SET mbid = ? WHERE norm = ?', undef, $mbid, $a->{norm});
		}
		my $albums = length $mbid ? $mb->albums($mbid) : [];
		$r{asked}++ if length $mbid;
		next unless $albums;   # not answered: asked again next run
		saveAlbums($dbh, $a->{norm}, $albums, 'musicbrainz', $mbid);
		$r{done}++;
		$o{progress}->(\%r) if $o{progress};
	}
	return \%r;
}

1;

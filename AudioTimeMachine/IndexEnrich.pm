package Plugins::AudioTimeMachine::IndexEnrich;

# MORE EXACT DATES FOR THE INDEX, after IndexBuild (spec v2 §2, tiers 2 and 3). Runs only in tm_db_indexer.pl.
#   shareAlbum($dbh)          an album's tracks are released on one day: where some of its tracks' tags give the day and
#                             others give only the year (the same year) or nothing, those others take the album's day
#                             (date_source 'album')
#   carryCache($dbh, $old)    what MusicBrainz said at earlier builds, from the old index into the new one
#   pending($dbh)             albums that still have no day: [{ album_id, key, mbid, artist, title, year }]
#   applyCached($dbh)         each pending album whose answer is already kept takes it; how many did
#   lookup($dbh, $mb, %opt)   asks MusicBrainz about pending albums not asked before, at most [max] of them and until
#                             [until] (epoch seconds); keeps every answer (no match too, so it is never asked again) and
#                             applies the dates; { asked, found }
# An album takes a MusicBrainz date only when it is more exact than what it has; its year becomes MusicBrainz's when that
# is earlier (the first release, where the library has a reissue).

use strict;
use warnings;
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::Normalizer;

sub shareAlbum {
	my $dbh = shift;
	my $days = $dbh->selectall_arrayref(q{SELECT album_id, release_year, release_month, release_day, COUNT(*) AS n
		FROM indexed_tracks WHERE album_id > 0 AND release_day IS NOT NULL AND date_source = 'tag'
		GROUP BY album_id, release_year, release_month, release_day ORDER BY album_id, n DESC});
	my %best;
	$best{ $_->[0] } //= $_ for @$days;   # the day most of its tracks give
	my $up = $dbh->prepare(q{UPDATE indexed_tracks SET release_year = ?, release_month = ?, release_day = ?, date_source = 'album'
		WHERE album_id = ? AND release_day IS NULL AND (release_year IS NULL OR release_year = ?)});
	my $n = 0;
	$dbh->begin_work;
	for my $b (values %best) { $n += $up->execute(@$b[1, 2, 3, 0, 1]) }
	$dbh->commit;
	return $n + 0;
}

sub carryCache {
	my ($dbh, $old) = @_;
	return 0 unless $old && -f $old;
	my $o = eval { Plugins::AudioTimeMachine::IndexDB::connect($old, 1) } or return 0;
	my $rows = eval { $o->selectall_arrayref('SELECT album_key, date, looked_at FROM mb_cache') } || [];
	$o->disconnect;
	my $ins = $dbh->prepare('INSERT OR IGNORE INTO mb_cache (album_key, date, looked_at) VALUES (?, ?, ?)');
	$dbh->begin_work;
	$ins->execute(@$_) for @$rows;
	$dbh->commit;
	return scalar @$rows;
}

sub pending {
	my $dbh = shift;
	my $rows = $dbh->selectall_arrayref(q{SELECT t.album_id, MIN(t.release_year), i.mbid, i.artist, i.title
		FROM indexed_tracks t JOIN album_info i ON i.album_id = t.album_id
		WHERE t.album_id > 0 GROUP BY t.album_id HAVING MAX(t.release_day) IS NULL ORDER BY t.album_id});
	my @p;
	for my $r (@$rows) {
		my ($id, $year, $mbid, $artist, $title) = @$r;
		my ($na, $nt) = (Plugins::AudioTimeMachine::Normalizer::artist($artist), Plugins::AudioTimeMachine::Normalizer::title($title));
		my $key = $mbid && $mbid =~ /^[0-9a-f-]{36}$/i ? 'mbid:' . lc $mbid : (length $na && length $nt ? "$na\t$nt" : next);
		push @p, { album_id => $id, key => $key, mbid => $mbid, artist => $artist, title => $title, year => $year };
	}
	return \@p;
}

# The album takes [date] where it is more exact than what it has: 1 when it did.
sub _apply {
	my ($dbh, $album, $date) = @_;
	my ($y, $m, $d) = Plugins::AudioTimeMachine::Dates::parse($date);
	return 0 unless $y && defined $m;
	my $n = $dbh->do(q{UPDATE indexed_tracks SET release_year = ?, release_month = ?, release_day = ?, date_source = 'musicbrainz'
		WHERE album_id = ? AND release_day IS NULL AND (release_month IS NULL OR ? IS NOT NULL)
		AND (release_year IS NULL OR release_year >= ?)}, undef, $y, $m, $d, $album->{album_id}, $d, $y);
	return $n > 0 ? 1 : 0;
}

sub applyCached {
	my $dbh = shift;
	my $get = $dbh->prepare('SELECT date FROM mb_cache WHERE album_key = ?');
	my $n = 0;
	$dbh->begin_work;
	for my $a (@{ pending($dbh) }) {
		my ($date) = $dbh->selectrow_array($get, undef, $a->{key});
		$n += _apply($dbh, $a, $date) if defined $date && length $date;
	}
	$dbh->commit;
	return $n;
}

sub lookup {
	my ($dbh, $mb, %o) = @_;
	my %r = (asked => 0, found => 0);
	my $seen = $dbh->prepare('SELECT 1 FROM mb_cache WHERE album_key = ?');
	my $keep = $dbh->prepare('INSERT OR REPLACE INTO mb_cache (album_key, date, looked_at) VALUES (?, ?, ?)');
	for my $a (@{ pending($dbh) }) {
		last if defined $o{max} && $r{asked} >= $o{max};
		last if $o{until} && time() >= $o{until};
		next if $dbh->selectrow_array($seen, undef, $a->{key});
		my $date = $a->{key} =~ /^mbid:/ ? $mb->byRelease($a->{mbid}) : $mb->search($a->{artist}, $a->{title}, $a->{year});
		$r{asked}++;
		next unless defined $date;   # not asked (no network): asked again next time
		$dbh->begin_work;
		$keep->execute($a->{key}, $date, time());
		$r{found} += _apply($dbh, $a, $date) if length $date;
		$dbh->commit;
		$o{progress}->(\%r) if $o{progress};
	}
	return \%r;
}

1;

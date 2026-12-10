package Plugins::AudioTimeMachine::IndexBuild;

# BUILDS timemachine_index.db FROM LYRION'S LIBRARY (spec v2 §2, tier 1). Runs only in the helper program
# tm_db_indexer.pl, off Lyrion's thread. Reads Lyrion's library.db read-only: every audio track with its album, artist,
# genres and Lyrion's year; reads each local file's own tags (Audio::Scan, which every Lyrion has) for its whole release
# date; writes the new index to a temporary file. A file whose time is the same as at the last build is not read again:
# its tag date comes from the old index.
#   build(lms => $libraryDb, old => $oldIndex, out => $tmpPath, progress => \&cb)
#        { tracks, tagged, exact } — tracks indexed, files whose tags were read now, tracks with an exact day

use strict;
use warnings;
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::Normalizer;

# Not the library: what Lyrion keeps of what this plugin played that isn't music of the library, its spoken bumpers (files
# in its cache folder) and its own timemachine:// URLs. (Lyrion makes a track of any file or URL a player played.)
our $NOT_OURS = q{t.url NOT LIKE 'timemachine:%' AND t.url NOT LIKE '%/AudioTimeMachine/bumpers/%'};

# Lyrion's roles: ARTIST 1, ALBUMARTIST 5, TRACKARTIST 6 (Slim::Schema::Contributor).
our $TRACKS_SQL = q{
	SELECT t.id, t.album, t.url, t.title, t.tracknum, t.disc, t.secs, t.bitrate, t.lossless, t.year, t.timestamp,
	       a.title, a.year,
	       COALESCE(
	         (SELECT c.name FROM contributors c WHERE c.id = t.primary_artist),
	         (SELECT c.name FROM contributor_track ct JOIN contributors c ON c.id = ct.contributor
	           WHERE ct.track = t.id AND ct.role IN (1, 6) ORDER BY ct.role LIMIT 1),
	         (SELECT c.name FROM contributors c WHERE c.id = a.contributor)) AS artist
	FROM tracks t LEFT JOIN albums a ON a.id = t.album
	WHERE t.audio = 1 AND t.id > ? AND } . $NOT_OURS . q{ ORDER BY t.id LIMIT 2000
};

# The path of a file: URL (file:///music/a%20b.flac -> /music/a b.flac; file:///C:/x -> C:/x), undef for any other URL.
sub pathOf {
	my $url = shift // return undef;
	return undef unless $url =~ m{^file://(?:localhost)?(/.*)$}i;
	my $p = $1;
	$p =~ s/%([0-9A-Fa-f]{2})/chr(hex $1)/ge;
	$p =~ s{^/([A-Za-z]:/)}{$1};
	return $p;
}

# The date a file's tags give: { year, month, day } or undef.
my $SCAN;
sub tagDate {
	my $path = shift;
	return undef unless defined $path && -f $path;
	$SCAN //= eval { require Audio::Scan; 1 } ? 1 : 0;
	return undef unless $SCAN;
	local $ENV{AUDIO_SCAN_NO_ARTWORK} = 1;
	my $s = eval { Audio::Scan->scan_tags($path) } or return undef;
	return Plugins::AudioTimeMachine::Dates::fromTags($s->{tags});
}

sub _oldTags {
	my $old = shift;
	return {} unless $old && -f $old;
	my $dbh = eval { Plugins::AudioTimeMachine::IndexDB::connect($old, 1) } or return {};
	my %t;
	my $rows = eval { $dbh->selectall_arrayref('SELECT url, file_ts, tag_year, tag_month, tag_day FROM indexed_tracks') } || [];
	$t{ $_->[0] } = $_ for @$rows;
	$dbh->disconnect;
	return \%t;
}

sub build {
	my %a = @_;
	my $lms = Plugins::AudioTimeMachine::IndexDB::connect($a{lms}, 1);
	my $old = _oldTags($a{old});
	unlink $a{out};
	my $out = Plugins::AudioTimeMachine::IndexDB::connect($a{out});
	$out->do('PRAGMA journal_mode = DELETE');
	$out->do('PRAGMA synchronous = OFF');   # a temporary file until it is renamed
	Plugins::AudioTimeMachine::IndexDB::create($out);
	my $total = eval { $lms->selectrow_array("SELECT COUNT(*) FROM tracks t WHERE t.audio = 1 AND $NOT_OURS") } || 0;
	my $ins = $out->prepare(q{INSERT INTO indexed_tracks (track_id, album_id, url, norm_artist, norm_album, norm_title,
		release_year, release_month, release_day, date_source, secs, bitrate, lossless, tracknum, disc, file_ts,
		tag_year, tag_month, tag_day) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)});
	my %n = (tracks => 0, tagged => 0, exact => 0);
	$out->begin_work;
	my $last = 0;
	while (1) {
		my $rows = $lms->selectall_arrayref($TRACKS_SQL, undef, $last);
		last unless @$rows;
		for my $r (@$rows) {
			my ($id, $album, $url, $title, $tn, $disc, $secs, $br, $lossless, $year, $ts, $atitle, $ayear, $artist) = @$r;
			$last = $id;
			my ($ty, $tm, $td);
			my $prev = $old->{$url};
			if ($prev && defined $prev->[1] && defined $ts && $prev->[1] == $ts) { (undef, undef, $ty, $tm, $td) = @$prev }
			elsif (my $p = pathOf($url)) { my $d = tagDate($p); $n{tagged}++; ($ty, $tm, $td) = $d ? @$d{qw(year month day)} : () }
			my ($y, $m, $d, $src) = defined $ty ? ($ty, $tm, $td, 'tag') : (($year || $ayear || undef), undef, undef, 'library');
			$src = undef unless defined $y;
			$n{exact}++ if defined $d;
			$ins->execute($id, $album // 0, $url, Plugins::AudioTimeMachine::Normalizer::artist($artist),
				Plugins::AudioTimeMachine::Normalizer::title($atitle), Plugins::AudioTimeMachine::Normalizer::title($title),
				$y, $m, $d, $src, $secs, defined $br ? int($br) : undef, $lossless ? 1 : 0, $tn, $disc, $ts, $ty, $tm, $td);
			$n{tracks}++;
		}
		$a{progress}->(\%n, $total) if $a{progress};
	}
	my $ains = $out->prepare('INSERT OR REPLACE INTO album_info (album_id, mbid, artist, title, extid) VALUES (?, ?, ?, ?, ?)');
	# albums.extid: the service an album was added from (a Lyrion whose library has no such column: none)
	my $sql = q{SELECT a.id, a.musicbrainz_id, c.name, a.title, %s FROM albums a
		LEFT JOIN contributors c ON c.id = a.contributor WHERE a.compilation IS NULL OR a.compilation = 0};
	my $albums = eval { local $lms->{PrintError} = 0; $lms->selectall_arrayref(sprintf($sql, 'a.extid')) } || $lms->selectall_arrayref(sprintf($sql, 'NULL'));
	$ains->execute(@$_) for @$albums;
	my $gins = $out->prepare('INSERT OR IGNORE INTO track_genres (track_id, genre_name) VALUES (?, ?)');
	my $genres = $lms->selectall_arrayref('SELECT gt.track, g.name FROM genre_track gt JOIN genres g ON g.id = gt.genre');
	for my $g (@$genres) {
		my $name = $g->[1] // next;
		utf8::decode($name) unless utf8::is_utf8($name);
		$name = lc $name;
		$name =~ s/^\s+|\s+$//g;
		utf8::encode($name);
		$gins->execute($g->[0], $name) if length $name;
	}
	$out->commit;
	$lms->disconnect;
	$out->disconnect;
	return \%n;
}

1;

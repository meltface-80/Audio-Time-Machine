package LmsDb;

# A small Lyrion library for tests: library.db with Lyrion's own tables (t/data/lms_schema.sql, as Lyrion's schema
# leaves them) and a few albums whose files (t/data) carry release dates in their tags in the ways files do.
#   make($dir)   (path of library.db, { name => track id })
# Albums: 1 "Album One" by Alpha (Rock): a.flac ORIGINALDATE 1973-12-07 (DATE 1973-12-10) and a track with no file;
#         2 "Album Two" by Beta (Christmas): b.mp3 TDOR 1984-10-01, TDRC 1984-10-14;
#         3 "Album Three" by Gamma: c.mp3 TORY 1969, TDAT/TYER 1969-07-22 (ID3v2.3);
#         4 "Rumours (Deluxe)" by Fleetwood Mac, a 2004 reissue, no files: for MusicBrainz;
#         5 "Mbid Album" by Delta with a MusicBrainz release id, no files;
#         6 "Album Six" by Epsilon: d.m4a ©day 2001-03-05;
#         7 a streaming track (qobuz://) on "Online" by Zeta, 2010, added from Qobuz (albums.extid qobuz:album:onl1).

use strict;
use warnings;
use DBI;
use FindBin;
use File::Spec::Functions qw(catfile rel2abs);

our $DATA = rel2abs("$FindBin::Bin/data");

sub fileUrl { my $p = shift; $p =~ s{ }{%20}g; "file://$p" }

sub make {
	my $dir = shift;
	my $db = catfile($dir, 'library.db');
	unlink $db;
	my $d = DBI->connect("dbi:SQLite:dbname=$db", '', '', { RaiseError => 1, sqlite_unicode => 1 });
	open(my $fh, '<', "$DATA/lms_schema.sql") or die $!;
	my $sql = do { local $/; <$fh> };
	$sql =~ s/^--.*$//mg;
	$d->do($_) for grep { /\S/ } split /;\s*$/m, $sql;
	$d->do('INSERT INTO contributors (id, name) VALUES (?, ?)', undef, @$_)
		for [1, 'Alpha'], [2, 'Beta'], [3, 'Gamma'], [4, 'Fleetwood Mac'], [5, 'Delta'], [6, 'Epsilon'], [7, 'Zeta'];
	$d->do('INSERT INTO genres (id, name) VALUES (?, ?)', undef, @$_) for [1, 'Rock'], [2, 'Christmas'], [3, 'Pop'];
	$d->do('INSERT INTO albums (id, title, year, contributor, compilation, musicbrainz_id) VALUES (?, ?, ?, ?, 0, ?)', undef, @$_)
		for [1, 'Album One', 1973, 1, undef], [2, 'Album Two', 1984, 2, undef], [3, 'Album Three', 1969, 3, undef],
			[4, 'Rumours (Deluxe)', 2004, 4, undef], [5, 'Mbid Album', 1999, 5, '0f1e2d3c-4b5a-6978-8a9b-0c1d2e3f4a5b'],
			[6, 'Album Six', 2001, 6, undef], [7, 'Online', 2010, 7, undef];
	$d->do(q{UPDATE albums SET extid = 'qobuz:album:onl1' WHERE id = 7});
	my %id;
	my @t = (   # name, url, title, album, tracknum, year, artist, genre, secs
		['a',  fileUrl("$DATA/a.flac"),     'Song A',        1, 1, 1973, 1, 1, 200],
		['a2', fileUrl("$DATA/missing.flac"), 'Song A Two',  1, 2, 1973, 1, 1, 180],
		['b',  fileUrl("$DATA/b.mp3"),      'Song B',        2, 1, 1984, 2, 2, 210],
		['c',  fileUrl("$DATA/c.mp3"),      'Song C',        3, 1, 1969, 3, 3, 190],
		['r1', fileUrl("$DATA/none1.flac"), 'Dreams',        4, 1, 2004, 4, 1, 250],
		['r2', fileUrl("$DATA/none2.flac"), 'Go Your Own Way', 4, 2, 2004, 4, 1, 220],
		['m',  fileUrl("$DATA/none3.flac"), 'Mbid Song',     5, 1, 1999, 5, 3, 230],
		['d',  fileUrl("$DATA/d.m4a"),      'Song D',        6, 1, 2001, 6, 3, 240],
		['q',  'qobuz://track/123.flac',    'Online Song',   7, 1, 2010, 7, 3, 260],
	);
	my $n = 0;
	for my $t (@t) {
		my ($name, $url, $title, $album, $num, $year, $artist, $genre, $secs) = @$t;
		$n++;
		$d->do(q{INSERT INTO tracks (id, url, urlmd5, title, album, tracknum, disc, year, secs, bitrate, lossless, audio, remote,
			timestamp, primary_artist, content_type) VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?, 900000, 1, 1, ?, 1000, ?, 'flc')},
			undef, $n, $url, "md5-$n", $title, $album, $num, $year, $secs, $url =~ /^file/ ? 0 : 1, $artist);
		$d->do('INSERT INTO contributor_track (role, contributor, track) VALUES (1, ?, ?)', undef, $artist, $n);
		$d->do('INSERT INTO genre_track (genre, track) VALUES (?, ?)', undef, $genre, $n);
		$id{$name} = $n;
	}
	$d->disconnect;
	return ($db, \%id);
}

1;

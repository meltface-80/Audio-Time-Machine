package Index;

# A timemachine_index.db for tests, made directly (the indexer's own tests make one from a library).
#   make($path, [[track_id, album_id, artist, album, title, y, m, d, tracknum, genre...], ...])

use strict;
use warnings;
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::Normalizer;

sub make {
	my ($path, $rows) = @_;
	unlink $path;
	my $dbh = Plugins::AudioTimeMachine::IndexDB::connect($path);
	Plugins::AudioTimeMachine::IndexDB::create($dbh);
	my $ins = $dbh->prepare(q{INSERT INTO indexed_tracks (track_id, album_id, url, norm_artist, norm_album, norm_title,
		release_year, release_month, release_day, date_source, secs, bitrate, lossless, tracknum, disc)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'tag', 200, 900000, 1, ?, 1)});
	my $g = $dbh->prepare('INSERT INTO track_genres (track_id, genre_name) VALUES (?, ?)');
	for my $r (@$rows) {
		my ($id, $album, $artist, $alb, $title, $y, $m, $d, $tn, @genres) = @$r;
		$ins->execute($id, $album, "file:///music/$id.flac", Plugins::AudioTimeMachine::Normalizer::artist($artist),
			Plugins::AudioTimeMachine::Normalizer::title($alb), Plugins::AudioTimeMachine::Normalizer::title($title), $y, $m, $d, $tn);
		$g->execute($id, lc $_) for @genres;
	}
	$dbh->disconnect;
	return $path;
}

1;

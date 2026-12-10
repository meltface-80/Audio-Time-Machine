package Plugins::AudioTimeMachine::IndexDays;

# RELEASE DAYS FOUND ON LYRION'S THREAD, for albums the files and MusicBrainz left without one (albums added to the
# library from Qobuz, TIDAL, Deezer or Spotify carry only a year). Runs only in tm_db_indexer.pl: the plugin
# (DayFinder.pm) asks the Music & Artist Information plugin and the album's own service and keeps their answers in a
# file; the indexer applies them to the index and lists, for the plugin, the albums still to ask about.
#   key($album)                  what an album is known by in that file: its service id (qobuz:album:123), else
#                                "<norm_artist>\t<norm_album>"
#   apply($dbh, \%found)         each album without a day takes the day found for it; how many did. A first release's
#                                day, from Music & Artist Information (MusicBrainz's) or Qobuz (its original release
#                                date), is taken in the year the album has or an earlier one: Lyrion keeps, for an
#                                album added from Qobuz, the year it came to Qobuz. TIDAL's, Deezer's and Spotify's
#                                only in the year the album already has (theirs is often a reissue's)
#   toAsk($dbh, \%found, $now)   the albums still without a day not asked about, or asked over ASK_AGAIN ago with no
#                                answer: [{ key, artist, title, year, extid }], at most MAX
# %found: { key => { date => 'YYYY-MM-DD' or '', source => 'mai' | 'qobuz' | 'tidal' | 'deezer' | 'spotify', at } }

use strict;
use warnings;
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::Normalizer;

use constant ASK_AGAIN => 30 * 86400;
use constant MAX       => 500;
our %SOURCES = map { ($_ => 1) } qw(mai qobuz tidal deezer spotify);

sub key {
	my $a = shift;
	return lc $a->{extid} if ($a->{extid} // '') =~ /^(?:qobuz|tidal|deezer|spotify):album:\S+$/i;
	my ($na, $nt) = (Plugins::AudioTimeMachine::Normalizer::artist($a->{artist}), Plugins::AudioTimeMachine::Normalizer::title($a->{title}));
	return length $na && length $nt ? "$na\t$nt" : undef;
}

# The albums with no day, each with its service id.
sub _pending {
	my $dbh = shift;
	my $rows = $dbh->selectall_arrayref(q{SELECT t.album_id, MIN(t.release_year), i.artist, i.title, i.extid
		FROM indexed_tracks t JOIN album_info i ON i.album_id = t.album_id
		WHERE t.album_id > 0 GROUP BY t.album_id HAVING MAX(t.release_day) IS NULL ORDER BY t.album_id});
	return [ map { my %a; @a{qw(album_id year artist title extid)} = @$_; $a{key} = key(\%a); defined $a{key} ? \%a : () } @$rows ];
}

sub apply {
	my ($dbh, $found) = @_;
	return 0 unless ref $found eq 'HASH' && %$found;
	my $n = 0;
	my $up = $dbh->prepare(q{UPDATE indexed_tracks SET release_year = ?, release_month = ?, release_day = ?, date_source = ?
		WHERE album_id = ? AND release_day IS NULL AND (release_year IS NULL OR release_year = ?)});
	$dbh->begin_work;
	for my $a (@{ _pending($dbh) }) {
		my $f = $found->{ $a->{key} } or next;
		next unless ref $f eq 'HASH' && $SOURCES{ $f->{source} // '' };
		my ($y, $m, $d) = Plugins::AudioTimeMachine::Dates::parse($f->{date} // '');
		next unless $y && $m && $d;
		if ($f->{source} eq 'mai' || $f->{source} eq 'qobuz') {
			# a first release: the year may become it, where the library has a reissue's (or Qobuz's streaming one)
			$n += $dbh->do(q{UPDATE indexed_tracks SET release_year = ?, release_month = ?, release_day = ?, date_source = ?
				WHERE album_id = ? AND release_day IS NULL AND (release_year IS NULL OR release_year >= ?)}, undef, $y, $m, $d, $f->{source}, $a->{album_id}, $y) > 0 ? 1 : 0;
		}
		else { $n += $up->execute($y, $m, $d, $f->{source}, $a->{album_id}, $y) > 0 ? 1 : 0 }   # in its own year only
	}
	$dbh->commit;
	return $n;
}

sub toAsk {
	my ($dbh, $found, $now) = @_;
	$found = {} unless ref $found eq 'HASH';
	$now //= time();
	my (@ask, %seen);
	for my $a (@{ _pending($dbh) }) {
		next if $seen{ $a->{key} }++;
		my $f = $found->{ $a->{key} };
		next if ref $f eq 'HASH' && (length($f->{date} // '') || ($f->{at} // 0) > $now - ASK_AGAIN);
		push @ask, { key => $a->{key}, artist => $a->{artist}, title => $a->{title}, year => $a->{year}, extid => $a->{extid} };
		last if @ask >= MAX;
	}
	return \@ask;
}

1;

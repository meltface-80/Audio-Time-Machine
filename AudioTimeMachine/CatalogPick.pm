package Plugins::AudioTimeMachine::CatalogPick;

# ALBUMS THE LIBRARY HASN'T, FROM THE CATALOG (catalog.db, Catalog.pm), for each way of playing by date. Runs only in
# the helper program tm_resolver.pl. An album is left out when the library has it (the same artist and title), when
# it was played already in this start (its albumKey among the job's exclude_songs), or when its artist's music is
# mostly of a genre left out (an artist the library has: at least half of its tracks of such a genre; a similar
# artist: its seed's). The job's src_own and src_similar say whether your own artists' albums and similar artists'
# are taken (both unless set to 0).
#   onThisDay($cat, $idx, $job)   albums released on the job's month and day, from min_year to max_year, shuffled
#   drift($cat, $idx, $job)       those nearest its date: within drift_window_days, widening, then the month, the year
#   station($cat, $idx, $job)     those from the station's years (with a date, the two years up to it), shuffled
#   albumKey($artist, $title)     an album's key, as PlayerState keeps what was played
# Each answers at most [limit]: [{ artist, title, year, month, day, date }].

use strict;
use warnings;
use List::Util ();
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::Pick;

my $COLS = 'r.norm, r.name, r.source, r.seed, a.norm_title, a.title, a.year, a.month, a.day';

sub albumKey { 'a:' . lc(($_[0] // '') . "\t" . ($_[1] // '')) }

sub _sources {
	my $job = shift;
	my @s = ((($job->{src_own} // 1) ? ('own') : ()), (($job->{src_similar} // 1) ? ('similar') : ()));
	return @s ? ' AND r.source IN (' . join(',', map { "'$_'" } @s) . ')' : ' AND 0';
}

# The artists left out for their genres, and the albums the library has, from the index.
sub _library {
	my ($idx, $job) = @_;
	my %have = map { ("$_->[0]\t$_->[1]" => 1) } @{ $idx->selectall_arrayref('SELECT DISTINCT norm_artist, norm_album FROM indexed_tracks') };
	my %out;
	my @g = map { my $s = lc $_; utf8::encode($s) if utf8::is_utf8($s); $s } grep { defined && length } @{ $job->{excluded_genres} || [] };
	if (@g) {
		my $in = join ',', ('?') x @g;
		for my $r (@{ $idx->selectall_arrayref("SELECT t.norm_artist, COUNT(*), SUM(EXISTS (SELECT 1 FROM track_genres g WHERE g.track_id = t.track_id
			AND g.genre_name IN ($in))) FROM indexed_tracks t GROUP BY t.norm_artist", undef, @g) }) {
			$out{ $r->[0] } = 1 if $r->[2] && 2 * $r->[2] >= $r->[1];
		}
	}
	return (\%have, \%out);
}

sub _pick {
	my ($cat, $idx, $job, $where, @bind) = @_;
	my ($have, $out) = _library($idx, $job);
	my %played = map { ($_ => 1) } grep { /^a:/ } @{ $job->{exclude_songs} || [] };
	my $rows = $cat->selectall_arrayref("SELECT $COLS FROM albums a JOIN artists r ON r.norm = a.artist_norm WHERE $where" . _sources($job), undef, @bind);
	my @a;
	for my $r (@$rows) {
		my ($norm, $name, $source, $seed, $nt, $title, $y, $m, $d) = @$r;
		next if $have->{"$norm\t$nt"} || $out->{$norm} || ($source eq 'similar' && $out->{ $seed // '' }) || $played{ albumKey($name, $title) };
		push @a, { artist => $name, title => $title, year => $y, month => $m, day => $d,
			date => join('-', sprintf('%04d', $y), (defined $m ? (sprintf('%02d', $m), (defined $d ? sprintf('%02d', $d) : ())) : ())) };
	}
	return \@a;
}

sub _limit { my ($a, $n) = @_; [ @$a[0 .. List::Util::min($#$a, ($n || 25) - 1)] ] }

sub onThisDay {
	my ($cat, $idx, $job) = @_;
	my (undef, $m, $d) = split /-/, $job->{target_date};
	my $a = _pick($cat, $idx, $job, 'a.month = ? AND a.day = ? AND a.year BETWEEN ? AND ?', $m + 0, $d + 0, $job->{min_year} || 0, $job->{max_year} || 9999);
	return _limit([ List::Util::shuffle(@$a) ], $job->{limit});
}

sub drift {
	my ($cat, $idx, $job) = @_;
	my $want = $job->{limit} || 4;
	my $date = $job->{target_date};
	my ($y, $m) = split /-/, $date;
	my $win = $job->{drift_window_days} || 7;
	my $got;
	while (1) {
		$got = _pick($cat, $idx, $job, q{a.day IS NOT NULL AND printf('%04d-%02d-%02d', a.year, a.month, a.day) BETWEEN ? AND ?},
			Plugins::AudioTimeMachine::Dates::addDays($date, -$win), Plugins::AudioTimeMachine::Dates::addDays($date, $win));
		last if @$got >= $want || $win >= 120;
		$win *= 2;
	}
	push @$got, @{ _pick($cat, $idx, $job, 'a.year = ? AND a.month = ? AND a.day IS NULL', $y + 0, $m + 0) } if @$got < $want;
	push @$got, @{ _pick($cat, $idx, $job, 'a.year = ? AND a.month IS NULL', $y + 0) } if @$got < $want;
	return [ sort { $a->{date} cmp $b->{date} } @{ _limit([ List::Util::shuffle(@$got) ], $want) } ];
}

sub station {
	my ($cat, $idx, $job) = @_;
	my $s = $Plugins::AudioTimeMachine::Pick::STATIONS{ $job->{station} // '' } or return [];
	my ($from, $to) = ($s->{from}, $s->{to});
	($from, $to) = ($1 - 2, $1) if ($job->{target_date} // '') =~ /^(\d{4})/;
	return _limit([ List::Util::shuffle(@{ _pick($cat, $idx, $job, 'a.year BETWEEN ? AND ?', $from, $to) }) ], $job->{limit});
}

1;

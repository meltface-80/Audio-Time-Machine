package Plugins::AudioTimeMachine::Pick;

# CHOOSING TRACKS FROM THE INDEX, for each way of playing by date (spec v2 §1, §5.2). Runs only in the helper program
# tm_resolver.pl. Every choice leaves out tracks with an excluded genre (an album with any such track, for whole
# albums) and the tracks it is told to avoid (already played or queued).
#   onThisDay($dbh, $job)   tracks released on the job's month and day in any year from min_year to max_year: single
#                           tracks (otd_unit 'tracks', at most [limit]) or whole albums in track order (otd_unit
#                           'albums', at most [album_limit] albums); shuffled, or by year when otd_order is
#                           'chronological'
#   drift($dbh, $job)       [limit] tracks released nearest the job's date: within drift_window_days of it, the window
#                           widening while too few are found, then the same month, then the same year; in date order
#   station($dbh, $job)     [limit] tracks from the station's years (or, with a date, the two years up to it), shuffled
# Each answers [{ track_id, album_id, year, month, day, secs }].

use strict;
use warnings;
use List::Util ();
use Plugins::AudioTimeMachine::Dates;

our %STATIONS = (
	pirate_60s => { name => '60s Pirate Radio', from => 1964, to => 1967, dsp => 'am_1960s' },
	radio_70s  => { name => '70s Radio',        from => 1970, to => 1979, dsp => 'am_1960s' },
	fm_80s     => { name => '80s FM Stereo',    from => 1980, to => 1989, dsp => 'fm_1980s' },
	radio_90s  => { name => '90s Radio',        from => 1990, to => 1999, dsp => 'fm_1980s' },
	radio_00s  => { name => '2000s Radio',      from => 2000, to => 2009, dsp => 'none' },
);

my $COLS = 't.track_id, t.album_id, t.release_year, t.release_month, t.release_day, t.secs';

# The SQL that leaves out excluded genres and avoided tracks, and its values. With [wholeAlbum], a track whose album has
# any track of an excluded genre is left out too.
sub _filter {
	my ($job, $wholeAlbum) = @_;
	my (@sql, @bind);
	my @g = map { my $s = lc $_; utf8::encode($s) if utf8::is_utf8($s); $s } grep { defined && length } @{ $job->{excluded_genres} || [] };
	if (@g) {
		my $in = join ',', ('?') x @g;
		push @sql, "NOT EXISTS (SELECT 1 FROM track_genres tg WHERE tg.track_id = t.track_id AND tg.genre_name IN ($in))";
		push @bind, @g;
		if ($wholeAlbum) {
			push @sql, "NOT EXISTS (SELECT 1 FROM indexed_tracks a JOIN track_genres tg ON tg.track_id = a.track_id
				WHERE t.album_id > 0 AND a.album_id = t.album_id AND tg.genre_name IN ($in))";
			push @bind, @g;
		}
	}
	my @avoid = grep { defined && /^\d+$/ } @{ $job->{exclude_ids} || [] };
	push @sql, 't.track_id NOT IN (' . join(',', @avoid) . ')' if @avoid;
	return (join('', map { " AND $_" } @sql), @bind);
}

sub _rows {
	my ($dbh, $sql, @bind) = @_;
	return [ map { { track_id => $_->[0], album_id => $_->[1], year => $_->[2], month => $_->[3], day => $_->[4], secs => $_->[5] } }
		@{ $dbh->selectall_arrayref($sql, undef, @bind) } ];
}

sub _years { my $job = shift; ($job->{min_year} || 0, $job->{max_year} || 9999) }

sub onThisDay {
	my ($dbh, $job) = @_;
	my (undef, $m, $d) = split /-/, $job->{target_date};
	my $albums = ($job->{otd_unit} // 'tracks') eq 'albums';
	my ($filter, @bind) = _filter($job, $albums);
	my $rows = _rows($dbh, "SELECT $COLS FROM indexed_tracks t WHERE t.release_month = ? AND t.release_day = ?
		AND t.release_year BETWEEN ? AND ?$filter ORDER BY t.release_year ASC, t.album_id ASC, t.track_id ASC",
		$m + 0, $d + 0, _years($job), @bind);
	my $chrono = ($job->{otd_order} // '') eq 'chronological';
	if ($albums) {
		my (%by, @order);
		for my $r (@$rows) { next unless $r->{album_id}; push @order, $r->{album_id} unless $by{ $r->{album_id} }; $by{ $r->{album_id} } = $r }
		@order = List::Util::shuffle(@order) unless $chrono;   # $rows came by year: chronological as it is
		@order = @order[0 .. List::Util::min($#order, ($job->{album_limit} || 4) - 1)];
		# each album whole, in its order: every track, also those whose own date is unknown
		return [ map { @{ _rows($dbh, "SELECT $COLS FROM indexed_tracks t WHERE t.album_id = ? ORDER BY t.disc, t.tracknum, t.track_id", $_) } } @order ];
	}
	my @t = $chrono ? @$rows : List::Util::shuffle(@$rows);
	@t = @t[0 .. List::Util::min($#t, ($job->{limit} || 25) - 1)];
	@t = sort { $a->{year} <=> $b->{year} || $a->{album_id} <=> $b->{album_id} } @t if $chrono;
	return \@t;
}

sub drift {
	my ($dbh, $job) = @_;
	my $want = $job->{limit} || 4;
	my $date = $job->{target_date};
	my ($y, $m) = split /-/, $date;
	my ($filter, @bind) = _filter($job);
	my $win = $job->{drift_window_days} || 7;
	my $rows = [];
	while (1) {
		my ($from, $to) = (Plugins::AudioTimeMachine::Dates::addDays($date, -$win), Plugins::AudioTimeMachine::Dates::addDays($date, $win));
		$rows = _rows($dbh, "SELECT $COLS FROM indexed_tracks t WHERE t.release_day IS NOT NULL
			AND printf('%04d-%02d-%02d', t.release_year, t.release_month, t.release_day) BETWEEN ? AND ?$filter", $from, $to, @bind);
		last if @$rows >= $want || $win >= 120;
		$win *= 2;
	}
	if (@$rows < $want) {   # then what is known only to the month, then only to the year
		push @$rows, @{ _rows($dbh, "SELECT $COLS FROM indexed_tracks t WHERE t.release_year = ? AND t.release_month = ? AND t.release_day IS NULL$filter", $y + 0, $m + 0, @bind) };
	}
	if (@$rows < $want) {
		push @$rows, @{ _rows($dbh, "SELECT $COLS FROM indexed_tracks t WHERE t.release_year = ? AND t.release_month IS NULL$filter", $y + 0, @bind) };
	}
	my @t = List::Util::shuffle(@$rows);
	@t = @t[0 .. List::Util::min($#t, $want - 1)];
	return [ sort { _key($a) cmp _key($b) } @t ];
}

sub _key { my $r = shift; sprintf('%04d-%02d-%02d', $r->{year} || 0, $r->{month} || 0, $r->{day} || 0) }

sub station {
	my ($dbh, $job) = @_;
	my $s = $STATIONS{ $job->{station} // '' } or return [];
	my ($from, $to) = ($s->{from}, $s->{to});
	if ($job->{target_date} && $job->{target_date} =~ /^(\d{4})/) { ($from, $to) = ($1 - 2, $1) }
	my ($filter, @bind) = _filter($job);
	my $rows = _rows($dbh, "SELECT $COLS FROM indexed_tracks t WHERE t.release_year BETWEEN ? AND ?$filter", $from, $to, @bind);
	my @t = List::Util::shuffle(@$rows);
	return [ @t[0 .. List::Util::min($#t, ($job->{limit} || 25) - 1)] ];
}

1;

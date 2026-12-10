package Plugins::AudioTimeMachine::Resolver;

# WHAT TO PLAY FOR A JOB (spec v2 §5.1): the heart of the helper program tm_resolver.pl, off Lyrion's thread. Opens the
# index read-only, chooses for the job's mode, puts bumpers between years, and answers the manifest the plugin loads.
#   run($job, $http)   { status => 'ok', epoch_id, client_id, mode, target_date, items => [...], found, missing, note,
#                        label } or { status => 'error', error }
#   items: { type => 'track', track_id, date, label }, { type => 'interstitial', text, file } (file: a spoken
#   bumper's FLAC or WAV, when a speech program is there) and, when the job says [services], { type => 'search',
#   artist, title, year, date, label } for a chart song the library hasn't (the plugin asks Services.pm for it), and
#   { type => 'search', kind => 'album', artist, title (the album's), year, date, whole } for an album of the catalog
#   the library hasn't (CatalogPick.pm): one of its tracks, or all of them ([whole], On This Day's full albums)
# With [services], [share] and a catalog ([catalog_db]), On This Day, Drift (from the library) and the stations mix
# the catalog's albums in: [share]% of what plays, more when the library has too little, less when the catalog has.
# Modes: on_this_day, drift (source library, charts or hybrid), station, chart (chart files, else Wikipedia's
# number ones for the region).

use strict;
use warnings;
use sort 'stable';
use File::Spec::Functions qw(catfile);
use List::Util ();
use Plugins::AudioTimeMachine::Bumpers;
use Plugins::AudioTimeMachine::Catalog;
use Plugins::AudioTimeMachine::CatalogPick;
use Plugins::AudioTimeMachine::Charts;
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::Match;
use Plugins::AudioTimeMachine::Pick;

my %MONTH3 = map { ($_ + 1 => (qw(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec))[$_]) } 0 .. 11;

sub _date {
	my $r = shift;
	return join '-', grep { defined } (defined $r->{year} ? sprintf('%04d', $r->{year}) : ()),
		(defined $r->{month} ? sprintf('%02d', $r->{month}) : ()), (defined $r->{day} && defined $r->{month} ? sprintf('%02d', $r->{day}) : ());
}

sub _track { my ($r, $label) = @_; { type => 'track', track_id => $r->{track_id}, date => _date($r), ($label ? (label => $label) : ()) } }

# The chart's entries found in the library, in its order, each once; with [services], those it hasn't as searches.
sub _fromChart {
	my ($dbh, $job, $chart) = @_;
	my ($filter, @bind) = Plugins::AudioTimeMachine::Pick::_filter($job);
	my (@items, %seen, $missing);
	$seen{$_}++ for @{ $job->{exclude_songs} || [] };   # songs a service has played already in this start
	my $region = uc($job->{region} || 'UK');
	for my $e (@{ $chart->{entries} }) {
		my ($y, $m, $d) = split /-/, $e->{date};
		my $t = Plugins::AudioTimeMachine::Match::find($dbh, $e->{artist}, $e->{title}, $y, $filter, @bind);
		my $label = $chart->{source} eq 'csv'
			? sprintf('#%d %s Chart, %s %d', $e->{position} || 0, $region, $MONTH3{ $m + 0 }, $y)
			: sprintf('%s #1, %s %d', $region, $MONTH3{ $m + 0 }, $y);
		if (!$t) {
			$missing++;
			# not in the library: a streaming service is asked for it, when one is signed in (Services.pm)
			push @items, { type => 'search', artist => $e->{artist}, title => $e->{title}, year => 0 + $y, date => $e->{date},
				label => $label, chart_date => $e->{date} } if $job->{services} && !$seen{ lc "s:$e->{artist}\t$e->{title}" }++;   # PlayerState::songKey
			next;
		}
		next if $seen{ $t->{track_id} }++;
		push @items, { %{ _track($t, $label) }, chart_date => $e->{date} };
	}
	return (\@items, $missing || 0);
}

# The catalog's albums for a mode, as units of what plays (one item each); none when there is no catalog to ask.
sub _catalog {
	my ($job, $idx, $how, $n) = @_;
	return [] unless $job->{services} && $job->{share} && $job->{catalog_db} && -s $job->{catalog_db};
	my $albums = eval {
		my $cat = Plugins::AudioTimeMachine::Catalog::connect($job->{catalog_db}, 1);
		my $a = Plugins::AudioTimeMachine::CatalogPick->can($how)->($cat, $idx, { %$job, limit => $n });
		$cat->disconnect;
		$a;
	} || [];
	my $whole = $how eq 'onThisDay' && ($job->{otd_unit} // '') eq 'albums';
	return [ map { [ { type => 'search', kind => 'album', artist => $_->{artist}, title => $_->{title}, year => $_->{year}, date => $_->{date},
		($whole ? (whole => 1) : ()) } ] } @$albums ];
}

# [n] units of what plays: [share]% from the catalog's, the rest the library's; by date, or shuffled. As the library
# has them when the catalog has none.
sub _mix {
	my ($lib, $cat, $n, $share, $byDate) = @_;
	return [ map { @$_ } @$lib ] unless @$cat;
	my $nc = int($n * ($share // 0) / 100 + 0.5);
	$nc = List::Util::max($nc, $n - @$lib);           # the library too short: more of the catalog
	$nc = List::Util::min($nc, scalar @$cat);         # the catalog too short: more of the library
	my $nl = List::Util::min(scalar @$lib, $n - $nc);
	my @keep = sort { $a <=> $b } (List::Util::shuffle(0 .. $#$lib))[0 .. $nl - 1];   # which of the library's, in its order
	my @u = ((map { $lib->[$_] } @keep), @$cat[0 .. $nc - 1]);
	@u = $byDate ? sort { ($a->[0]{date} // '') cmp ($b->[0]{date} // '') } @u : List::Util::shuffle(@u);   # a day's kept in order
	return [ map { @$_ } @u ];
}

sub run {
	my ($job, $http) = @_;
	srand($job->{seed}) if defined $job->{seed};
	my $mode = $job->{mode} // '';
	my $date = $job->{target_date} || Plugins::AudioTimeMachine::Dates::today();
	return { status => 'error', error => "not a date: $date" } unless $date =~ /^\d{4}-\d\d-\d\d$/;
	return { status => 'error', error => 'the date index is not built yet' } unless $job->{index_db} && -f $job->{index_db};
	my $dbh = Plugins::AudioTimeMachine::IndexDB::connect($job->{index_db}, 1);
	my $given = $job->{target_date};   # a station plays its own years unless it is given a date
	$job = { %$job, target_date => $date };
	my ($items, $missing, $note, $groupOf, $textOf) = ([], 0, undef);
	if ($mode eq 'on_this_day') {
		my $whole = ($job->{otd_unit} // '') eq 'albums';
		my (@lib, %at);
		for my $r (@{ Plugins::AudioTimeMachine::Pick::onThisDay($dbh, $job) }) {
			my ($t, $album) = (_track($r), $whole ? $r->{album_id} : undef);   # a whole album: one unit
			if ($album && defined $at{$album}) { push @{ $lib[ $at{$album} ] }, $t } else { $at{$album} = @lib if $album; push @lib, [$t] }
		}
		my $n = $whole ? ($job->{album_limit} || 4) : ($job->{limit} || 25);
		$items = _mix(\@lib, _catalog($job, $dbh, 'onThisDay', $n), $n, $job->{share}, ($job->{otd_order} // '') eq 'chronological');
		$note = 'nothing in the library was released on ' . _monthDay($date) unless @$items;
		$groupOf = sub { substr($_[0]{date}, 0, 4) };
		$textOf  = sub { Plugins::AudioTimeMachine::Bumpers::dateText(substr($_[0]{date}, 0, 4) . substr($date, 4)) };
	}
	elsif ($mode eq 'drift') {
		my $source = $job->{drift_source} || 'library';
		if ($source ne 'library') {
			my $chart = Plugins::AudioTimeMachine::Charts::chart({ %$job, chart_count => $job->{limit} || 4 }, $http);
			($items) = _fromChart($dbh, $job, $chart);   # the avoided tracks are left out by the match already
			$note = $chart->{note};
		}
		if ($source eq 'library') {
			my $n = $job->{limit} || 4;
			$items = _mix([ map { [ _track($_) ] } @{ Plugins::AudioTimeMachine::Pick::drift($dbh, $job) } ], _catalog($job, $dbh, 'drift', $n), $n, $job->{share}, 1);
		}
		elsif ($source eq 'hybrid' || !@$items) {
			my $lib = [ map { _track($_) } @{ Plugins::AudioTimeMachine::Pick::drift($dbh, $job) } ];
			$items = $source eq 'hybrid' ? [ grep { defined } map { ($items->[$_], $lib->[$_]) } 0 .. List::Util::max($#$items, $#$lib) ] : $lib;
			splice(@$items, $job->{limit} || 4) if @$items > ($job->{limit} || 4);
		}
		$groupOf = sub { substr($date, 0, 7) };
		$textOf  = sub { Plugins::AudioTimeMachine::Bumpers::dateText($date) };
	}
	elsif ($mode eq 'station') {
		my $n = $job->{limit} || 25;
		my $sj = { %$job, target_date => $given };
		$items = _mix([ map { [ _track($_) ] } @{ Plugins::AudioTimeMachine::Pick::station($dbh, $sj) } ], _catalog($sj, $dbh, 'station', $n), $n, $job->{share});
		$note = 'nothing in the library is from those years' unless @$items;
		$groupOf = sub { substr($_[0]{date}, 0, 4) };
		$textOf  = sub { substr($_[0]{date}, 0, 4) };
	}
	elsif ($mode eq 'chart') {
		my $chart = Plugins::AudioTimeMachine::Charts::chart($job, $http);
		($items, $missing) = _fromChart($dbh, $job, $chart);
		$note = $chart->{note} || (!@{ $chart->{entries} } ? 'no chart is known for that date' : !@$items ? 'none of that chart is in the library' : undef);
		my $region = uc($job->{region} || 'UK');
		$groupOf = sub { 'chart' };
		$textOf  = sub { ($chart->{source} eq 'csv' ? "The $region chart, week ending " : "$region number ones to ") . Plugins::AudioTimeMachine::Bumpers::dateText($chart->{week} || $date) };
	}
	else { $dbh->disconnect; return { status => 'error', error => "unknown mode: $mode" } }
	$dbh->disconnect;
	$items = Plugins::AudioTimeMachine::Bumpers::insert($items, $job, $groupOf, $textOf) if @$items && $groupOf;
	if ($job->{tts}) {
		my $dir = catfile($job->{cache_dir}, 'bumpers');
		for my $it (grep { $_->{type} eq 'interstitial' } @$items) {
			my $f = Plugins::AudioTimeMachine::Bumpers::say($it->{text}, $job->{tts}, $dir);
			$it->{file} = $f if $f;
		}
	}
	return { status => 'ok', epoch_id => $job->{epoch_id}, client_id => $job->{client_id}, mode => $mode, target_date => $date,
		items => $items, found => scalar(grep { $_->{type} eq 'track' } @$items), missing => $missing, note => $note };
}

sub _monthDay {
	my ($y, $m, $d) = split /-/, shift;
	return Plugins::AudioTimeMachine::Bumpers::dateText("2000-$m-$d") =~ s/, 2000$//r;
}

1;

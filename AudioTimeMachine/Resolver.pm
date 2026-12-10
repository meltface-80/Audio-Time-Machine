package Plugins::AudioTimeMachine::Resolver;

# WHAT TO PLAY FOR A JOB (spec v2 §5.1): the heart of the helper program tm_resolver.pl, off Lyrion's thread. Opens the
# index read-only, chooses for the job's mode, puts bumpers between years, and answers the manifest the plugin loads.
#   run($job, $http)   { status => 'ok', epoch_id, client_id, mode, target_date, items => [...], found, missing, note,
#                        label } or { status => 'error', error }
#   items: { type => 'track', track_id, date, label }, { type => 'interstitial', text, file } (file: a spoken
#   bumper's FLAC or WAV, when a speech program is there) and, when the job says [services], { type => 'search',
#   artist, title, year, date, label } for a chart song the library hasn't (the plugin asks Services.pm for it)
# Modes: on_this_day, drift (source library, charts or hybrid), station, chart (chart files, else Wikipedia's
# number ones for the region).

use strict;
use warnings;
use File::Spec::Functions qw(catfile);
use List::Util ();
use Plugins::AudioTimeMachine::Bumpers;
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
		$items = [ map { _track($_) } @{ Plugins::AudioTimeMachine::Pick::onThisDay($dbh, $job) } ];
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
		if ($source eq 'hybrid' || !@$items) {
			my $lib = [ map { _track($_) } @{ Plugins::AudioTimeMachine::Pick::drift($dbh, $job) } ];
			$items = $source eq 'hybrid' ? [ grep { defined } map { ($items->[$_], $lib->[$_]) } 0 .. List::Util::max($#$items, $#$lib) ] : $lib;
			splice(@$items, $job->{limit} || 4) if @$items > ($job->{limit} || 4);
		}
		$groupOf = sub { substr($date, 0, 7) };
		$textOf  = sub { Plugins::AudioTimeMachine::Bumpers::dateText($date) };
	}
	elsif ($mode eq 'station') {
		$items = [ map { _track($_) } @{ Plugins::AudioTimeMachine::Pick::station($dbh, { %$job, target_date => $given }) } ];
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

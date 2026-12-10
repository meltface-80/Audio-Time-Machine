package Plugins::AudioTimeMachine::Indexing;

# THE DATE INDEX KEPT UP TO DATE, on Lyrion's thread: the indexer (tm_db_indexer.pl, by HelperManager.pm) is started a
# minute after Lyrion starts when there is no index, Lyrion has scanned since it was built, or it was built another way
# (an update that changed how the index is built: FORMAT), ten seconds after each scan ends, and when asked
# (audiotimemachine reindex, the index's menu or its settings). A scan that ends while it is being built has it
# built again once that build ends. An update that leaves it as it was keeps the index. Once built, the albums it left
# without a release day are asked about (DayFinder.pm), and then the catalog of music it hasn't is updated
# (CatalogFinder.pm).
#   init($log)
#   FORMAT     how the index is built, kept with the last index built (pref index_format)
#   built()    the FORMAT the last index was built with (0: unknown)
#   start()    the indexer started: 1, or 0 when it is already running (or can't run: the status says why)
#   status()   the last status the indexer wrote: { status => none|running|ok|error, phase, done, total, indexed_tracks,
#              exact_dates, month_dates, exact_pct, error, built_at }

use strict;
use warnings;
use JSON::XS ();
use Time::HiRes ();
use Slim::Utils::Timers;
use Plugins::AudioTimeMachine::CatalogFinder;
use Plugins::AudioTimeMachine::DayFinder;
use Plugins::AudioTimeMachine::HelperManager;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Nested;

# Raised by a change that makes the index hold something else for the same library: what is read, how dates are found
# or matched. An update rebuilds the index only when it is raised: t/60-index-format.t fails when the indexer's code
# changes, until FORMAT is raised or the change recorded there as leaving the index as it was.
use constant FORMAT => 1;
# the versions that kept the plugin's version instead: 0.0.2 and 0.0.3 built format 1
my %OLDER = ('0.0.2' => 1, '0.0.3' => 1);

my ($log, $again);   # again: a scan ended while the index was being built, so it is built again after

sub init {
	$log = shift;
	Slim::Control::Request::subscribe(\&_scanned, [['rescan'], ['done']]);
	my $index = Plugins::AudioTimeMachine::HelperManager::indexFile();
	my $scan = eval { Slim::Music::Import->lastScanTime } || 0;
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + 60, \&_soon) if !-s $index || (stat $index)[9] < $scan || built() != FORMAT;
}

sub built {
	my $prefs = Plugins::AudioTimeMachine::Jobs::prefs();
	return $prefs->get('index_format') // $OLDER{ $prefs->get('index_version') // '' } // 0;
}

sub _scanned {
	Slim::Utils::Timers::killTimers(undef, \&_soon);
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + 10, \&_soon);
}

sub _soon {
	return if Plugins::AudioTimeMachine::Nested::later(\&_soon);
	return $again = 1 if Plugins::AudioTimeMachine::HelperManager::running('index');   # what it reads may be older than the scan
	start();
}

# The build that ended was older than a scan: built again, and what comes after a build left to that one.
sub _again {
	return 0 unless $again;
	$again = 0;
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + 10, \&_soon);
	return 1;
}

sub start {
	return 0 if Plugins::AudioTimeMachine::HelperManager::running('index');
	my $prefs = Plugins::AudioTimeMachine::Jobs::prefs();
	$log->info('audio time-machine: building the date index') if $log;
	return Plugins::AudioTimeMachine::HelperManager::index(sub {
		my ($s, $why) = @_;
		if ($why) { $log->warn("audio time-machine: the date index wasn't built: $why") if $log; _again(); return }
		$log->info("audio time-machine: date index built: $s->{indexed_tracks} tracks, $s->{exact_dates} with a day") if $log;
		$prefs->set('index_format', FORMAT);
		return if _again();
		# the albums it left without a day asked about, then the catalog of what the library hasn't kept up to date
		Plugins::AudioTimeMachine::DayFinder::run(\&Plugins::AudioTimeMachine::CatalogFinder::run);
	}, musicbrainz => $prefs->get('musicbrainz') ? 1 : 0, ua => Plugins::AudioTimeMachine::Jobs::ua());
}

sub status {
	my $f = Plugins::AudioTimeMachine::HelperManager::statusFile();
	my $s;
	if (open(my $fh, '<:raw', $f)) { $s = eval { JSON::XS->new->utf8->decode(do { local $/; <$fh> }) }; close $fh }
	$s = { status => 'none' } unless ref $s eq 'HASH';
	# a status left "running" by an indexer that is no longer running (Lyrion restarted while it ran)
	@$s{qw(status error)} = ('error', 'it stopped before it finished') if $s->{status} eq 'running' && !Plugins::AudioTimeMachine::HelperManager::running('index');
	return $s;
}

1;

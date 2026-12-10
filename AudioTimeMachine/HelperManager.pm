package Plugins::AudioTimeMachine::HelperManager;

# THE HELPER PROGRAMS, STARTED AND WATCHED FROM LYRION'S THREAD (spec v2 §3). The heavy work (reading the library and
# its files, MusicBrainz, Wikipedia, choosing tracks, speaking bumpers) is done by the programs in bin/, started with
# Lyrion's own perl ($^X, Proc::Background, as Lyrion starts its scanner) and told Lyrion's @INC by a file. Lyrion's
# thread only writes the job, looks every half second whether the program ended (a timer at a time, put off while
# Lyrion is inside its own work) and reads the JSON the program wrote to a temporary file and renamed.
#   run(\%o)              o: name (a second run of a name stops the first), script (in bin/), args, out (the JSON file
#                         it ends with), limit (seconds it may take), stall + watch (seconds [watch] may go unchanged),
#                         cb->($answer, $why): $answer the JSON read, or undef and why. 1 when started, else 0 (and
#                         [cb] told why on a timer)
#   cancel($name)         the program of that name stopped; its [cb] is never called. 1 when one was running
#   running($name)        1 while it runs
#   cancelAll()           every program stopped (Lyrion stopping)
#   resolve($id, $job, $cb)   tm_resolver.pl for player [id]: [cb]->($manifest, $why)
#   index($cb, %o)        tm_db_indexer.pl (o: musicbrainz, mb_max, mb_secs, ua): [cb]->($status, $why)
#   canRun()              1 when Lyrion's perl can start them here
#   cacheDir(), indexFile(), statusFile(), foundFile(), askFile(), catalogFile(), catalogAskFile(), catalogMaiFile(), lmsDb()
#   catalog($mode, $cb, %o)   tm_catalog.pl's plan or build step (o: own, similar, secs, ua): [cb]->($status) or
#                             (undef, why)

use strict;
use warnings;
use File::Basename ();
use File::Spec;
use File::Spec::Functions qw(catfile catdir);
use JSON::XS ();
use Time::HiRes ();
use Slim::Utils::Timers;
use Plugins::AudioTimeMachine::Nested;

use constant LOOK => 0.5;

our $BIN = catdir(File::Basename::dirname(File::Spec->rel2abs(__FILE__)), 'bin');
my (%jobs, $log);
my $json = JSON::XS->new->utf8->canonical;

sub init { $log = shift }

sub _prefs { Slim::Utils::Prefs::preferences('server') }

sub cacheDir {
	my $base = eval { _prefs()->get('cachedir') };
	$base = Slim::Utils::Prefs::dir() unless $base && -d $base;
	my $d = catdir($base, 'AudioTimeMachine');
	mkdir $d unless -d $d;
	return $d;
}
sub indexFile  { catfile(cacheDir(), 'timemachine_index.db') }
sub statusFile { catfile(cacheDir(), 'index-status.json') }
sub foundFile  { catfile(cacheDir(), 'found-days.json') }   # release days found on Lyrion's thread (DayFinder.pm)
sub askFile    { catfile(cacheDir(), 'ask-days.json') }     # the albums the indexer left without one
sub catalogFile { catfile(cacheDir(), 'catalog.db') }       # music the library hasn't (Catalog.pm)
sub catalogAskFile { catfile(cacheDir(), 'catalog-ask.json') }   # artists for Music & Artist Information to be asked about
sub catalogMaiFile { catfile(cacheDir(), 'catalog-mai.json') }   # and what it said

# Lyrion's library.db, when its library is SQLite (the only one the helpers read).
sub lmsDb {
	my $prefs = eval { _prefs() } or return undef;
	return undef unless ($prefs->get('dbsource') // 'dbi:SQLite') =~ /^dbi:SQLite/i;
	my $dir = $prefs->get('librarycachedir') || $prefs->get('cachedir') or return undef;
	my $db = catfile($dir, 'library.db');
	return -f $db ? $db : undef;
}

# Lyrion's own perl, never a packed executable (Lyrion for Windows is one: there the helpers can't run).
sub canRun { return $^X && $^X =~ /perl[^\/\\]*$/i && -x $^X ? 1 : 0 }

sub running { $jobs{ $_[0] } ? 1 : 0 }

sub cancelAll { cancel($_) for keys %jobs }

sub cancel {
	my $j = delete $jobs{ shift() } or return 0;
	eval { $j->{proc}->die };
	return 1;
}

sub _load {
	my $f = shift;
	open(my $fh, '<:raw', $f) or return undef;
	my $d = eval { $json->decode(do { local $/; <$fh> }) };
	close $fh;
	return ref $d eq 'HASH' ? $d : undef;
}

sub _call {
	my ($cb, @a) = @_;
	eval { $cb->(@a); 1 } or $log && $log->error("audio time-machine: $@");
}

# Lyrion's @INC, a path a line, for the helper to load Lyrion's modules (JSON::XS, DBD::SQLite, Audio::Scan) from.
sub _incFile {
	my $f = catfile(cacheDir(), 'inc.txt');
	open(my $fh, '>', "$f.tmp") or return undef;
	print $fh map { "$_\n" } grep { defined $_ && !ref $_ && !/[\r\n]/ } @INC;
	close $fh or return undef;
	rename "$f.tmp", $f or return undef;
	return $f;
}

sub run {
	my $o = shift;
	my $name = $o->{name};
	cancel($name);
	my $fail = sub {
		my $why = shift;
		$log->warn("audio time-machine: $why") if $log;
		Slim::Utils::Timers::setTimer(undef, Time::HiRes::time(), sub { _call($o->{cb}, undef, $why) });
		return 0;
	};
	return $fail->("Lyrion's perl can't start helper programs here") unless canRun();
	my $script = catfile($BIN, $o->{script});
	return $fail->("$o->{script} is missing") unless -f $script;
	my $inc = _incFile() or return $fail->("can't write to " . cacheDir());
	unlink $o->{out};
	my @args = ($^X, $script, '--inc-file', $inc, @{ $o->{args} || [] }, '--quiet', 1);
	my $p = eval { require Proc::Background; $^O eq 'MSWin32' ? Proc::Background->new(join ' ', map { qq{"$_"} } @args) : Proc::Background->new(@args) };
	return $fail->("$o->{script} did not start: " . ($@ || 'no process')) unless $p;
	my $job = $jobs{$name} = { proc => $p, started => time(), seen => time(), mtime => 0 };
	my $look; $look = sub {
		return if Plugins::AudioTimeMachine::Nested::later($look, LOOK);
		unless ($jobs{$name} && $jobs{$name} == $job) { undef $look; return }   # cancelled, or started again
		my $now = time();
		if ($p->alive) {
			if ($o->{watch}) { my $m = (stat $o->{watch})[9]; if ($m && $m != $job->{mtime}) { $job->{mtime} = $m; $job->{seen} = $now } }
			my $why = $o->{limit} && $now - $job->{started} > $o->{limit} ? "took longer than $o->{limit} s"
				: $o->{stall} && $now - $job->{seen} > $o->{stall} ? "did nothing for $o->{stall} s" : undef;
			return Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + LOOK, $look) unless $why;
			cancel($name);
			undef $look;
			$log->warn("audio time-machine: $o->{script} $why: stopped") if $log;
			return _call($o->{cb}, undef, "$o->{script} $why");
		}
		delete $jobs{$name};
		undef $look;
		my $d = _load($o->{out});
		return _call($o->{cb}, $d, undef) if $d;
		$log->warn("audio time-machine: $o->{script} ended without an answer") if $log;
		_call($o->{cb}, undef, "$o->{script} ended without an answer");
	};
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + LOOK, $look);
	return 1;
}

sub resolve {
	my ($id, $job, $cb) = @_;
	(my $safe = $id) =~ s/[^A-Za-z0-9]+/_/g;
	my $dir = cacheDir();
	my %j = (index_db => indexFile(), cache_dir => $dir, %$job, client_id => $id);
	my $jobFile = catfile($dir, "resolve-$safe.job.json");
	my $out = catfile($dir, "resolve-$safe.json");
	my $ok = open(my $fh, '>:raw', $jobFile);
	if ($ok) { print $fh $json->encode(\%j); $ok = close $fh }
	unless ($ok) {
		Slim::Utils::Timers::setTimer(undef, Time::HiRes::time(), sub { _call($cb, undef, "can't write to $dir") });
		return 0;
	}
	return run({ name => "resolve:$id", script => 'tm_resolver.pl', args => ['--job-file', $jobFile, '--out-file', $out], out => $out, limit => 90,
		cb => sub { unlink $jobFile; $cb->(@_) } });
}

sub index {
	my ($cb, %o) = @_;
	my $lms = lmsDb();
	my $status = statusFile();
	my $done = sub {
		my ($s, $why) = @_;
		unless ($s && ($s->{status} // '') eq 'ok') {
			$why ||= $s && $s->{error} ? $s->{error} : 'the indexer ended without finishing';
			$s = { status => 'error', error => $why, at => time() };
			if (open(my $fh, '>:raw', "$status.tmp")) { print $fh $json->encode($s); close $fh; rename "$status.tmp", $status }
		}
		$cb->($s, $s->{status} eq 'ok' ? undef : $why);
	};
	unless ($lms) {
		Slim::Utils::Timers::setTimer(undef, Time::HiRes::time(), sub { _call($done, undef, "Lyrion's library isn't an SQLite database this plugin can read") });
		return 0;
	}
	my @args = ('--lms-db', $lms, '--index-db', indexFile(), '--status-file', $status, '--musicbrainz', $o{musicbrainz} ? 1 : 0);
	push @args, '--mb-max', $o{mb_max} if $o{mb_max};
	push @args, '--mb-secs', $o{mb_secs} if $o{mb_secs};
	push @args, '--ua', $o{ua} if $o{ua};
	push @args, '--found-file', foundFile(), '--ask-file', askFile();
	# no limit in all (a big library's files take long); stopped when the status file goes 15 minutes unchanged
	return run({ name => 'index', script => 'tm_db_indexer.pl', args => \@args, out => $status, watch => $status, stall => 900, cb => $done });
}

sub catalog {
	my ($mode, $cb, %o) = @_;
	my $lms = lmsDb();
	unless ($lms) {
		Slim::Utils::Timers::setTimer(undef, Time::HiRes::time(), sub { _call($cb, undef, "Lyrion's library isn't an SQLite database this plugin can read") });
		return 0;
	}
	my $status = catfile(cacheDir(), "catalog-$mode.json");
	my $secs = $o{secs} || 1200;
	my @args = ('--lms-db', $lms, '--catalog-db', catalogFile(), '--status-file', $status, '--mode', $mode, '--ask-file', catalogAskFile(),
		'--mai-file', catalogMaiFile(), '--own', $o{own} ? 1 : 0, '--similar', $o{similar} ? 1 : 0, '--secs', $secs);
	push @args, '--ua', $o{ua} if $o{ua};
	return run({ name => 'catalog', script => 'tm_catalog.pl', args => \@args, out => $status, watch => $status, stall => 600, limit => $secs + 600,
		cb => sub { my ($s, $why) = @_; ($s && ($s->{status} // '') eq 'ok') ? $cb->($s) : $cb->(undef, $why || ($s && $s->{error}) || 'the catalog builder ended without finishing') } });
}

1;

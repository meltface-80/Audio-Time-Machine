use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use File::Temp qw(tempdir);
use File::Spec::Functions qw(catfile);
use Time::HiRes ();

plan skip_all => 'Proc::Background, DBD::SQLite and JSON::XS are needed' unless eval { require Proc::Background; require DBD::SQLite; require JSON::XS; 1 };
require Index;
require LmsDb;
require Plugins::AudioTimeMachine::HelperManager;
my $H = 'Plugins::AudioTimeMachine::HelperManager';

# Lyrion's timers, run as they come due, until [cond] or [secs] have passed.
sub waitFor {
	my ($cond, $secs) = @_;
	my $until = Time::HiRes::time() + ($secs || 20);
	until ($cond->() || Time::HiRes::time() > $until) {
		@Stubs::TIMERS = sort { $a->{at} <=> $b->{at} } @Stubs::TIMERS;
		if (@Stubs::TIMERS && $Stubs::TIMERS[0]{at} <= Time::HiRes::time()) { Stubs::runOne() } else { Time::HiRes::sleep(0.05) }
	}
	return $cond->();
}

my $cache = tempdir(CLEANUP => 1);
$Stubs::PREFS{'server:cachedir'} = $cache;
is($H->can('cacheDir')->(), catfile($cache, 'AudioTimeMachine'), 'its files in a folder of Lyrion\'s cache');
ok($H->can('canRun')->(), 'perl can start the helpers here');

# The resolver, as a player asks for it; its answer read from its file, nothing written to Lyrion's STDOUT.
Index::make($H->can('indexFile')->(), [
	[1, 1, 'Alpha', 'One', 'Song A', 1973, 12, 10, 1, 'Rock'],
	[2, 2, 'Beta', 'Two', 'Song B', 1984, 12, 10, 1, 'Pop'],
	[3, 3, 'Gamma', 'Three', 'Song C', 1984, 6, 1, 1, 'Pop'],
]);
open(my $saved, '>&', \*STDOUT) or die;
open(STDOUT, '>', "$cache/stdout.txt") or die;
my ($got, $why, $calls);
ok($H->can('resolve')->('00:04:20:aa:bb:cc', { mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'tracks', epoch_id => 7 },
	sub { ($got, $why) = @_; $calls++ }), 'the resolver started');
ok($H->can('running')->('resolve:00:04:20:aa:bb:cc'), '...and running');
waitFor(sub { $calls });
open(STDOUT, '>&', $saved) or die;
is($why, undef, 'it answered');
is_deeply([ sort map { $_->{track_id} } grep { $_->{track_id} } @{ $got->{items} || [] } ], [1, 2], 'with the tracks of the day');
is_deeply([ @$got{qw(client_id epoch_id)} ], ['00:04:20:aa:bb:cc', 7], 'for the player and epoch asked');
ok(!$H->can('running')->('resolve:00:04:20:aa:bb:cc'), 'no longer running');
ok(!-e catfile($H->can('cacheDir')->(), 'resolve-00_04_20_aa_bb_cc.job.json'), 'its job file removed');
is(-s "$cache/stdout.txt", 0, 'nothing written to Lyrion\'s STDOUT');

# Watchdogs, cancelling, and programs that fail: stand-in programs in a bin folder of the test's own.
my $bin = tempdir(CLEANUP => 1);
local $Plugins::AudioTimeMachine::HelperManager::BIN = $bin;
sub script { my ($name, $body) = @_; open(my $fh, '>', "$bin/$name") or die; print $fh $body; close $fh }
script('slow.pl', 'my %o = @ARGV; if ($o{"--pid"}) { open(my $f, ">", $o{"--pid"}); print $f $$; close $f } sleep 30;');
sub pidIn { my $f = shift; waitFor(sub { -s $f }, 5); open(my $fh, '<', $f) or return 0; my $p = <$fh>; close $fh; $p }
sub alive { my $p = shift; return 0 unless $p; return 0 if -e "/proc/$p/stat" && do { open(my $s, '<', "/proc/$p/stat"); (split ' ', scalar <$s>)[2] eq 'Z' }; kill(0, $p) ? 1 : 0 }
script('fail.pl', 'exit 1;');
script('quick.pl', 'my %o = @ARGV; open(my $f, ">", $o{"--out"}); print $f qq({"ok":1}); close $f;');
script('busy.pl', 'my %o = @ARGV; for (1 .. 300) { open(my $f, ">", $o{"--watch"}); print $f $_; close $f; utime time + $_, time + $_, $o{"--watch"}; select(undef, undef, undef, 0.1) }');

my @answers;
my $cb = sub { push @answers, [@_] };
my $t0 = time();
$H->can('run')->({ name => 'w', script => 'slow.pl', args => ['--pid', "$cache/w.pid"], out => "$cache/w.json", limit => 1, cb => $cb });
my $wpid = pidIn("$cache/w.pid");
ok(waitFor(sub { @answers }, 10), 'a program over its time limit...');
like($answers[0][1], qr/^slow\.pl took longer than 1 s$/, '...is stopped, and the reason given');
ok(time() - $t0 < 10, '...long before it would have ended');
ok(!$H->can('running')->('w') && $wpid && !alive($wpid), '...and no longer running');

@answers = ();
$H->can('run')->({ name => 's', script => 'slow.pl', out => "$cache/s.json", watch => "$cache/s.status", stall => 1, cb => $cb });
ok(waitFor(sub { @answers }, 10), 'a program that does nothing for too long...');
like($answers[0][1], qr/did nothing for 1 s/, '...is stopped');

@answers = ();
$H->can('run')->({ name => 'b', script => 'busy.pl', args => ['--watch', "$cache/b.status"], out => "$cache/b.json", watch => "$cache/b.status", stall => 2, cb => $cb });
waitFor(sub { @answers }, 4);
is(scalar @answers, 0, 'a program at work is left to work');
ok($H->can('cancel')->('b'), 'and can be cancelled');
waitFor(sub { @answers }, 2);
is(scalar @answers, 0, 'a cancelled program never answers');

@answers = ();
$H->can('run')->({ name => 'f', script => 'fail.pl', out => "$cache/f.json", cb => $cb });
waitFor(sub { @answers });
is_deeply($answers[0], [undef, 'fail.pl ended without an answer'], 'a program that ends without an answer');

@answers = ();
$H->can('run')->({ name => 'x', script => 'slow.pl', args => ['--pid', "$cache/x.pid"], out => "$cache/x.json", cb => sub { push @answers, ['first'] } });
my $xpid = pidIn("$cache/x.pid");
$H->can('run')->({ name => 'x', script => 'quick.pl', args => ['--out', "$cache/x.json"], out => "$cache/x.json", cb => sub { push @answers, ['second', @_] } });
waitFor(sub { @answers });
waitFor(sub { 0 }, 1);
is_deeply(\@answers, [['second', { ok => 1 }, undef]], 'started again under its name: only the second answers');
ok($xpid && !alive($xpid), '...the first stopped');

@answers = ();
is($H->can('run')->({ name => 'm', script => 'missing.pl', out => "$cache/m.json", cb => $cb }), 0, 'a missing program');
waitFor(sub { @answers });
is($answers[0][1], 'missing.pl is missing', '...says so, on a timer');
{
	local $^X = '/opt/lyrion/LyrionMusicServer.exe';
	@answers = ();
	is($H->can('run')->({ name => 'e', script => 'quick.pl', out => "$cache/e.json", cb => $cb }), 0, 'never with a packed executable for perl');
	waitFor(sub { @answers });
	like($answers[0][1], qr/can't start helper programs/, '...and says so');
}

# The indexer, from Lyrion's library.db.
local $Plugins::AudioTimeMachine::HelperManager::BIN = "$FindBin::Bin/../AudioTimeMachine/bin";
my ($status, $swhy, $sn);
$H->can('index')->(sub { ($status, $swhy) = @_; $sn++ });
waitFor(sub { $sn });
like($swhy, qr/isn't an SQLite database/, 'no library.db: the indexer says why');
my $st = do { open(my $f, '<', $H->can('statusFile')->()) or die; local $/; JSON::XS->new->decode(<$f>) };
is($st->{status}, 'error', '...in its status file');

my $lib = tempdir(CLEANUP => 1);
LmsDb::make($lib);
$Stubs::PREFS{'server:librarycachedir'} = $lib;
($status, $swhy, $sn) = ();
ok($H->can('index')->(sub { ($status, $swhy) = @_; $sn++ }), 'the indexer started');
waitFor(sub { $sn }, 60);
is($status->{status}, 'ok', 'the index built') or diag explain [$status, $swhy];
ok(-s $H->can('indexFile')->(), '...into the plugin\'s folder');
done_testing;

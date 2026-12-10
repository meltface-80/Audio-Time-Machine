use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use Plugins::AudioTimeMachine::PlayerState;
use Plugins::AudioTimeMachine::HelperManager;

my $P = 'Plugins::AudioTimeMachine::PlayerState';
my ($a, $b) = (Stubs::Client->new('aa:aa'), Stubs::Client->new('bb:bb'));

# The helper stood in for: what it was asked, and its answer given by the test.
my (@asked, @cancelled);
no warnings 'redefine';
*Plugins::AudioTimeMachine::HelperManager::resolve = sub { push @asked, { id => $_[0], job => $_[1], cb => $_[2] }; 1 };
*Plugins::AudioTimeMachine::HelperManager::cancel = sub { push @cancelled, $_[0]; 1 };
use warnings 'redefine';
my $answer = sub { my ($n, %m) = @_; my $q = $asked[$n]; $q->{cb}->({ client_id => $q->{id}, epoch_id => $q->{job}{epoch_id}, items => [], %m }) };

# Epochs: each start its own; a player's state its own.
my $e1 = $P->can('begin')->($a, 'on_this_day', { target_date => '2026-12-10' });
my $e2 = $P->can('begin')->($b, 'drift', { start_date => '1973-12-10' });
isnt($e1, $e2, 'each start its own epoch');
is($P->can('get')->($a)->{mode}, 'on_this_day', 'each player its own mode');
ok($P->can('current')->($a, { client_id => 'aa:aa', epoch_id => $e1 }), 'an answer for the epoch is current');
ok(!$P->can('current')->($a, { client_id => 'bb:bb', epoch_id => $e1 }), '...not one for another player');

# Resolving: one helper a player; an answer from an older start dropped.
my @got;
my $cb = sub { push @got, [@_] };
$P->can('played')->($a, 11, 12, 11, 'x');
ok($P->can('resolve')->($a, { mode => 'on_this_day' }, $cb), 'the resolver asked');
is_deeply([ $asked[0]{job}{epoch_id}, $asked[0]{job}{exclude_ids} ], [$e1, [11, 12]], '...with the epoch, and the tracks played (once each)');
is($P->can('resolve')->($a, { mode => 'on_this_day' }, $cb), 0, 'never a second helper while one is choosing');
is(scalar @asked, 1, '...nothing asked');
ok($P->can('resolve')->($b, { mode => 'drift' }, $cb), 'another player has its own');
$answer->(0, items => [{ track_id => 5 }]);
is_deeply(\@got, [[{ client_id => 'aa:aa', epoch_id => $e1, items => [{ track_id => 5 }] }]], 'the answer delivered');
ok(!$P->can('get')->($a)->{is_resolving}, '...and the player free to ask again');

@got = ();
$P->can('resolve')->($a, { mode => 'on_this_day' }, $cb);
my $e3 = $P->can('begin')->($a, 'drift', { start_date => '1990-01-01' });
is($cancelled[-1], 'resolve:aa:aa', 'a new start stops the helper still choosing');
$answer->(2);
is_deeply(\@got, [], 'an answer for the older start is dropped');
ok($P->can('resolve')->($a, { mode => 'drift' }, $cb), 'the new start asks at once');
is_deeply($asked[3]{job}{exclude_ids}, [], '...with the tracks played afresh');
$asked[3]{cb}->({ client_id => 'aa:aa', epoch_id => $e1, items => [] });
like($got[0][1], qr/another player or start/, 'an answer naming another epoch is refused');
@got = ();
$P->can('resolve')->($a, { mode => 'drift' }, $cb);
$asked[4]{cb}->(undef, 'tm_resolver.pl took longer than 90 s');
is_deeply(\@got, [[undef, 'tm_resolver.pl took longer than 90 s']], 'a failure in this start told');
@got = ();
$P->can('resolve')->($a, { mode => 'drift' }, $cb);
$P->can('stop')->($a);
$answer->(5);
is_deeply(\@got, [], 'stopped: the answer dropped');
is($P->can('resolve')->($a, { mode => 'drift' }, $cb), 0, '...and nothing asked while stopped');
$P->can('begin')->($a, 'drift', {});
$P->can('resolve')->($a, { mode => 'drift' }, $cb);
$P->can('forget')->($a);
$answer->(6);
is_deeply(\@got, [], 'a player forgotten: the answer dropped');

# The plugin's own playlist changes.
ok(!$P->can('ignoring')->($b), 'playlist events answered');
$P->can('quiet')->($b);
ok($P->can('ignoring')->($b), 'not while the plugin changes the playlist itself');
ok(!$P->can('ignoring')->($a), '...on that player alone');
$P->can('get')->($b)->{ignore_until} = time() - 1;
ok(!$P->can('ignoring')->($b), '...and only for a moment');

# Tracks played: kept once, the last 2000.
$P->can('begin')->($b, 'drift', {});
$P->can('played')->($b, 1 .. 2100, 2050);
my $pl = $P->can('get')->($b)->{played};
is_deeply([ scalar @$pl, $pl->[0], $pl->[-1] ], [2000, 101, 2100], 'the last 2000 kept, each once');
$P->can('played')->($b, 1);
is($P->can('get')->($b)->{played}[-1], 1, 'one let go may be kept again');

# Drift's clock: only while playing; a long gap counts as two minutes.
$P->can('begin')->($b, 'drift', { start_date => '1973-12-10', rate => 'week' });
$P->can('tick')->($b, 1, 1000);
is($P->can('tick')->($b, 1, 1030), 30, 'time played counted');
is($P->can('tick')->($b, 0, 1060), 30, 'paused: not counted');
is($P->can('tick')->($b, 1, 2000), 30, '...nor the pause after it');
is($P->can('tick')->($b, 1, 9000), 150, 'a long gap (the server slept) counts as two minutes');
$P->can('get')->($b)->{drift_elapsed_secs} = 3600;
is($P->can('driftDate')->($b), '1973-12-17', 'a week an hour');
$P->can('get')->($b)->{params}{rate} = 'month';
$P->can('get')->($b)->{drift_elapsed_secs} = 5400;
is($P->can('driftDate')->($b), '1974-01-25', 'a month an hour (and half of January)');
$P->can('get')->($b)->{params}{rate} = 'year';
$P->can('get')->($b)->{drift_elapsed_secs} = 3600;
is($P->can('driftDate')->($b), '1974-12-10', 'a year an hour');
$P->can('get')->($b)->{drift_elapsed_secs} = 0;
is($P->can('driftDate')->($b), '1973-12-10', 'where it started, before anything played');

# Refilling: at the low watermark, never while a helper chooses.
ok(!$P->can('needsMore')->($b, 4), 'enough queued');
ok($P->can('needsMore')->($b, 3), 'three left: more wanted');
$P->can('resolve')->($b, { mode => 'drift' }, $cb);
ok(!$P->can('needsMore')->($b, 0), '...but not while choosing');
$P->can('stop')->($b);
ok(!$P->can('needsMore')->($b, 0), 'nor when stopped');
done_testing;

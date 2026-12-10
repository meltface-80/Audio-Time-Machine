package Plugins::AudioTimeMachine::PlayerState;

# EVERY PLAYER'S OWN STATE (spec v2 §2.3), on Lyrion's thread. A start bumps the player's epoch_id; an answer from a
# helper carries the epoch it was asked for and is dropped when the player has been started again since. is_resolving
# stops a second helper for the same player. The plugin's own playlist changes are made while the player is "quiet",
# so its own playlist hooks never answer them. Drift's clock moves only while the player plays.
#   get($client)                    the player's state (made on first use)
#   ids()                           the players with a state
#   begin($client, $mode, \%params) a new start: epoch_id bumped, a helper still choosing for the player stopped, the
#                                   tracks played and the drift clock started afresh. The new epoch_id
#   stop($client)                   the player no longer plays a mode of this plugin (epoch_id bumped)
#   resolve($client, \%job, $cb)    the resolver asked for the current epoch, avoiding the tracks played: [cb]->(
#                                   $manifest) when it answers this epoch, [cb]->(undef, $why) when it failed in it;
#                                   never for an older epoch. 0 (and nothing asked) while a helper is still choosing
#   current($client, $manifest)     1 when [manifest] answers the player's current epoch
#   quiet($client [, $secs])        the player's playlist events ignored for [secs] (2): the plugin's own changes
#   ignoring($client)               1 while they are
#   played($client, @ids)           tracks never chosen again in this start (the last 2000 kept): library ids, and
#                                   songs from a streaming service as songKey()s, the catalog's albums as
#                                   CatalogPick::albumKey()s
#   songKey($artist, $title)        a song's key, as the resolver avoids it
#   tick($client, $playing [, $now])   the drift clock moved on by the time played since the last tick (a gap over
#                                   MAXGAP, as after the server slept, counts as MAXGAP)
#   driftDate($client)              the date Drift has reached: its start date moved on by [rate] an hour played
#                                   (rate: week, month or year)
#   needsMore($client, $left)       1 when only [left] tracks are queued after the one playing, that is LOW or fewer,
#                                   and no helper is choosing

use strict;
use warnings;
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::HelperManager;

use constant LOW    => 3;
use constant KEEP   => 2000;
use constant MAXGAP => 120;

my %STATE;
my $epochs = 0;   # one count for all players, so an epoch is never reused, even by a player forgotten and back

sub get {
	my $id = ref $_[0] ? $_[0]->id : $_[0];
	return $STATE{$id} ||= { id => $id, mode => '', epoch_id => 0, is_resolving => 0, ignore_until => 0, played => [], seen => {},
		drift_elapsed_secs => 0, last_tick => undef };
}

sub ids { sort keys %STATE }

sub forget { delete $STATE{ ref $_[0] ? $_[0]->id : $_[0] } }

sub begin {
	my ($client, $mode, $params) = @_;
	my $s = get($client);
	Plugins::AudioTimeMachine::HelperManager::cancel("resolve:$s->{id}");
	%$s = (%$s, mode => $mode, params => { %{ $params || {} } }, epoch_id => ++$epochs, is_resolving => 0,
		played => [], seen => {}, drift_elapsed_secs => 0, last_tick => undef, texts => {}, labels => {}, target_date => undef);
	return $s->{epoch_id};
}

sub stop {
	my $s = get(shift);
	Plugins::AudioTimeMachine::HelperManager::cancel("resolve:$s->{id}");
	@$s{qw(mode epoch_id is_resolving last_tick)} = ('', ++$epochs, 0, undef);
}

sub current {
	my ($client, $m) = @_;
	my $s = get($client);
	return ref $m eq 'HASH' && $s->{mode} && ($m->{client_id} // '') eq $s->{id} && ($m->{epoch_id} // -1) == $s->{epoch_id} ? 1 : 0;
}

sub resolve {
	my ($client, $job, $cb) = @_;
	my $s = get($client);
	return 0 if $s->{is_resolving} || !$s->{mode};
	$s->{is_resolving} = 1;
	my $epoch = $s->{epoch_id};
	my %j = (%$job, epoch_id => $epoch, exclude_ids => [ grep { /^\d+$/ } @{ $s->{played} } ],
		exclude_songs => [ grep { /^[sa]:/ } @{ $s->{played} } ]);
	Plugins::AudioTimeMachine::HelperManager::resolve($s->{id}, \%j, sub {
		my ($m, $why) = @_;
		# started again, stopped or forgotten since: the answer is dropped
		return unless $s->{epoch_id} == $epoch && ($STATE{ $s->{id} } // 0) == $s;
		$s->{is_resolving} = 0;
		return $cb->(undef, $why || 'no answer') unless $m;
		return $cb->(undef, "an answer for another player or start") unless current($client, $m);
		$cb->($m);
	});
	return 1;
}

sub quiet {
	my ($client, $secs) = @_;
	my $s = get($client);
	my $until = time() + ($secs // 2);
	$s->{ignore_until} = $until if $until > $s->{ignore_until};
}
sub ignoring { get(shift)->{ignore_until} >= time() ? 1 : 0 }

sub played {
	my ($client, @ids) = @_;
	my $s = get($client);
	for (grep { defined && /^(?:\d+|[sa]:.+)$/s && !$s->{seen}{$_}++ } @ids) { push @{ $s->{played} }, $_ }
	delete $s->{seen}{ shift @{ $s->{played} } } while @{ $s->{played} } > KEEP;
}

sub songKey { 's:' . lc(($_[0] // '') . "\t" . ($_[1] // '')) }

sub tick {
	my ($client, $playing, $now) = @_;
	my $s = get($client);
	$now //= time();
	if ($playing && defined $s->{last_tick}) {
		my $gap = $now - $s->{last_tick};
		$s->{drift_elapsed_secs} += $gap > MAXGAP ? MAXGAP : $gap if $gap > 0;
	}
	$s->{last_tick} = $playing ? $now : undef;
	return $s->{drift_elapsed_secs};
}

sub driftDate {
	my $s = get(shift);
	my $p = $s->{params} || {};
	my $start = $p->{start_date} or return undef;
	my $h = $s->{drift_elapsed_secs} / 3600;
	my $rate = $p->{rate} || 'week';
	return Plugins::AudioTimeMachine::Dates::addDays($start, int($h * 7)) if $rate eq 'week';
	my $months = $rate eq 'year' ? $h * 12 : $h;
	my $whole = int($months);
	my $d = Plugins::AudioTimeMachine::Dates::addMonths($start, $whole);
	my ($y, $m) = split /-/, $d;
	return Plugins::AudioTimeMachine::Dates::addDays($d, int(($months - $whole) * Plugins::AudioTimeMachine::Dates::daysIn($y, $m)));
}

sub needsMore {
	my ($client, $left) = @_;
	my $s = get($client);
	return $s->{mode} && !$s->{is_resolving} && ($left // 0) <= LOW ? 1 : 0;
}

1;

package Plugins::AudioTimeMachine::Commands;

# THE PLUGIN'S COMMANDS (spec v2 §4.2, v1 §6.2), for Lyrion's CLI and JSON-RPC, and so for its menus, Material and
# controllers. A command that plays needs a player; it starts the helper and answers at once (with the start's epoch_id).
#   audiotimemachine otd_play [date:YYYY-MM-DD] [unit:tracks|albums]       On This Day (today, or [date]'s day)
#   audiotimemachine drift_play [start_date:YYYY-MM-DD] [rate:week|month|year]   Time-Travel Drift
#   audiotimemachine start [date:YYYY-MM-DD] [region:UK|US]                the chart for a date
#   audiotimemachine random [decade:1960s] [region:UK|US]                  the chart for a random day of a decade
#   audiotimemachine station station:pirate_60s|radio_70s|fm_80s|radio_90s|radio_00s [date:YYYY-MM-DD]
#   audiotimemachine otd_pin | drift_pin                                    pinned to Home (a favourite, and the Home
#                                                                          menu of controllers), or unpinned: pinned 0|1
#   audiotimemachine stop                                                  the player leaves its mode
#   audiotimemachine status                                                the player's mode, date, Drift's rate and
#                                                                          date, tracks queued; the date index's state
#   audiotimemachine reindex                                               the date index built again now

use strict;
use warnings;
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::Indexing;
use Plugins::AudioTimeMachine::Pick;
use Plugins::AudioTimeMachine::Pins;
use Plugins::AudioTimeMachine::Player;
use Plugins::AudioTimeMachine::PlayerState;

my %PLAYS = map { $_ => 1 } qw(otd_play drift_play start random station stop);

sub init {
	#                                                      client, query, tags, function
	Slim::Control::Request::addDispatch(['audiotimemachine', '_cmd'], [0, 0, 1, \&cli]);
}

sub _date {
	my $d = shift;
	return undef unless defined $d && $d =~ /^(\d{4})-(\d{2})-(\d{2})$/;
	return Plugins::AudioTimeMachine::Dates::valid($1, $2, $3) ? $d : undef;
}

# A day of [decade] (1960s, 1960 or 60s), never later than a week ago; any decade from the 1960s when none is given.
sub randomDate {
	my $decade = shift;
	my ($y0) = ($decade // '') =~ /^(\d{2,4})s?$/;
	$y0 = 1900 + $y0 if defined $y0 && $y0 < 100;
	$y0 = 1960 + 10 * int(rand 6) unless defined $y0 && $y0 % 10 == 0;
	my $latest = Plugins::AudioTimeMachine::Dates::addDays(Plugins::AudioTimeMachine::Dates::today(), -7);
	for (1 .. 20) {
		my ($y, $m) = ($y0 + int(rand 10), 1 + int(rand 12));
		my $d = sprintf('%04d-%02d-%02d', $y, $m, 1 + int(rand Plugins::AudioTimeMachine::Dates::daysIn($y, $m)));
		return $d if $d le $latest;
	}
	return $latest;
}

sub cli {
	my $r = shift;
	my $cmd = $r->getParam('_cmd') // '';
	my $client = $r->client;
	if ($PLAYS{$cmd} && !$client) { return $r->setStatusBadParams }
	my %p;
	if ($cmd eq 'otd_play') {
		$p{date} = _date($r->getParam('date')) if defined $r->getParam('date');
		my $unit = $r->getParam('unit');
		$p{unit} = $unit if defined $unit && $unit =~ /^(?:tracks|albums)$/;
		return $r->setStatusBadParams if defined $r->getParam('date') && !$p{date};
		return _play($r, $client, 'on_this_day', \%p);
	}
	if ($cmd eq 'drift_play') {
		$p{start_date} = _date($r->getParam('start_date')) if defined $r->getParam('start_date');
		return $r->setStatusBadParams if defined $r->getParam('start_date') && !$p{start_date};
		my $rate = $r->getParam('rate');
		return $r->setStatusBadParams if defined $rate && $rate !~ /^(?:week|month|year)$/;
		$p{rate} = $rate if $rate;
		return _play($r, $client, 'drift', \%p);
	}
	if ($cmd eq 'start' || $cmd eq 'random') {
		my $region = uc($r->getParam('region') // '');
		return $r->setStatusBadParams if length $region && $region !~ /^(?:UK|US)$/;
		$p{region} = $region if $region;
		$p{date} = $cmd eq 'random' ? randomDate($r->getParam('decade')) : _date($r->getParam('date') // Plugins::AudioTimeMachine::Dates::today());
		return $r->setStatusBadParams unless $p{date};
		return _play($r, $client, 'chart', \%p);
	}
	if ($cmd eq 'station') {
		my $st = $r->getParam('station') // '';
		return $r->setStatusBadParams unless $Plugins::AudioTimeMachine::Pick::STATIONS{$st};
		$p{station} = $st;
		$p{date} = _date($r->getParam('date')) if defined $r->getParam('date');
		return _play($r, $client, 'station', \%p);
	}
	if ($cmd eq 'otd_pin' || $cmd eq 'drift_pin') {
		$r->addResult(pinned => Plugins::AudioTimeMachine::Pins::toggle($client, $cmd eq 'otd_pin' ? 'otd' : 'drift') ? 1 : 0);
		return $r->setStatusDone;
	}
	if ($cmd eq 'stop') { Plugins::AudioTimeMachine::Player::stop($client); return $r->setStatusDone }
	if ($cmd eq 'reindex') { $r->addResult(started => Plugins::AudioTimeMachine::Indexing::start() ? 1 : 0); return $r->setStatusDone }
	if ($cmd eq 'status') { return _status($r, $client) }
	$r->setStatusBadDispatch;
}

sub _play {
	my ($r, $client, $mode, $p) = @_;
	Plugins::AudioTimeMachine::Player::start($client, $mode, $p);
	my $s = Plugins::AudioTimeMachine::PlayerState::get($client->can('master') ? ($client->master || $client) : $client);
	$r->addResult(mode => $mode);
	$r->addResult(epoch_id => $s->{epoch_id});
	$r->setStatusDone;
}

sub _status {
	my ($r, $client) = @_;
	if ($client) {
		$client = $client->master || $client if $client->can('master');
		my $s = Plugins::AudioTimeMachine::PlayerState::get($client);
		$r->addResult(mode => $s->{mode});
		$r->addResult(epoch_id => $s->{epoch_id});
		$r->addResult(resolving => $s->{is_resolving} ? 1 : 0);
		$r->addResult(target_date => $s->{target_date}) if $s->{target_date};
		if ($s->{mode} eq 'drift') {
			$r->addResult(drift_date => Plugins::AudioTimeMachine::PlayerState::driftDate($client));
			$r->addResult(drift_rate => $s->{params}{rate});
			$r->addResult(drift_elapsed_secs => int $s->{drift_elapsed_secs});
		}
		my $left = eval { Slim::Player::Playlist::count($client) - 1 - (Slim::Player::Source::playingSongIndex($client) // 0) };
		$r->addResult(queue => $left < 0 ? 0 : $left) if defined $left;
	}
	my $ix = Plugins::AudioTimeMachine::Indexing::status();
	$r->addResult("index_$_" => $ix->{$_}) for grep { defined $ix->{$_} && !ref $ix->{$_} } qw(status phase done total indexed_tracks exact_dates exact_pct error built_at);
	$r->setStatusDone;
}

1;

package Plugins::AudioTimeMachine::Player;

# PLAYING WHAT A HELPER CHOSE, on Lyrion's thread (spec v2 §1, §3.1). A start asks the resolver (PlayerState.pm keeps
# it to one helper a player and drops an answer from an older start), then loads its answer: the library's tracks by
# id in the order given, a spoken bumper as its file, and a bumper with no voice shown on the player's screen when the
# track after it starts. The plugin's own playlist changes carry its source and are made while the player is quiet,
# so they never end the mode; anything else that replaces the playlist does. Drift's clock moves every 30 s while the
# player plays, and when three or fewer tracks are left after the one playing, the next few for the date it has
# reached are added. With an era sound chosen (experimental), tracks are queued as timemachine://track/ URLs that
# ProtocolHandler.pm streams through SoX.
#   init($log)
#   start($client, $mode, \%params, $cb)   [cb]->($manifest) once loaded, [cb]->(undef, $why) when nothing could be
#                                          (also shown on the player)
#   stop($client)

use strict;
use warnings;
use Time::HiRes ();
use Slim::Utils::Timers;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Nested;
use Plugins::AudioTimeMachine::PlayerState;
use Plugins::AudioTimeMachine::Pick;
use Plugins::AudioTimeMachine::ProtocolHandler;

use constant SOURCE => 'PLUGIN_AUDIOTIMEMACHINE';
use constant TICK   => 30;
my @ENDS = qw(clear loadtracks playtracks load play loadalbum playalbum);   # playlist commands that end a mode
my $log;

sub init {
	$log = shift;
	Slim::Control::Request::subscribe(\&_event, [['playlist'], ['newsong', @ENDS]]);
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + TICK, \&_tick);
}

sub _master { my $c = shift; $c && $c->can('master') ? ($c->master || $c) : $c }

sub _show {
	my ($client, $text) = @_;
	eval { $client->showBriefly({ line => [ $client->string('PLUGIN_AUDIOTIMEMACHINE'), $text ] }, { duration => 5, scroll => 1 }) };
}

sub start {
	my ($client, $mode, $params, $cb) = @_;
	$client = _master($client) or return;
	my %p = %{ $params || {} };
	if ($mode eq 'drift') {
		my $prefs = Plugins::AudioTimeMachine::Jobs::prefs();
		$p{start_date} ||= $prefs->get('drift_start');
		$p{rate} ||= $prefs->get('drift_rate');
	}
	Plugins::AudioTimeMachine::PlayerState::begin($client, $mode, \%p);
	Plugins::AudioTimeMachine::PlayerState::get($client)->{dsp} = dspFor($mode, \%p);
	my $job = Plugins::AudioTimeMachine::Jobs::build($client, $mode, \%p);
	Plugins::AudioTimeMachine::PlayerState::resolve($client, $job, sub {
		my ($m, $why) = @_;
		my $n = $m ? _load($client, $m->{items}, 0) : 0;
		unless ($n) {
			$why ||= $m && $m->{note} ? $m->{note} : 'nothing to play';
			$log->info("audio time-machine: $mode on " . $client->name . ": $why") if $log;
			Plugins::AudioTimeMachine::PlayerState::stop($client);
			_show($client, ucfirst $why);
			return $cb ? $cb->(undef, $why) : undef;
		}
		my $s = Plugins::AudioTimeMachine::PlayerState::get($client);
		$s->{target_date} = $m->{target_date};
		$s->{found} = $m->{found};
		$cb->($m) if $cb;
	});
}

# The era sound a start plays in: the one chosen, a station's own when "stations" is, else none.
sub dspFor {
	my ($mode, $p) = @_;
	my $want = Plugins::AudioTimeMachine::Jobs::prefs()->get('dsp') || 'none';
	if ($want eq 'stations') {   # only a station has one; looked up one level, so nothing is added
		my $s = $Plugins::AudioTimeMachine::Pick::STATIONS{ $p->{station} // '' };
		$want = $s && $s->{dsp} || 'none';
	}
	return $Plugins::AudioTimeMachine::ProtocolHandler::DSP{$want} ? $want : 'none';
}

sub stop {
	my $client = _master(shift) or return;
	Plugins::AudioTimeMachine::PlayerState::stop($client);
}

sub _exec {
	my ($client, @words) = @_;
	my $r = Slim::Control::Request->new($client->id, [@words]);
	$r->source(SOURCE);
	$r->execute;
}

# [items] into the playlist (added after what is there when [add]): the number of tracks and bumpers loaded.
sub _load {
	my ($client, $items, $add) = @_;
	my $s = Plugins::AudioTimeMachine::PlayerState::get($client);
	my (@ops, $text, @ids);
	for my $it (@{ $items || [] }) {
		if (($it->{type} // '') eq 'track' && ($it->{track_id} // '') =~ /^\d+$/) {
			if (($s->{dsp} // 'none') ne 'none') { push @ops, ['url', Plugins::AudioTimeMachine::ProtocolHandler::trackUrl($it->{track_id}, $s->{dsp})] }
			elsif (@ops && $ops[-1][0] eq 'tracks') { push @{ $ops[-1][1] }, $it->{track_id} } else { push @ops, ['tracks', [ $it->{track_id} ]] }
			push @ids, $it->{track_id};
			$s->{texts}{ $it->{track_id} } = $text if defined $text;
			$s->{labels}{ $it->{track_id} } = $it->{label} if $it->{label};
			undef $text;
		}
		elsif (($it->{type} // '') eq 'interstitial') {
			if ($it->{file} && -f $it->{file}) { push @ops, ['file', $it->{file}] } else { $text = $it->{text} }
		}
	}
	return 0 unless @ids;
	Plugins::AudioTimeMachine::PlayerState::quiet($client, 5);
	my $first = !$add;
	for my $op (@ops) {
		if ($op->[0] eq 'tracks') { _exec($client, 'playlistcontrol', 'cmd:' . ($first ? 'load' : 'add'), 'track_id:' . join(',', @{ $op->[1] })) }
		elsif ($op->[0] eq 'url') { _exec($client, 'playlist', $first ? 'play' : 'add', $op->[1]) }
		else { _exec($client, 'playlist', $first ? 'play' : 'add', Slim::Utils::Misc::fileURLFromPath($op->[1])) }
		$first = 0;
	}
	Plugins::AudioTimeMachine::PlayerState::played($client, @ids);
	return scalar @ops;
}

sub _event {
	my $req = shift;
	my $client = _master($req->client) or return;
	my $s = Plugins::AudioTimeMachine::PlayerState::get($client);
	return unless $s->{mode};
	if ($req->isCommand([['playlist'], ['newsong']])) { return _newsong($client, $s) }
	return if ($req->source // '') eq SOURCE || Plugins::AudioTimeMachine::PlayerState::ignoring($client);
	$log->info('audio time-machine: ' . $client->name . "'s playlist replaced: $s->{mode} ends") if $log;
	Plugins::AudioTimeMachine::PlayerState::stop($client);
}

sub _newsong {
	my ($client, $s) = @_;
	Plugins::AudioTimeMachine::PlayerState::tick($client, 1);
	my $song = eval { Slim::Player::Playlist::song($client) };
	my $id = $song ? eval { $song->id } : undef;
	my $url = $song ? eval { $song->url } // '' : '';
	($id) = Plugins::AudioTimeMachine::ProtocolHandler::trackOf($url) if $url =~ m{^timemachine://track/};
	if (defined $id && defined(my $text = delete $s->{texts}{$id})) { _show($client, $text) }
	return unless $s->{mode} eq 'drift';
	my $left = Slim::Player::Playlist::count($client) - 1 - (Slim::Player::Source::playingSongIndex($client) // 0);
	return unless Plugins::AudioTimeMachine::PlayerState::needsMore($client, $left);
	my $job = Plugins::AudioTimeMachine::Jobs::build($client, 'drift', { limit => Plugins::AudioTimeMachine::Jobs::DRIFT_MORE() });
	Plugins::AudioTimeMachine::PlayerState::resolve($client, $job, sub {
		my ($m, $why) = @_;
		my $n = $m ? _load($client, $m->{items}, 1) : 0;
		if ($n) { $s->{target_date} = $m->{target_date} }
		elsif ($log) { $log->warn('audio time-machine: no more Drift tracks for ' . $client->name . ': ' . ($why || $m->{note} || 'none found')) }
	});
}

# Drift's clock, for every player in Drift.
sub _tick {
	return if Plugins::AudioTimeMachine::Nested::later(\&_tick);
	for my $id (Plugins::AudioTimeMachine::PlayerState::ids()) {
		my $s = Plugins::AudioTimeMachine::PlayerState::get($id);
		next unless $s->{mode} eq 'drift';
		my $client = Slim::Player::Client::getClient($id) or next;
		Plugins::AudioTimeMachine::PlayerState::tick($client, $client->isPlaying ? 1 : 0);
	}
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + TICK, \&_tick);
}

1;

package Plugins::AudioTimeMachine::Player;

# PLAYING WHAT A HELPER CHOSE, on Lyrion's thread (spec v2 §1, §3.1). A start asks the resolver (PlayerState.pm keeps
# it to one helper a player and drops an answer from an older start), then loads its answer: the library's tracks by
# id in the order given, a spoken bumper as its file, and a bumper with no voice shown on the player's screen when the
# track after it starts. Anything that replaces the playlist with what the plugin didn't put there ends the mode; the
# plugin's own changes (they carry its source, and Lyrion's own steps of them leave only what it queued) never do. Drift's clock moves every 30 s while the
# player plays, and when three or fewer tracks are left after the one playing, the next few for the date it has
# reached are added. With an era sound chosen (experimental), tracks are queued as timemachine://track/ URLs that
# ProtocolHandler.pm streams through SoX. A chart song the library hasn't is found on a streaming service (Services.pm)
# and queued in its place, the tracks after it waiting for it so the order is kept.
#   init($log)
#   start($client, $mode, \%params, $cb)   [cb]->($manifest) once loaded, [cb]->(undef, $why) when nothing could be
#                                          (also shown on the player)
#   stop($client)

use strict;
use warnings;
use List::Util ();
use Time::HiRes ();
use Slim::Utils::Timers;
use Plugins::AudioTimeMachine::CatalogPick;
use Plugins::AudioTimeMachine::HelperManager;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Nested;
use Plugins::AudioTimeMachine::PlayerState;
use Plugins::AudioTimeMachine::Pick;
use Plugins::AudioTimeMachine::ProtocolHandler;
use Plugins::AudioTimeMachine::Services;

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
	my $job = _job($client, $mode, \%p);
	Plugins::AudioTimeMachine::PlayerState::resolve($client, $job, sub {
		my ($m, $why) = @_;
		my $answered;
		my $fail = sub {
			my $why = shift;
			$log->warn("audio time-machine: $mode on " . $client->name . ": $why") if $log;
			Plugins::AudioTimeMachine::PlayerState::stop($client);
			_show($client, ucfirst $why);
			$cb->(undef, $why) if $cb && !$answered++;
		};
		# answered when the first of it is queued; when all of it was to be found on services and none was, as if
		# nothing had been chosen
		my $started = sub {
			my $s = Plugins::AudioTimeMachine::PlayerState::get($client);
			$s->{target_date} = $m->{target_date};
			$s->{found} = $m->{found};
			$cb->($m) if $cb && !$answered++;
		};
		my $n = $m ? _load($client, $m->{items}, 0, sub { $fail->('none of it was found on your streaming services') unless $_[0] }, $started) : 0;
		return $fail->($why || ($m && $m->{note}) || 'nothing to play') unless $n;
	});
}

# The resolver's job: with [services] when a streaming service can be asked for what the library hasn't, and then the
# share of what plays that may come from them, the catalog's albums to take (src_own, src_similar) and the catalog.
sub _job {
	my ($client, $mode, $p) = @_;
	my $job = Plugins::AudioTimeMachine::Jobs::build($client, $mode, $p);
	return $job unless Plugins::AudioTimeMachine::Services::available($client);
	my $prefs = Plugins::AudioTimeMachine::Jobs::prefs();
	my $cat = Plugins::AudioTimeMachine::HelperManager::catalogFile();
	@$job{qw(services share src_own src_similar)} = (1, Plugins::AudioTimeMachine::Services::share(), map { $prefs->get("src_$_") // 1 } qw(own similar));
	$job->{catalog_db} = $cat if -s $cat;
	return $job;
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

# [items] into the playlist (added after what is there when [add]), in their order: the library's tracks at once, and
# a song to be found on a streaming service when its service answers (the tracks after it wait for it, so a chart's
# order is kept). [done]->(n) once all are in: the number of tracks queued; [started]->() when the first is. Answers
# how many it will try.
sub _load {
	my ($client, $items, $add, $done, $started) = @_;
	my @todo = grep { my $t = $_->{type} // ''; ($t eq 'track' && ($_->{track_id} // '') =~ /^\d+$/) || $t eq 'interstitial'
		|| ($t eq 'search' && length($_->{title} // '')) } @{ $items || [] };
	my $n = grep { $_->{type} ne 'interstitial' } @todo;
	return 0 unless $n;
	my $s = Plugins::AudioTimeMachine::PlayerState::get($client);
	$s->{feeding} = $s->{epoch_id};
	_feed($client, $s->{epoch_id}, \@todo, { first => !$add, queued => 0, started => $started }, $done);
	return $n;
}

sub _feed {
	my ($client, $epoch, $todo, $st, $done) = @_;
	my $s = Plugins::AudioTimeMachine::PlayerState::get($client);
	return unless $s->{mode} && $s->{epoch_id} == $epoch;   # a new start, or stopped: the rest is dropped
	my @run;
	push @run, shift @$todo while @$todo && $todo->[0]{type} ne 'search';
	_queue($client, $s, \@run, $st) if @run;
	unless (@$todo) { delete $s->{feeding}; return $done ? $done->($st->{queued}) : undef }
	my $want = shift @$todo;
	my $album = ($want->{kind} // '') eq 'album';   # an album of the catalog: one of its tracks, or all ([whole])
	($album ? \&Plugins::AudioTimeMachine::Services::findAlbum : \&Plugins::AudioTimeMachine::Services::find)->($client, $want, sub {
		my ($found, $why) = @_;
		if ($found && $s->{mode} && $s->{epoch_id} == $epoch) {
			my $key = $album ? Plugins::AudioTimeMachine::CatalogPick::albumKey($want->{artist}, $want->{title})
				: Plugins::AudioTimeMachine::PlayerState::songKey($want->{artist}, $want->{title});
			my @t = !$album ? ($found) : $want->{whole} ? @{ $found->{tracks} } : ((List::Util::shuffle(@{ $found->{tracks} }))[0]);
			_queue($client, $s, [ map { { type => 'url', url => $_->{url}, label => $want->{label}, key => $key } } grep { $_ && $_->{url} } @t ], $st);
		}
		elsif ($log && !$found) { $log->info("audio time-machine: $want->{artist} - $want->{title}" . ($album ? ' (album)' : '') . ": $why") }
		_feed($client, $epoch, $todo, $st, $done);
	});
}

# [run] (tracks, bumpers, found songs) queued as they come; a bumper with no voice waits for the track after it.
sub _queue {
	my ($client, $s, $run, $st) = @_;
	my (@ops, @ids);
	for my $it (@$run) {
		my $id = $it->{type} eq 'track' ? $it->{track_id} : $it->{type} eq 'url' ? $it->{url} : undef;
		if ($it->{type} eq 'track') {
			if (($s->{dsp} // 'none') ne 'none') { push @ops, ['url', Plugins::AudioTimeMachine::ProtocolHandler::trackUrl($id, $s->{dsp})] }
			elsif (@ops && $ops[-1][0] eq 'tracks') { push @{ $ops[-1][1] }, $id } else { push @ops, ['tracks', [ $id ]] }
			push @ids, $id;
		}
		elsif ($it->{type} eq 'url') { push @ops, ['url', $id]; push @ids, $it->{key} }
		elsif ($it->{file} && -f $it->{file}) { push @ops, ['file', Slim::Utils::Misc::fileURLFromPath($it->{file})] }
		else { $st->{text} = $it->{text} }
		next unless defined $id;
		$s->{texts}{$id} = delete $st->{text} if defined $st->{text};
		$s->{labels}{$id} = $it->{label} if $it->{label};
	}
	return unless @ops;
	for my $op (@ops) {
		$s->{mine}{ $op->[0] eq 'tracks' ? "id:$_" : "url:$_" } = 1 for $op->[0] eq 'tracks' ? @{ $op->[1] } : $op->[1];
		if ($op->[0] eq 'tracks') { _exec($client, 'playlistcontrol', 'cmd:' . ($st->{first} ? 'load' : 'add'), 'track_id:' . join(',', @{ $op->[1] })) }
		else { _exec($client, 'playlist', $st->{first} ? 'play' : 'add', $op->[1]) }
		$st->{first} = 0;
	}
	$st->{queued} += @ids;
	Plugins::AudioTimeMachine::PlayerState::played($client, @ids);
	(delete $st->{started})->() if $st->{started} && $st->{queued};
}

sub _event {
	my $req = shift;
	my $client = _master($req->client) or return;
	my $s = Plugins::AudioTimeMachine::PlayerState::get($client);
	return unless $s->{mode};
	if ($req->isCommand([['playlist'], ['newsong']])) { return _newsong($client, $s) }
	return if ($req->source // '') eq SOURCE;
	# Lyrion's notice of a shortcut played (playlist play timemachine://drift) comes after the mode it started
	# (overridePlayback): not a replacement (as Random Mix, Lyrion's bug 8652)
	return if Plugins::AudioTimeMachine::ProtocolHandler::parse(_itemUrl($req));
	# Lyrion's own steps of the plugin's changes (playlistcontrol's loadtracks), and its notices of them that come late
	return if _onlyOurs($client, $s);
	$log->info('audio time-machine: ' . $client->name . "'s playlist replaced: $s->{mode} ends") if $log;
	Plugins::AudioTimeMachine::PlayerState::stop($client);
}

# 1 when the playlist holds only what the plugin queued in this start (and shortcuts), and something
sub _onlyOurs {
	my ($client, $s) = @_;
	my $n = eval { Slim::Player::Playlist::count($client) } || 0;
	return 0 unless $n;
	for my $i (0 .. $n - 1) {
		my $t = eval { Slim::Player::Playlist::song($client, $i) } or return 0;
		my $url = eval { $t->url } // '';
		my $id = eval { $t->id };
		next if $s->{mine}{"url:$url"} || (defined $id && $id =~ /^\d+$/ && $s->{mine}{"id:$id"}) || Plugins::AudioTimeMachine::ProtocolHandler::parse($url);
		return 0;
	}
	return 1;
}

# the URL a playlist command was given: a URL, the first of a list (XMLBrowser), or an item or track's
sub _itemUrl {
	my $item = eval { shift->getParam('_item') };
	$item = $item->[0] if ref $item eq 'ARRAY';
	$item = $item->{play} || $item->{url} if ref $item eq 'HASH';
	$item = eval { $item->url } if ref $item && ref $item ne 'HASH';
	return defined $item && !ref $item ? $item : '';
}

sub _newsong {
	my ($client, $s) = @_;
	Plugins::AudioTimeMachine::PlayerState::tick($client, 1);
	my $song = eval { Slim::Player::Playlist::song($client) };
	my $id = $song ? eval { $song->id } : undef;
	my $url = $song ? eval { $song->url } // '' : '';
	($id) = Plugins::AudioTimeMachine::ProtocolHandler::trackOf($url) if $url =~ m{^timemachine://track/};
	my ($text) = grep { defined } map { defined $_ ? delete $s->{texts}{$_} : undef } $id, $url;
	_show($client, $text) if defined $text;
	return unless $s->{mode} eq 'drift';
	return if ($s->{feeding} // -1) == $s->{epoch_id};   # still queuing what was chosen last
	my $left = Slim::Player::Playlist::count($client) - 1 - (Slim::Player::Source::playingSongIndex($client) // 0);
	return unless Plugins::AudioTimeMachine::PlayerState::needsMore($client, $left);
	my $job = _job($client, 'drift', { limit => Plugins::AudioTimeMachine::Jobs::DRIFT_MORE() });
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

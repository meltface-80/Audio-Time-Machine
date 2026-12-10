package Plugins::AudioTimeMachine::ServiceApi;

# QOBUZ, TIDAL, DEEZER AND SPOTIFY (SPOTTY) THROUGH THEIR OWN PLUGINS' CODE, on Lyrion's thread: a song searched for
# by artist and title, answered as tracks Lyrion can queue. Read from the plugins' sources (Qobuz 3.7.5, TIDAL 1.11.1,
# Deezer 3.4.0, Spotty 4.62.3). Other plugins are never changed; every call is guarded (the plugin enabled, the
# function there, any failure caught) and answered ONCE, within WAIT seconds, with only their own non-blocking calls.
#   NAME{service}                       Qobuz, TIDAL, Deezer, Spotify
#   api($service, $client)              the service's API object for the player's account, or (undef, why)
#   searchTracks($service, $client, $artist, $title, $cb)
#                                       to [cb]: [{ url, title, artist, album, secs, date }] (date: the album's
#                                       release date when the service gives one), or (undef, why)
#   albumDate($service, $client, $id, $artist, $title, $cb)
#                                       to [cb]: album [id]'s release date as the service has it ('' when none), or
#                                       (undef, why). Qobuz's is its original release date, read from an album search
#                                       (its album lookup drops it): the album with that id, else the earliest of
#                                       the same artist (exactly) and title (another edition); the others' from the album itself

use strict;
use warnings;
use Plugins::AudioTimeMachine::Match;
use Plugins::AudioTimeMachine::Normalizer;
use Slim::Utils::PluginManager;
use Slim::Utils::Timers;

use constant WAIT  => 15;   # seconds a service is given to answer
use constant LIMIT => 10;   # search results asked for

our %NAME = (qobuz => 'Qobuz', tidal => 'TIDAL', deezer => 'Deezer', spotify => 'Spotify');
my %MODULE = (qobuz => 'Plugins::Qobuz::Plugin', tidal => 'Plugins::TIDAL::Plugin', deezer => 'Plugins::Deezer::Plugin',
	spotify => 'Plugins::Spotty::Plugin');
my $log;

sub init { $log = shift }

# [cb] answered once: with what it is given, or (undef, why) after WAIT seconds.
sub _once {
	my ($service, $cb) = @_;
	my $answered = 0;
	my $done = sub { return if $answered++; eval { $cb->(@_) }; $log->warn("audio time-machine: $service answer: $@") if $@ && $log };
	Slim::Utils::Timers::setTimer(undef, time() + WAIT, sub { $done->(undef, "$NAME{$service} did not answer in time") });
	return $done;
}

sub _enabled { my $m = shift; Slim::Utils::PluginManager->isEnabled($m) && $m->can('getAPIHandler') ? 1 : 0 }

sub api {
	my ($service, $client) = @_;
	my $module = $MODULE{ $service // '' } or return (undef, 'no such service');
	return (undef, "$NAME{$service} is not enabled") unless eval { _enabled($module) };
	my $api = eval {
		# Spotty's is a class method, and needs a player; the others' a function
		return $client ? $module->getAPIHandler($client) : undef if $service eq 'spotify';
		return undef if $service eq 'qobuz' && Plugins::Qobuz::API::Common->can('hasAccount') && !Plugins::Qobuz::API::Common->hasAccount();
		no strict 'refs';
		&{"${module}::getAPIHandler"}($client);
	};
	return $api ? ($api, undef) : (undef, "no $NAME{$service} account");
}

sub _name { my $a = shift; ref $a eq 'HASH' ? $a->{name} // '' : $a // '' }
sub _date { my $d = shift // ''; $d =~ /^(\d{4}(?:-\d\d(?:-\d\d)?)?)/ ? $1 : '' }

sub _qobuz {
	my ($api, $client, $q, $done) = @_;
	return $done->(undef, 'Qobuz has no search') unless $api->can('search') && Plugins::Qobuz::API::Common->can('getUrl');
	# _dontPreCache: its raw answer, with the album's original release date
	$api->search(sub {
		my $r = shift;
		return $done->(undef, 'Qobuz did not answer') unless ref $r eq 'HASH' && ref $r->{tracks} eq 'HASH';
		$done->([ map { my $al = ref $_->{album} eq 'HASH' ? $_->{album} : {};
			{ url => Plugins::Qobuz::API::Common->getUrl($client, $_), title => $_->{title} // '', secs => $_->{duration},
				artist => _name($_->{performer}) || _name($al->{artist}), album => $al->{title} // '',
				date => _date($al->{release_date_original} || $al->{release_date_stream}) } }
			grep { ref $_ eq 'HASH' && $_->{id} && ($_->{streamable} // 1) } @{ $r->{tracks}{items} || [] } ]);
	}, $q, 'tracks', { limit => LIMIT, _dontPreCache => 1 });
}

sub _tidal {
	my ($api, $q, $done) = @_;
	return $done->(undef, 'TIDAL has no search') unless $api->can('search');
	my $search = sub {
		$api->search(sub {
			my $items = shift;
			return $done->(undef, 'TIDAL did not answer') unless ref $items eq 'ARRAY';
			my $fmt = Plugins::TIDAL::API->can('getFormat') ? (eval { Plugins::TIDAL::API::getFormat() } || 'flc') : 'flc';
			$done->([ map { { url => "tidal://$_->{id}.$fmt", title => $_->{title} // '', secs => $_->{duration},
				artist => _name($_->{artist}), album => ref $_->{album} ? _name($_->{album}) : $_->{album} // '', date => '' } }
				grep { ref $_ eq 'HASH' && $_->{id} } @$items ]);
		}, { type => 'tracks', search => $q, limit => LIMIT });
	};
	# a lost sign-in is answered as no tracks: the token is asked first
	return $search->() unless $api->can('getToken');
	$api->getToken(sub { $_[0] ? $search->() : $done->(undef, 'TIDAL is not signed in') });
}

sub _deezer {
	my ($api, $q, $done) = @_;
	return $done->(undef, 'Deezer has no search') unless $api->can('search');
	$api->search(sub {
		my $items = shift;
		return $done->(undef, 'Deezer did not answer') unless ref $items eq 'ARRAY';
		my $fmt = Plugins::Deezer::API->can('getFormat') ? (eval { Plugins::Deezer::API::getFormat() } || 'mp3') : 'mp3';
		$done->([ map { my $al = ref $_->{album} eq 'HASH' ? $_->{album} : {};
			{ url => "deezer://$_->{id}.$fmt", title => $_->{title} // '', secs => $_->{duration}, artist => _name($_->{artist}),
				album => $al->{title} // '', date => _date($al->{release_date}) } }
			grep { ref $_ eq 'HASH' && $_->{id} } @$items ]);
	}, { type => 'track', search => $q, limit => LIMIT });
}

sub _spotify {
	my ($api, $artist, $title, $done) = @_;
	return $done->(undef, 'Spotify has no search') unless $api->can('search');
	$api->search(sub {
		my $items = shift;
		return $done->(undef, 'Spotify did not answer') unless ref $items eq 'ARRAY';
		$done->([ map { my $al = ref $_->{album} eq 'HASH' ? $_->{album} : {};
			{ url => $_->{uri}, title => $_->{name} // '', secs => $_->{duration_ms} ? int($_->{duration_ms} / 1000) : undef,
				artist => ref $_->{artists} eq 'ARRAY' ? _name($_->{artists}[0]) : '', album => $al->{name} // '', date => _date($al->{release_date}) } }
			grep { ref $_ eq 'HASH' && ($_->{uri} // '') =~ /^spotify:track:/ } @$items ]);
	}, { query => qq{artist:"$artist" track:"$title"}, type => 'track', limit => LIMIT });
}

sub searchTracks {
	my ($service, $client, $artist, $title, $cb) = @_;
	my $done = _once($service, $cb);
	my ($api, $why) = api($service, $client);
	return $done->(undef, $why) unless $api;
	s/"//g for $artist, $title;   # quotes would end Spotify's fields
	my $q = "$artist $title";
	my $ok = eval {
		$service eq 'qobuz' ? _qobuz($api, $client, $q, $done)
			: $service eq 'tidal' ? _tidal($api, $q, $done)
			: $service eq 'deezer' ? _deezer($api, $q, $done)
			: _spotify($api, $artist, $title, $done);
		1;
	};
	if (!$ok && $@) { $log->warn("audio time-machine: $NAME{$service} search: $@") if $log; $done->(undef, "$NAME{$service} failed") }
}

sub _albumQobuz {
	my ($api, $id, $artist, $title, $done) = @_;
	return $done->(undef, 'Qobuz has no search') unless $api->can('search');
	my $q = "$artist $title";
	$api->search(sub {
		my $r = shift;
		return $done->(undef, 'Qobuz did not answer') unless ref $r eq 'HASH' && ref $r->{albums} eq 'HASH';
		my @items = grep { ref $_ eq 'HASH' } @{ $r->{albums}{items} || [] };
		my ($al) = grep { ($_->{id} // '') eq $id } @items;
		return $done->(_date($al->{release_date_original} || $al->{release_date_stream})) if $al;
		# not among them: another edition of it (a remaster, a deluxe), whose original release is the same
		my $na = Plugins::AudioTimeMachine::Normalizer::artist($artist);
		my ($first) = sort grep { length } map { _date($_->{release_date_original}) }
			grep { Plugins::AudioTimeMachine::Normalizer::artist(_name($_->{artist})) eq $na
				&& Plugins::AudioTimeMachine::Match::same($artist, $title, $artist, $_->{title} // '') } @items;
		$done->($first // '');
	}, $q, 'albums', { limit => LIMIT, _dontPreCache => 1 });
}

sub albumDate {
	my ($service, $client, $id, $artist, $title, $cb) = @_;
	my $done = _once($service, $cb);
	my ($api, $why) = api($service, $client);
	return $done->(undef, $why) unless $api;
	s/"//g for $artist, $title;
	my $ok = eval {
		if ($service eq 'qobuz') { _albumQobuz($api, "$id", $artist, $title, $done) }
		elsif ($service eq 'spotify') {
			return $done->(undef, 'Spotify cannot read albums') unless $api->can('album');
			$api->album(sub { my $al = shift; $done->(ref $al eq 'HASH' && $al->{uri} ? _date($al->{release_date}) : (undef, 'Spotify has no such album')) },
				{ uri => "spotify:album:$id" });
		}
		else {
			my $name = $NAME{$service};
			return $done->(undef, "$name cannot read albums") unless $api->can('album');
			my $ask = sub {
				$api->album(sub {
					my $al = shift;
					return $done->(undef, "$name has no such album") unless ref $al eq 'HASH' && $al->{id};
					$done->(_date($service eq 'tidal' ? $al->{releaseDate} : $al->{release_date}));
				}, $id);
			};
			return $ask->() unless $service eq 'tidal' && $api->can('getToken');
			$api->getToken(sub { $_[0] ? $ask->() : $done->(undef, 'TIDAL is not signed in') });
		}
		1;
	};
	if (!$ok && $@) { $log->warn("audio time-machine: $NAME{$service} album: $@") if $log; $done->(undef, "$NAME{$service} failed") }
}

1;

package Plugins::AudioTimeMachine::ServiceAlbums;

# AN ALBUM ON A STREAMING SERVICE, on Lyrion's thread, for the catalog's albums the library hasn't: searched for by
# artist and title through the service's own plugin, as ServiceApi.pm searches songs, and its tracks read, in order,
# as tracks Lyrion can queue. Read from the plugins' sources (Qobuz 3.7.5, TIDAL 1.11.1, Deezer 3.4.0, Spotty
# 4.62.3); every call guarded and answered once, within ServiceApi's WAIT.
#   find($service, $client, { artist, title, year }, $cb)
#        to [cb]: { id, title, artist, date, tracks => [{ url, title, artist, album, secs }] }, '' when the service
#        has no such album, or (undef, why)
#   pick(\%want, \@albums)   of [albums] ({ id, title, artist, date }), the one wanted: the same artist (its
#                            normalized name) and title, released nearest its year; undef when none is

use strict;
use warnings;
use Plugins::AudioTimeMachine::Match;
use Plugins::AudioTimeMachine::Normalizer;
use Plugins::AudioTimeMachine::ServiceApi;

use constant LIMIT => 10;   # albums asked for

my $log;
sub init { $log = shift }

sub _name { Plugins::AudioTimeMachine::ServiceApi::_name(@_) }
sub _date { Plugins::AudioTimeMachine::ServiceApi::_date(@_) }
sub _fmt  { my ($module, $default) = @_; $module->can('getFormat') ? (eval { $module->can('getFormat')->() } || $default) : $default }

sub pick {
	my ($want, $albums) = @_;
	my $na = Plugins::AudioTimeMachine::Normalizer::artist($want->{artist} // '');
	return undef unless length $na;
	my @same = grep { ref $_ eq 'HASH' && $_->{id} && Plugins::AudioTimeMachine::Normalizer::artist($_->{artist} // '') eq $na
		&& Plugins::AudioTimeMachine::Match::same($want->{artist}, $want->{title}, $want->{artist}, $_->{title} // '') } @{ $albums || [] };
	return undef unless @same;
	my $year = $want->{year} or return $same[0];
	my $off = sub { my ($y) = ($_[0]{date} // '') =~ /^(\d{4})/; defined $y ? abs($y - $year) : 50 };
	my ($best) = map { $_->[1] } sort { $a->[0] <=> $b->[0] || $a->[2] <=> $b->[2] } map { [ $off->($same[$_]), $same[$_], $_ ] } 0 .. $#same;
	return $best;
}

# Each service: its albums for a search ([{ id, title, artist, date }]), and an album's tracks.
my %SVC = (
	qobuz => {
		albums => sub {
			my ($api, $client, $artist, $title, $done) = @_;
			$api->search(sub {
				my $r = shift;
				return $done->(undef, 'Qobuz did not answer') unless ref $r eq 'HASH' && ref $r->{albums} eq 'HASH';
				$done->([ map { { id => $_->{id}, title => $_->{title} // '', artist => _name($_->{artist}),
					date => _date($_->{release_date_original} || $_->{release_date_stream}) } }
					grep { ref $_ eq 'HASH' && ($_->{streamable} // 1) } @{ $r->{albums}{items} || [] } ]);
			}, "$artist $title", 'albums', { limit => LIMIT, _dontPreCache => 1 });
		},
		tracks => sub {
			my ($api, $client, $al, $done) = @_;
			return $done->(undef, 'Qobuz cannot read albums') unless $api->can('getAlbum') && Plugins::Qobuz::API::Common->can('getUrl');
			$api->getAlbum(sub {
				my $x = shift;
				return $done->(undef, 'Qobuz has no such album') unless ref $x eq 'HASH' && ref $x->{tracks} eq 'HASH';
				$done->([ map { { url => Plugins::Qobuz::API::Common->getUrl($client, $_), title => $_->{title} // '', secs => $_->{duration},
					artist => _name($_->{performer}) || $al->{artist}, album => $al->{title} } }
					grep { ref $_ eq 'HASH' && $_->{id} && ($_->{streamable} // 1) } @{ $x->{tracks}{items} || [] } ]);
			}, $al->{id});
		},
	},
	tidal => {
		albums => sub {
			my ($api, $client, $artist, $title, $done) = @_;
			$api->search(sub {
				my $items = shift;
				return $done->(undef, 'TIDAL did not answer') unless ref $items eq 'ARRAY';
				$done->([ map { { id => $_->{id}, title => $_->{title} // '', artist => _name($_->{artist}) || (ref $_->{artists} eq 'ARRAY' ? _name($_->{artists}[0]) : ''),
					date => _date($_->{releaseDate}) } } grep { ref $_ eq 'HASH' } @$items ]);
			}, { type => 'albums', search => "$artist $title", limit => LIMIT });
		},
		tracks => sub {
			my ($api, $client, $al, $done) = @_;
			return $done->(undef, 'TIDAL cannot read albums') unless $api->can('albumTracks');
			my $fmt = _fmt('Plugins::TIDAL::API', 'flc');
			$api->albumTracks(sub {
				my $tracks = shift;
				return $done->(undef, 'TIDAL did not answer') unless ref $tracks eq 'ARRAY';
				$done->([ map { { url => "tidal://$_->{id}.$fmt", title => $_->{title} // '', secs => $_->{duration}, artist => _name($_->{artist}) || $al->{artist},
					album => $al->{title} } } grep { ref $_ eq 'HASH' && $_->{id} } @$tracks ]);
			}, $al->{id});
		},
	},
	deezer => {
		albums => sub {
			my ($api, $client, $artist, $title, $done) = @_;
			$api->search(sub {
				my $items = shift;
				return $done->(undef, 'Deezer did not answer') unless ref $items eq 'ARRAY';
				$done->([ map { { id => $_->{id}, title => $_->{title} // '', artist => _name($_->{artist}), date => _date($_->{release_date}) } }
					grep { ref $_ eq 'HASH' } @$items ]);
			}, { type => 'album', search => "$artist $title", limit => LIMIT });
		},
		tracks => sub {
			my ($api, $client, $al, $done) = @_;
			return $done->(undef, 'Deezer cannot read albums') unless $api->can('albumTracks');
			my $fmt = _fmt('Plugins::Deezer::API', 'mp3');
			$api->albumTracks(sub {
				my $tracks = shift;
				return $done->(undef, 'Deezer did not answer') unless ref $tracks eq 'ARRAY';
				$done->([ map { { url => "deezer://$_->{id}.$fmt", title => $_->{title} // '', secs => $_->{duration}, artist => _name($_->{artist}) || $al->{artist},
					album => $al->{title} } } grep { ref $_ eq 'HASH' && $_->{id} } @$tracks ]);
			}, $al->{id});
		},
	},
	spotify => {
		albums => sub {
			my ($api, $client, $artist, $title, $done) = @_;
			$api->search(sub {
				my $items = shift;
				return $done->(undef, 'Spotify did not answer') unless ref $items eq 'ARRAY';
				$done->([ map { { id => $_->{uri}, title => $_->{name} // '', artist => ref $_->{artists} eq 'ARRAY' ? _name($_->{artists}[0]) : '',
					date => _date($_->{release_date}) } } grep { ref $_ eq 'HASH' && ($_->{uri} // '') =~ /^spotify:album:/ } @$items ]);
			}, { query => qq{artist:"$artist" album:"$title"}, type => 'album', limit => LIMIT });
		},
		tracks => sub {
			my ($api, $client, $al, $done) = @_;
			return $done->(undef, 'Spotify cannot read albums') unless $api->can('album');
			$api->album(sub {
				my $x = shift;
				return $done->(undef, 'Spotify has no such album') unless ref $x eq 'HASH' && ref $x->{tracks} eq 'ARRAY';
				$done->([ map { { url => $_->{uri}, title => $_->{name} // '', secs => $_->{duration_ms} ? int($_->{duration_ms} / 1000) : undef,
					artist => ref $_->{artists} eq 'ARRAY' ? _name($_->{artists}[0]) : $al->{artist}, album => $al->{title} } }
					grep { ref $_ eq 'HASH' && ($_->{uri} // '') =~ /^spotify:track:/ } @{ $x->{tracks} } ]);
			}, { uri => $al->{id} });
		},
	},
);

sub find {
	my ($service, $client, $want, $cb) = @_;
	my $done = Plugins::AudioTimeMachine::ServiceApi::_once($service, $cb);
	my $s = $SVC{ $service // '' } or return $done->(undef, 'no such service');
	my ($api, $why) = Plugins::AudioTimeMachine::ServiceApi::api($service, $client);
	return $done->(undef, $why) unless $api;
	my $name = $Plugins::AudioTimeMachine::ServiceApi::NAME{$service};
	return $done->(undef, "$name has no search") unless $api->can('search');
	my ($artist, $title) = map { (my $v = $_ // '') =~ s/"//g; $v } @$want{qw(artist title)};   # quotes would end Spotify's fields
	my $ok = eval {
		my $go = sub {
			$s->{albums}->($api, $client, $artist, $title, sub {
				my ($albums, $why) = @_;
				return $done->(undef, $why) unless $albums;
				my $al = pick({ %$want, artist => $artist, title => $title }, $albums) or return $done->('');
				$s->{tracks}->($api, $client, $al, sub {
					my ($tracks, $why) = @_;
					return $done->(undef, $why) unless $tracks;
					$done->(@$tracks ? { %$al, tracks => $tracks } : '');
				});
			});
		};
		# a lost sign-in is answered as no albums: the token is asked first
		if ($service eq 'tidal' && $api->can('getToken')) { $api->getToken(sub { $_[0] ? $go->() : $done->(undef, 'TIDAL is not signed in') }) }
		else { $go->() }
		1;
	};
	if (!$ok && $@) { $log->warn("audio time-machine: $name album: $@") if $log; $done->(undef, "$name failed") }
}

1;

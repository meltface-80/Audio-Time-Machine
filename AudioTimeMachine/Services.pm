package Plugins::AudioTimeMachine::Services;

# A SONG NOT IN THE LIBRARY, FOUND ON A STREAMING SERVICE, on Lyrion's thread. The services signed in on the server
# are asked in the order set (Qobuz, TIDAL, Deezer, Spotify unless changed; a service set to "never" is not asked),
# one after another until one has it. Of a service's search results, the song is one Match.pm takes for the same
# artist and title, released nearest the year wanted. What is found, and what is not, is kept a while so a song is
# searched for once.
#   order()                 the services to ask, first first
#   share()                 how much of a mode may come from services, 0-100 (0: none, not even chart songs)
#   available($client)      whether any service to ask is signed in
#   find($client, { artist, title, year }, $cb)   to [cb]: { url, title, artist, album, secs, date, service }, or
#                                                 (undef, why)
#   findAlbum($client, { artist, title, year }, $cb)   an album (ServiceAlbums.pm), asked of the services the same
#                                                 way: to [cb]: { id, title, artist, date, tracks, service }, or
#                                                 (undef, why)
#   forget()                what was kept, dropped

use strict;
use warnings;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Match;
use Plugins::AudioTimeMachine::Normalizer;
use Plugins::AudioTimeMachine::ServiceAlbums;
use Plugins::AudioTimeMachine::ServiceApi;

our @SERVICES = qw(qobuz tidal deezer spotify);
use constant FOUND_FOR => 86400;   # seconds a found song is kept
use constant NONE_FOR  => 3600;    # and one no service has
use constant KEEP      => 2000;    # songs kept at most

my %KEPT;

sub forget { %KEPT = () }

sub order {
	my $prefs = Plugins::AudioTimeMachine::Jobs::prefs();
	my %rank;
	@rank{@SERVICES} = map { $prefs->get("svc_$_") // 0 } @SERVICES;
	my %default; @default{@SERVICES} = (0 .. $#SERVICES);
	return sort { $rank{$a} <=> $rank{$b} || $default{$a} <=> $default{$b} } grep { ($rank{$_} || 0) =~ /^[1-9]\d*$/ } @SERVICES;
}

sub share {
	my $v = Plugins::AudioTimeMachine::Jobs::prefs()->get('svc_share') // 0;
	return $v =~ /^\d+$/ && $v <= 100 ? 0 + $v : 0;
}

sub available {
	my $client = shift;
	return 0 unless share();
	for my $s (order()) { my ($api) = Plugins::AudioTimeMachine::ServiceApi::api($s, $client); return 1 if $api }
	return 0;
}

sub _key { my $w = shift; join "\t", Plugins::AudioTimeMachine::Normalizer::artist($w->{artist} // ''), Plugins::AudioTimeMachine::Normalizer::title($w->{title} // '') }

# The song in [tracks], released nearest [year]: the first of them when none says.
sub _pick {
	my ($want, $tracks) = @_;
	my $year = $want->{year};
	my @same = grep { $_->{url} && Plugins::AudioTimeMachine::Match::same($want->{artist}, $want->{title}, $_->{artist}, $_->{title}) } @$tracks;
	return undef unless @same;
	return $same[0] unless $year;
	my $off = sub { my ($y) = ($_[0]{date} // '') =~ /^(\d{4})/; defined $y ? abs($y - $year) : 50 };
	my ($best) = map { $_->[1] } sort { $a->[0] <=> $b->[0] || $a->[2] <=> $b->[2] } map { [ $off->($same[$_]), $same[$_], $_ ] } 0 .. $#same;
	return $best;
}

sub _keep {
	my ($key, $found) = @_;
	if (keys %KEPT >= KEEP) { my @old = sort { $KEPT{$a}{at} <=> $KEPT{$b}{at} } keys %KEPT; delete @KEPT{ @old[0 .. KEEP / 4] } }
	$KEPT{$key} = { at => time(), found => $found };
}

# [ask]->($service, $answer) of each service in turn, until one answers what is wanted; what is found, and what no
# service has, kept under [key].
sub _first {
	my ($key, $ask, $cb) = @_;
	if (my $k = $KEPT{$key}) {
		my $age = time() - $k->{at};
		return $cb->({ %{ $k->{found} } }) if $k->{found} && $age < FOUND_FOR;
		return $cb->(undef, 'not found on your services') if !$k->{found} && $age < NONE_FOR;
	}
	my @ask = share() ? order() : ();
	return $cb->(undef, 'no streaming service to ask') unless @ask;
	my ($next, @why);
	$next = sub {
		my $service = shift @ask;
		unless ($service) {
			undef $next;
			_keep($key, undef) unless grep { /did not answer|failed/ } @why;   # a service that didn't answer is asked again
			return $cb->(undef, join('; ', @why) || 'not found on your services');
		}
		$ask->($service, sub {
			my ($best, $why) = @_;
			if ($best) {
				undef $next;
				my $found = { %$best, service => $service };
				_keep($key, $found);
				return $cb->({ %$found });
			}
			push @why, $why if $why && $why !~ /not enabled|no \w+ account/;
			$next->();
		});
	};
	$next->();
}

sub find {
	my ($client, $want, $cb) = @_;
	my $key = _key($want);
	return $cb->(undef, 'no artist and title') unless $key =~ /\S\t\S/;
	_first($key, sub {
		my ($service, $answer) = @_;
		Plugins::AudioTimeMachine::ServiceApi::searchTracks($service, $client, $want->{artist}, $want->{title}, sub {
			my ($tracks, $why) = @_;
			$answer->($tracks ? _pick($want, $tracks) : undef, $why);
		});
	}, $cb);
}

sub findAlbum {
	my ($client, $want, $cb) = @_;
	my $key = _key($want);
	return $cb->(undef, 'no artist and title') unless $key =~ /\S\t\S/;
	_first("album\t$key", sub {
		my ($service, $answer) = @_;
		Plugins::AudioTimeMachine::ServiceAlbums::find($service, $client, $want, sub { my ($al, $why) = @_; $answer->($al || undef, $why) });
	}, $cb);
}

1;

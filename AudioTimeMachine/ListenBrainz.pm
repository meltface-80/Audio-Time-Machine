package Plugins::AudioTimeMachine::ListenBrainz;

# LISTENBRAINZ'S SIMILAR ARTISTS (its labs API, as Smart Picks asks it), for the catalog of music the library hasn't.
# Used only inside the helper program tm_catalog.pl, off Lyrion's thread. It is sent MusicBrainz artist ids only; the
# application names itself with this plugin's address and nothing of its user's.
#   new(ua => $agent, http => $client)   http only for tests
#   similar(\@mbids)   for each artist id (asked ten at a time): { seed id => [{ mbid, name, score }] }, best first;
#                      undef when it couldn't be asked

use strict;
use warnings;

use constant BASE      => 'https://labs.api.listenbrainz.org/similar-artists/json';
use constant ALGORITHM => 'session_based_days_9000_session_300_contribution_5_threshold_15_limit_50_skip_30';
use constant BATCH     => 10;

sub new {
	my ($class, %a) = @_;
	return bless { ua => $a{ua} || 'AudioTimeMachineForLMS/0 (https://github.com/meltface-80/Audio-Time-Machine)', http => $a{http} }, $class;
}

sub _http {
	my $self = shift;
	return $self->{http} ||= do { require HTTP::Tiny; HTTP::Tiny->new(agent => $self->{ua}, timeout => 25, verify_SSL => 1) };
}

sub similar {
	my ($self, $ids) = @_;
	my @ids = grep { /^[0-9a-f-]{36}$/i } @{ $ids || [] };
	my (%out, $answered);
	require JSON::XS;
	while (my @b = splice(@ids, 0, BATCH)) {
		my $url = BASE . '?' . join('&', (map { "artist_mbids=$_" } @b), 'algorithm=' . ALGORITHM);
		my $res = $self->_http->get($url, { headers => { Accept => 'application/json', 'User-Agent' => $self->{ua} } });
		next unless $res->{success};
		my $rows = eval { JSON::XS->new->utf8->decode($res->{content}) };
		next unless ref $rows eq 'ARRAY';
		$answered = 1;
		$out{ lc $_ } ||= [] for @b;   # answered, though with none
		for my $r (@$rows) {
			next unless ref $r eq 'HASH' && ($r->{artist_mbid} // '') =~ /^[0-9a-f-]{36}$/i && length($r->{name} // '') && $r->{reference_mbid};
			push @{ $out{ lc $r->{reference_mbid} } }, { mbid => lc $r->{artist_mbid}, name => $r->{name}, score => $r->{score} // 0 };
		}
	}
	return undef unless $answered;
	$_ = [ sort { $b->{score} <=> $a->{score} } @$_ ] for values %out;
	return \%out;
}

1;

package Plugins::AudioTimeMachine::MusicBrainz;

# MUSICBRAINZ, ASKED FOR AN ALBUM'S FIRST RELEASE DATE (spec v2 §2, tier 3), AND AN ARTIST'S ALBUMS. Used only inside
# the helper programs tm_db_indexer.pl and tm_catalog.pl, off Lyrion's thread, so it may wait: MusicBrainz asks for at most one request a second per
# application, so requests leave 1.1 s apart. The application names itself with this plugin's address and nothing of
# its user's. HTTPS needs IO::Socket::SSL, as Lyrion's own HTTPS does; without it, available() says why.
#   new(ua => $agent, http => $client, wait => \&sleep)   http and wait only for tests
#   available()                         '' when it can ask, else why not
#   byRelease($mbid)                    the release group's first-release-date for a release id
#   search($artist, $album, $year)      the first-release-date of the release group whose normalized title and
#                                       artist are the album's (score 90 or more, and no later than [year] when given)
# Each answers "YYYY-MM-DD" (or "YYYY-MM", "YYYY"), '' when MusicBrainz has no match, undef when it couldn't be asked.
#   artist($name)                       the artist MusicBrainz has by that name (normalized, score 90 or more): its id,
#                                       '' when none, undef when it couldn't be asked (tm_catalog.pl)
#   albums($artistId)                   the artist's studio albums (release groups of type Album with no secondary
#                                       type: no live albums, compilations, remixes...) that have a release date:
#                                       [{ mbid, title, date }], undef when it couldn't be asked (tm_catalog.pl)

use strict;
use warnings;
use Time::HiRes ();
use Plugins::AudioTimeMachine::Normalizer;

use constant GAP  => 1.1;
use constant BASE => 'https://musicbrainz.org/ws/2';

sub new {
	my ($class, %a) = @_;
	my $self = bless { ua => $a{ua} || 'AudioTimeMachineForLMS/0 (https://github.com/meltface-80/Audio-Time-Machine)',
		http => $a{http}, wait => $a{wait} || \&Time::HiRes::sleep, last => 0, asked => 0 }, $class;
	return $self;
}

sub available {
	my $self = shift;
	return '' if $self->{http};
	require HTTP::Tiny;
	my ($ok, $why) = HTTP::Tiny->can_ssl;
	return $ok ? '' : "HTTPS isn't available to Lyrion's perl ($why)";
}

sub asked { $_[0]{asked} }

sub _http {
	my $self = shift;
	return $self->{http} ||= do { require HTTP::Tiny; HTTP::Tiny->new(agent => $self->{ua}, timeout => 20, verify_SSL => 1) };
}

sub _get {
	my ($self, $path) = @_;
	my $gap = $self->{last} + GAP - Time::HiRes::time();
	$self->{wait}->($gap) if $gap > 0;
	$self->{last} = Time::HiRes::time();
	$self->{asked}++;
	my $res = $self->_http->get(BASE . $path, { headers => { Accept => 'application/json', 'User-Agent' => $self->{ua} } });
	return undef unless $res->{success};
	require JSON::XS;
	return eval { JSON::XS->new->utf8->decode($res->{content}) };
}

sub _esc {
	my $s = shift;
	utf8::encode($s) if utf8::is_utf8($s);
	$s =~ s/([^A-Za-z0-9\-_.~])/sprintf('%%%02X', ord $1)/ge;
	return $s;
}

sub _lucene { (my $s = shift) =~ s/([+\-!(){}\[\]^"~*?:\\\/&|])/\\$1/g; $s }

sub byRelease {
	my ($self, $mbid) = @_;
	return '' unless defined $mbid && $mbid =~ /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
	my $d = $self->_get('/release/' . lc($mbid) . '?inc=release-groups&fmt=json');
	return undef unless ref $d eq 'HASH';
	return $d->{'release-group'}{'first-release-date'} // '';
}

sub search {
	my ($self, $artist, $album, $year) = @_;
	return '' unless defined $artist && length $artist && defined $album && length $album;
	my ($na, $nt) = (Plugins::AudioTimeMachine::Normalizer::artist($artist), Plugins::AudioTimeMachine::Normalizer::title($album));
	return '' unless length $nt;
	# the title as the library keys it ("Rumours (Deluxe)" is asked as "rumours"), the artist as the library names it
	my $q = 'releasegroup:"' . _lucene($nt) . '" AND artist:"' . _lucene($artist) . '"';
	my $d = $self->_get('/release-group/?query=' . _esc($q) . '&fmt=json&limit=10');
	return undef unless ref $d eq 'HASH';
	my $best = '';
	for my $rg (@{ $d->{'release-groups'} || [] }) {
		next unless ($rg->{score} // 0) >= 90;
		my $date = $rg->{'first-release-date'} or next;
		next unless Plugins::AudioTimeMachine::Normalizer::title($rg->{title}) eq $nt;
		my $credit = join '', map { ($_->{name} // '') . ($_->{joinphrase} // '') } @{ $rg->{'artist-credit'} || [] };
		next unless Plugins::AudioTimeMachine::Normalizer::artist($credit) eq $na;
		next if $year && $date =~ /^(\d{4})/ && $1 > $year;   # never later than the copy in the library
		$best = $date if !$best || _earlier($date, $best);   # the earliest of the matching release groups
	}
	return $best;
}

# [a] before [b]: an earlier year, else (the same year) the more exact date, else the earlier date.
sub _earlier {
	my ($a, $b) = @_;
	my ($ya, $yb) = (substr($a, 0, 4), substr($b, 0, 4));
	return $ya < $yb if $ya != $yb;
	return length($a) > length($b) if length($a) != length($b);
	return $a lt $b;
}

our $MBID = qr/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

sub artist {
	my ($self, $name) = @_;
	my $na = Plugins::AudioTimeMachine::Normalizer::artist($name // '');
	return '' unless length $na;
	my $d = $self->_get('/artist/?query=' . _esc('artist:"' . _lucene($name) . '"') . '&fmt=json&limit=5');
	return undef unless ref $d eq 'HASH';
	for my $a (@{ $d->{artists} || [] }) {
		next unless ($a->{score} // 0) >= 90 && ($a->{id} // '') =~ $MBID;
		return lc $a->{id} if Plugins::AudioTimeMachine::Normalizer::artist($a->{name} // '') eq $na;
	}
	return '';
}

use constant PAGES => 3;   # at most 300 of an artist's albums

sub albums {
	my ($self, $id) = @_;
	return [] unless defined $id && $id =~ $MBID;
	my (@out, $offset);
	for my $page (1 .. PAGES) {
		$offset = ($page - 1) * 100;
		my $d = $self->_get('/release-group?artist=' . lc($id) . "&type=album&fmt=json&limit=100&offset=$offset");
		return undef unless ref $d eq 'HASH';
		my $rgs = $d->{'release-groups'} || [];
		for my $rg (@$rgs) {
			next unless ($rg->{'primary-type'} // '') eq 'Album' && !@{ $rg->{'secondary-types'} || [] };
			my $date = $rg->{'first-release-date'} // '';
			next unless $date =~ /^\d{4}/ && ($rg->{id} // '') =~ $MBID;
			push @out, { mbid => lc $rg->{id}, title => $rg->{title} // '', date => $date };
		}
		last if $offset + @$rgs >= ($d->{'release-group-count'} // 0) || !@$rgs;
	}
	return \@out;
}

1;

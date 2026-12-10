package Plugins::AudioTimeMachine::DayFinder;

# RELEASE DAYS FOR THE ALBUMS THE INDEX LEFT WITHOUT ONE, found on Lyrion's thread after each index build (the other
# plugins can only be asked here). The indexer lists them (HelperManager::askFile); each is asked about in turn, one
# at a time with a pause between: first the Music & Artist Information plugin, when it is installed and MusicBrainz
# is on (its dates are MusicBrainz's first release of the album), then, for an album added from Qobuz, TIDAL, Deezer
# or Spotify, that service itself. Every call is guarded and given up on in time. The answers are kept
# (HelperManager::foundFile: a temporary file renamed over it), and when any day was found the index is built again,
# which takes them (IndexDays.pm). An album none could date is asked about again after a month; one whose plugin
# didn't answer, at the next build.
#   init($log)
#   run($then)  the asking started: 1, or 0 when it is running already or there is nothing to ask; [then]->() when it
#               ends without building the index again (and at once when it doesn't start)
#   running()

use strict;
use warnings;
use JSON::XS ();
use Time::HiRes ();
use Slim::Utils::PluginManager;
use Slim::Utils::Timers;
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::HelperManager;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Match;
use Plugins::AudioTimeMachine::Nested;
use Plugins::AudioTimeMachine::ServiceApi;

use constant GAP  => 1.1;   # seconds after an album something was asked about (MusicBrainz takes one a second)
use constant WAIT => 20;    # seconds Music & Artist Information is given to answer
use constant SAVE => 25;    # the answers kept every so many albums, in case Lyrion stops before the end
use constant MAI  => 'Plugins::MusicArtistInfo::Plugin';

my ($log, $run);
my $json = JSON::XS->new->utf8->canonical;

sub init { $log = shift }
sub running { $run ? 1 : 0 }

sub _read {
	my $f = shift;
	open(my $fh, '<:raw', $f) or return undef;
	my $d = eval { $json->decode(do { local $/; <$fh> }) };
	close $fh;
	return $d;
}

sub _write {
	my $found = shift;
	my $f = Plugins::AudioTimeMachine::HelperManager::foundFile();
	my $tmp = "$f.tmp";
	open(my $fh, '>:raw', $tmp) or return $log && $log->warn("audio time-machine: can't keep the days found: $!");
	print $fh $json->encode($found);
	close $fh;
	rename $tmp, $f;
}

sub run {
	my $then = shift;
	my $not = sub { $then->() if $then; 0 };
	return $not->() if $run;
	my $ask = _read(Plugins::AudioTimeMachine::HelperManager::askFile());
	return $not->() unless ref $ask eq 'ARRAY' && @$ask;
	my $found = _read(Plugins::AudioTimeMachine::HelperManager::foundFile());
	$run = { ask => [ grep { ref $_ eq 'HASH' && $_->{key} } @$ask ], found => ref $found eq 'HASH' ? $found : {}, new => 0, done => 0, then => $then };
	$log->info('audio time-machine: asking about the release days of ' . scalar(@{ $run->{ask} }) . ' albums') if $log;
	_next();
	return 1;
}

sub _next {
	return if Plugins::AudioTimeMachine::Nested::later(\&_next);
	my $r = $run or return;
	my $album = shift @{ $r->{ask} } or return _finish();
	_one($album, sub {
		my ($date, $source, $asked) = @_;
		if (defined $date) {   # undef: not answered, asked again next time
			$r->{found}{ $album->{key} } = { date => $date, source => $source // '', at => time() };
			$r->{new}++ if length $date;
		}
		_write($r->{found}) unless ++$r->{done} % SAVE;
		Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + ($asked ? GAP : 0), \&_next);
	});
}

sub _finish {
	my $r = $run;
	undef $run;
	_write($r->{found});
	$log->info("audio time-machine: release days found for $r->{new} of $r->{done} albums") if $log;
	if ($r->{new}) { Plugins::AudioTimeMachine::Indexing::start() }   # the index takes them (and then this runs again)
	elsif ($r->{then}) { $r->{then}->() }
}

sub _day { my $d = shift // ''; $d =~ /^(\d{4})-(\d\d)-(\d\d)$/ && Plugins::AudioTimeMachine::Dates::valid($1, $2, $3) ? 1 : 0 }

sub _client { my ($c) = eval { Slim::Player::Client::clients() }; return $c }   # always one value, undef with no player

sub _maiOn {
	return 0 unless Plugins::AudioTimeMachine::Jobs::prefs()->get('musicbrainz');
	return eval { Slim::Utils::PluginManager->isEnabled(MAI) && Plugins::MusicArtistInfo::MusicBrainz->can('getAlbum') } ? 1 : 0;
}

# [album]'s day from Music & Artist Information: (date) when it has one for that album, ('') when not, (undef) when it
# didn't answer in time.
sub _mai {
	my ($album, $cb) = @_;
	my $answered;
	my $done = sub { return if $answered++; eval { $cb->(@_) }; $log->warn("audio time-machine: $@") if $@ && $log };
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + WAIT, sub { $done->(undef) });
	my $ok = eval {
		Plugins::MusicArtistInfo::MusicBrainz->getAlbum(_client(), sub {
			my $rg = shift;
			return $done->('') unless ref $rg eq 'HASH';   # no match (it answers a failure the same way)
			my $credit = ref $rg->{'artist-credit'} eq 'ARRAY'
				? join(' ', map { ref $_ eq 'HASH' ? ($_->{name} // (ref $_->{artist} eq 'HASH' ? $_->{artist}{name} : '') // '') : '' } @{ $rg->{'artist-credit'} })
				: $album->{artist};
			# its first match, which may be another album: taken only when it is this one
			return $done->('') unless Plugins::AudioTimeMachine::Match::same($album->{artist}, $album->{title}, $credit, $rg->{title} // '');
			$done->($rg->{'first-release-date'} // '');
		}, { artist => $album->{artist}, album => $album->{title} });
		1;
	};
	if (!$ok) { $log->warn("audio time-machine: Music & Artist Information: $@") if $log; $done->(undef) }
}

# [album]'s day: Music & Artist Information's, else its service's; to [cb]: (date or '', source, asked anything).
sub _one {
	my ($album, $cb) = @_;
	my ($service, $id) = ($album->{key} =~ /^(qobuz|tidal|deezer|spotify):album:(\S+)$/);
	my $fromService = sub {
		my $asked = shift;
		return $cb->($asked ? '' : undef, '', $asked) unless $service;
		Plugins::AudioTimeMachine::ServiceApi::albumDate($service, _client(), $id, $album->{artist} // '', $album->{title} // '', sub {
			my ($date, $why) = @_;
			return $cb->(undef, $service, $asked) unless defined $date;   # not signed in, or no answer: next time
			$cb->(_day($date) ? $date : '', $service, 1);
		});
	};
	return $fromService->(0) unless _maiOn();
	_mai($album, sub {
		my $date = shift;
		return $cb->($date, 'mai', 1) if _day($date);
		$fromService->(defined $date ? 1 : 0);
	});
}

1;

package Plugins::AudioTimeMachine::CatalogFinder;

# THE CATALOG OF MUSIC THE LIBRARY HASN'T KEPT UP TO DATE, on Lyrion's thread (Catalog.pm, built by tm_catalog.pl):
# after each index build, and again an hour later while artists are left to ask about (a day when none are). Only
# while streaming services are on (Services::share) and MusicBrainz is (its dates are MusicBrainz's). Three steps:
# the helper's plan (the library's artists, and which to ask about); when the Music & Artist Information plugin is
# installed, it asked about each of those in turn (its discography: MusicBrainz's albums, with dates), its answers
# kept in a file; then the helper's build (those answers saved, similar artists from ListenBrainz, the rest asked of
# MusicBrainz, for at most twenty minutes). Never while the index is built or release days are asked about (they ask
# MusicBrainz too, which takes one request a second): its own timer then waits TURN, and the build starts it after.
#   init($log)   (and a run five minutes after Lyrion starts, when there is an index)
#   run()        started: 1, or 0 when it is running already, is off, or waits its turn
#   running()
#   status()     the last build's status: { status, artists_own, artists_similar, albums, albums_with_day, pending, at }

use strict;
use warnings;
use JSON::XS ();
use Time::HiRes ();
use File::Spec::Functions qw(catfile);
use Slim::Utils::PluginManager;
use Slim::Utils::Timers;
use Plugins::AudioTimeMachine::DayFinder;
use Plugins::AudioTimeMachine::HelperManager;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Nested;
use Plugins::AudioTimeMachine::Services;

use constant AGAIN => 3600;    # seconds to the next run while artists are left to ask about
use constant DAILY => 86400;   # and when none are
use constant GAP   => 1.1;     # seconds between artists asked of Music & Artist Information (MusicBrainz's pace)
use constant WAIT  => 30;      # seconds it is given for one
use constant TURN  => 600;     # seconds its timer waits while the index is built or release days asked about
use constant MAI   => 'Plugins::MusicArtistInfo::Plugin';

my ($log, $busy);
my $json = JSON::XS->new->utf8->canonical;

sub init {
	$log = shift;
	_again(300) if -s Plugins::AudioTimeMachine::HelperManager::indexFile();   # five minutes after Lyrion starts
}
sub running { $busy ? 1 : 0 }

sub _on {
	my $prefs = Plugins::AudioTimeMachine::Jobs::prefs();
	return Plugins::AudioTimeMachine::Services::share() && $prefs->get('musicbrainz') && (_src('own') || _src('similar')) ? 1 : 0;
}
sub _src { Plugins::AudioTimeMachine::Jobs::prefs()->get("src_$_[0]") // 1 }

sub _read {
	my $f = shift;
	open(my $fh, '<:raw', $f) or return undef;
	my $d = eval { $json->decode(do { local $/; <$fh> }) };
	close $fh;
	return $d;
}

sub status {
	my $s = _read(catfile(Plugins::AudioTimeMachine::HelperManager::cacheDir(), 'catalog-build.json'));
	return ref $s eq 'HASH' ? $s : { status => 'none' };
}

sub _again {
	my $secs = shift;
	Slim::Utils::Timers::killTimers(undef, \&_soon);
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + $secs, \&_soon);
}

sub _waits { Plugins::AudioTimeMachine::HelperManager::running('index') || Plugins::AudioTimeMachine::DayFinder::running() }

sub _soon {
	return if Plugins::AudioTimeMachine::Nested::later(\&_soon);
	return _again(TURN) if _waits();
	run();
}

sub run {
	return 0 if $busy || Plugins::AudioTimeMachine::HelperManager::running('catalog') || _waits() || !_on();
	$busy = 1;
	my %o = (own => _src('own'), similar => _src('similar'), ua => Plugins::AudioTimeMachine::Jobs::ua());
	my $end = sub {
		my ($s, $why) = @_;
		undef $busy;
		if ($why) { $log->warn("audio time-machine: the catalog wasn't built: $why") if $log; return _again(AGAIN) }
		$log->info("audio time-machine: catalog: $s->{albums} albums of $s->{artists_own} artists and $s->{artists_similar} like them; $s->{pending} artists left") if $log;
		_again($s->{pending} ? AGAIN : DAILY);
	};
	Plugins::AudioTimeMachine::HelperManager::catalog('plan', sub {
		my ($s, $why) = @_;
		return $end->(undef, $why) unless $s;
		_mai(sub { Plugins::AudioTimeMachine::HelperManager::catalog('build', $end, %o) });
	}, %o);
	return 1;
}

sub _maiOn { eval { Slim::Utils::PluginManager->isEnabled(MAI) && Plugins::MusicArtistInfo::MusicBrainz->can('getDiscography') } ? 1 : 0 }
sub _client { my ($c) = eval { Slim::Player::Client::clients() }; return $c }   # one value, undef with no player

# The artists the plan listed, asked of Music & Artist Information one at a time; what it found kept; then [then].
sub _mai {
	my $then = shift;
	return $then->() unless _maiOn();
	my $ask = _read(Plugins::AudioTimeMachine::HelperManager::catalogAskFile());
	return $then->() unless ref $ask eq 'ARRAY' && @$ask;
	my $file = Plugins::AudioTimeMachine::HelperManager::catalogMaiFile();
	my $found = _read($file);
	$found = {} unless ref $found eq 'HASH';
	my @todo = grep { ref $_ eq 'HASH' && length($_->{norm} // '') && length($_->{name} // '') } @$ask;
	my $next; $next = sub {
		return if Plugins::AudioTimeMachine::Nested::later($next);
		my $a = shift @todo;
		unless ($a) {
			undef $next;
			if (open(my $fh, '>:raw', "$file.tmp")) { print $fh $json->encode($found); close $fh; rename "$file.tmp", $file }
			return $then->();
		}
		my $answered;
		my $done = sub {
			return if $answered++;
			my $items = shift;
			# answered with albums: kept; with none, or not at all: left to MusicBrainz
			$found->{ $a->{norm} } = { at => time(), albums => [ map { { title => $_->{title}, date => $_->{date}, mbid => $_->{mbid} } }
				grep { ref $_ eq 'HASH' && $_->{date} && length($_->{title} // '') } @$items ] } if ref $items eq 'ARRAY' && @$items;
			Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + GAP, $next);
		};
		Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + WAIT, sub { $done->() });
		my $ok = eval { Plugins::MusicArtistInfo::MusicBrainz->getDiscography(_client(), sub { $done->(@_) }, { artist => $a->{name} }); 1 };
		$done->() unless $ok;
	};
	$next->();
}

1;

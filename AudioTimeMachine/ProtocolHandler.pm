package Plugins::AudioTimeMachine::ProtocolHandler;

# THE timemachine:// SHORTCUTS (spec v2 §4.1), as Lyrion's Random Mix plays randomplay:// ones. A shortcut is a URL
# that can be a favourite, pinned to Material's Home or played from any menu: when Lyrion comes to play it, it starts
# the mode on the player instead (overridePlayback), and the mode's tracks replace it.
#   timemachine://otd                           On This Day
#   timemachine://drift                         Time-Travel Drift, from its saved start date and speed
#   timemachine://station/<station>             an era station (pirate_60s, radio_70s, fm_80s, radio_90s, radio_00s)
#   timemachine://chart/<UK|US>                 today's chart in past years: the number ones up to this day
#   timemachine://random/<decade>[/<UK|US>]     the chart for a random day of a decade (1960s ...)
# And, for the era sound (EXPERIMENTAL, off unless chosen; spec v1 §5): a library track played through SoX.
#   timemachine://track/<id>?dsp=<profile>      Lyrion is given the track's file (getNextTrack) and EraHandler to stream
#                                               it with: a format of this plugin's (tmam, tmfm, tmvy) that
#                                               custom-convert.conf streams through SoX's filters to FLAC. A file SoX
#                                               can't read is given Lyrion's file handler: it plays as it is
#   parse($url)        (mode, \%params) of a shortcut, or () when it is not one
#   url($mode, \%p)    the shortcut for a mode
#   title($url)        its name
#   trackUrl($id, $dsp)   a track's era-sound URL; trackOf($url): (id, dsp) of one

use strict;
use warnings;
use Plugins::AudioTimeMachine::Pick;
use Plugins::AudioTimeMachine::EraHandler ();

my %TITLE = (otd => 'On This Day', drift => 'Time-Travel Drift');
our %STATION_NAME = (pirate_60s => '60s Pirate Radio', radio_70s => '70s Radio', fm_80s => '80s FM', radio_90s => '90s Radio', radio_00s => '00s Radio');

our %DSP = (am_1960s => 'tmam', fm_1980s => 'tmfm', vinyl => 'tmvy');
our %DSP_NAME = (none => 'Off', am_1960s => '1960s AM Radio', fm_1980s => '1980s FM Stereo', vinyl => 'Vinyl');
my %SOX_READS = map { ($_ => 1) } qw(flc mp3 ogg ops wav aif wvp);   # Lyrion's types SoX reads from a file

sub trackUrl { my ($id, $dsp) = @_; "timemachine://track/$id?dsp=$dsp" }
sub trackOf { my $url = shift // ''; $url =~ m{^timemachine://track/(\d+)\?dsp=([a-z0-9_]+)$} && $DSP{$2} ? ($1, $2) : () }

sub parse {
	my $url = shift // '';
	return ('on_this_day', {}) if $url =~ m{^timemachine://otd/?$};
	return ('drift', {}) if $url =~ m{^timemachine://drift/?$};
	return ('station', { station => $1 }) if $url =~ m{^timemachine://station/([a-z0-9_]+)$} && $Plugins::AudioTimeMachine::Pick::STATIONS{$1};
	return ('chart', { region => uc $1, today => 1 }) if $url =~ m{^timemachine://chart/(uk|us)$}i;
	return ('random', { decade => $1, ($2 ? (region => uc $2) : ()) }) if $url =~ m{^timemachine://random/(\d{4})s?(?:/(uk|us))?$}i && $1 % 10 == 0;
	return ();
}

sub url {
	my ($mode, $p) = @_;
	$p ||= {};
	return 'timemachine://otd' if $mode eq 'on_this_day';
	return 'timemachine://drift' if $mode eq 'drift';
	return "timemachine://station/$p->{station}" if $mode eq 'station';
	return 'timemachine://chart/' . lc($p->{region} || 'uk') if $mode eq 'chart';
	return "timemachine://random/$p->{decade}s" . ($p->{region} ? '/' . lc $p->{region} : '') if $mode eq 'random';
	return undef;
}

sub title {
	my ($mode, $p) = parse(shift);
	return 'Audio Time-Machine' unless $mode;
	return $TITLE{otd} if $mode eq 'on_this_day';
	return $TITLE{drift} if $mode eq 'drift';
	return $STATION_NAME{ $p->{station} } || $p->{station} if $mode eq 'station';
	return "$p->{region} Number Ones on This Day" if $mode eq 'chart';
	return "A Random Day in the $p->{decade}s" . ($p->{region} ? " ($p->{region})" : '');
}

sub overridePlayback {
	my ($class, $client, $url) = @_;
	return unless $client;
	my ($mode, $p) = parse($url);
	return unless $mode;
	# part of a playlist, and the track before it still playing: not yet (as Random Mix)
	return if eval { Slim::Player::Source::streamingSongIndex($client) && $client->controller()->playingSongDuration() };
	my @words = $mode eq 'on_this_day' ? ('otd_play')
		: $mode eq 'drift' ? ('drift_play')
		: $mode eq 'station' ? ('station', "station:$p->{station}")
		: $mode eq 'chart' ? ('start', "region:$p->{region}")
		: ('random', "decade:$p->{decade}s", ($p->{region} ? "region:$p->{region}" : ()));
	$client->execute(['audiotimemachine', @words]);
	return 1;
}

sub canDirectStream { 0 }
sub isRemote { 0 }
sub contentType { 'tm' }

sub getIcon { eval { Plugins::AudioTimeMachine::Plugin->_pluginDataFor('icon') } || '' }

sub _libraryTrack { my $id = shift; eval { Slim::Schema->find('Track', $id) } }

# A track: its file, and what streams it: through the era sound when SoX reads it (EraHandler), else as it is. Never
# this handler, as Lyrion gives a song whose handler can overridePlayback to it and streams nothing. A shortcut: go on.
sub getNextTrack {
	my ($class, $song, $successCb, $errorCb) = @_;
	my $url = $song->_track->url;
	# a shortcut has no track to be found: Lyrion goes on to play it, and overridePlayback starts its mode. (Lyrion
	# asks here first, of any handler that can getNextTrack, and plays nothing that is refused.)
	return $successCb->() if parse($url);
	my ($id) = trackOf($url);
	my $t = defined $id ? _libraryTrack($id) : undef;
	my $path = $t ? eval { $t->path } : undef;
	return $errorCb->('PROBLEM_OPENING', $url) unless $path && -r $path;
	$song->_currentTrack($t);
	$song->_currentTrackHandler($SOX_READS{ Slim::Music::Info::contentType($t) // '' } ? 'Plugins::AudioTimeMachine::EraHandler' : 'Slim::Player::Protocols::File');
	$successCb->();
}

sub getMetadataFor {
	my ($class, $client, $url) = @_;
	if (my ($id, $dsp) = trackOf($url)) {
		my $t = _libraryTrack($id) or return { title => "Track $id" };
		my %m = map { my $v = eval { $t->$_ }; defined $v ? ($_ => $v) : () } qw(title tracknum disc secs year coverid);
		$m{artist} = eval { $t->artistName };
		$m{album} = eval { $t->album->title };
		$m{duration} = delete $m{secs};
		$m{cover} = $m{icon} = "/music/$m{coverid}/cover.png" if $m{coverid};
		$m{type} = 'Era sound: ' . $DSP_NAME{$dsp};
		return \%m;
	}
	return { title => title($url), artist => 'Audio Time-Machine', cover => $class->getIcon, icon => $class->getIcon };
}

1;

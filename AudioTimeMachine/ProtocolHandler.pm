package Plugins::AudioTimeMachine::ProtocolHandler;

# THE timemachine:// SHORTCUTS (spec v2 §4.1), as Lyrion's Random Mix plays randomplay:// ones. A shortcut is a URL
# that can be a favourite, pinned to Material's Home or played from any menu: when Lyrion comes to play it, it starts
# the mode on the player instead (overridePlayback), and the mode's tracks replace it.
#   timemachine://otd                           On This Day
#   timemachine://drift                         Time-Travel Drift, from its saved start date and speed
#   timemachine://station/<station>             an era station (pirate_60s, radio_70s, fm_80s, radio_90s, radio_00s)
#   timemachine://chart/<UK|US>                 today's chart in past years: the number ones up to this day
#   timemachine://random/<decade>[/<UK|US>]     the chart for a random day of a decade (1960s ...)
#   parse($url)        (mode, \%params) of a shortcut, or () when it is not one
#   url($mode, \%p)    the shortcut for a mode
#   title($url)        its name

use strict;
use warnings;
use Plugins::AudioTimeMachine::Pick;

my %TITLE = (otd => 'On This Day', drift => 'Time-Travel Drift');
our %STATION_NAME = (pirate_60s => '60s Pirate Radio', radio_70s => '70s Radio', fm_80s => '80s FM', radio_90s => '90s Radio', radio_00s => '00s Radio');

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

sub getMetadataFor {
	my ($class, $client, $url) = @_;
	return { title => title($url), artist => 'Audio Time-Machine', cover => $class->getIcon, icon => $class->getIcon };
}

1;

package Plugins::AudioTimeMachine::Plugin;

# AUDIO TIME-MACHINE FOR LYRION: the plugin's entry. Lyrion calls initPlugin once at start; each part of the plugin is
# started from here. Plays your library by date: On This Day, Time-Travel Drift, and Historical Charts & Radio.

use strict;
use base qw(Slim::Plugin::OPMLBased);

use Slim::Utils::Log;
use Slim::Utils::Prefs;

use constant VERSION => '0.0.1';

my $log = Slim::Utils::Log->addLogCategory({
	category     => 'plugin.audiotimemachine',
	defaultLevel => 'WARN',
	description  => 'PLUGIN_AUDIOTIMEMACHINE',
});

sub logger { $log }

sub initPlugin {
	my $class = shift;
	$class->SUPER::initPlugin(tag => 'audiotimemachine', feed => \&_feed, is_app => 1, menu => 'radios', weight => 10);
}

sub _feed { my ($client, $cb) = @_; $cb->({ items => [] }) }

sub getDisplayName { 'PLUGIN_AUDIOTIMEMACHINE' }
sub playerMenu { undef }   # an app of My Apps only, never a player's own menu

1;

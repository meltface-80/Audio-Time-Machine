package Plugins::AudioTimeMachine::Plugin;

# AUDIO TIME-MACHINE FOR LYRION: the plugin's entry. Lyrion calls initPlugin once at start; each part of the plugin is
# started from here. Plays your library by date: On This Day, Time-Travel Drift, and Historical Charts & Radio.

use strict;
use base qw(Slim::Plugin::OPMLBased);

use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Plugins::AudioTimeMachine::Commands;
use Plugins::AudioTimeMachine::HelperManager;
use Plugins::AudioTimeMachine::Indexing;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Player;

use constant VERSION => '0.0.1';

my $log = Slim::Utils::Log->addLogCategory({
	category     => 'plugin.audiotimemachine',
	defaultLevel => 'WARN',
	description  => 'PLUGIN_AUDIOTIMEMACHINE',
});

sub logger { $log }

sub initPlugin {
	my $class = shift;
	Plugins::AudioTimeMachine::Jobs::init();
	Plugins::AudioTimeMachine::HelperManager::init($log);
	Plugins::AudioTimeMachine::Player::init($log);
	Plugins::AudioTimeMachine::Commands::init();
	Plugins::AudioTimeMachine::Indexing::init($log);
	$class->SUPER::initPlugin(tag => 'audiotimemachine', feed => \&_feed, is_app => 1, menu => 'radios', weight => 10);
}

# Lyrion stopping: no helper left running.
sub shutdownPlugin { Plugins::AudioTimeMachine::HelperManager::cancelAll() }

sub _feed { my ($client, $cb) = @_; $cb->({ items => [] }) }

sub getDisplayName { 'PLUGIN_AUDIOTIMEMACHINE' }
sub playerMenu { undef }   # an app of My Apps only, never a player's own menu

1;

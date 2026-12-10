use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use File::Temp qw(tempdir);

# Lyrion starting the plugin: every part of it started.
$Stubs::PREFS{'server:cachedir'} = tempdir(CLEANUP => 1);
require Plugins::AudioTimeMachine::Plugin;
Plugins::AudioTimeMachine::Plugin->initPlugin;
is($Slim::Plugin::OPMLBased::INITED{'Plugins::AudioTimeMachine::Plugin'}{tag}, 'audiotimemachine', 'an app of My Apps');
ok($Slim::Control::Request::DISPATCH{'audiotimemachine _cmd'}, 'its commands');
my @filters = map { join '|', map { join ',', @$_ } @{ $_->[1] } } @Slim::Control::Request::SUBS;
ok((grep { /^playlist\|newsong,/ } @filters), 'its playlist hooks');
ok((grep { $_ eq 'rescan|done' } @filters), 'the index built again after a scan');
is($Stubs::PREFS{'plugin.audiotimemachine:otd_unit'}, 'tracks', 'its settings given their defaults');
ok((grep { $_->{code} == \&Plugins::AudioTimeMachine::Player::_tick } @Stubs::TIMERS), 'Drift\'s clock running');
is($Slim::Player::ProtocolHandlers::HANDLERS{timemachine}, 'Plugins::AudioTimeMachine::ProtocolHandler', 'its timemachine:// shortcuts');
ok((grep { $_ eq 'Plugins::AudioTimeMachine::Settings' } @Slim::Web::Settings::PAGES), 'its settings page');
is($Slim::Plugin::OPMLBased::INITED{'Plugins::AudioTimeMachine::Plugin'}{feed}, \&Plugins::AudioTimeMachine::Menu::feed, 'its menus');
ok(Plugins::AudioTimeMachine::Plugin->can('shutdownPlugin'), 'its helpers stopped when Lyrion stops');
done_testing;

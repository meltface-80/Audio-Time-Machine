package Plugins::AudioTimeMachine::Pins;

# ONE-TAP SHORTCUTS ON THE HOME SCREEN (spec v2 §1.1, §4.1): On This Day and Time-Travel Drift pinned as Lyrion
# favourites (timemachine://otd, timemachine://drift: Material shows favourites and can pin one to its Home; a
# controller's Favourites menu plays one at a touch), and as items of the Home menu of SqueezePlay controllers (Touch,
# Radio, Boom, Squeezer, piCorePlayer's Jivelite). A pin is kept in the settings, so the Home items are put back when
# Lyrion starts again.
#   init()                      the pinned Home items registered
#   toggle($client, $what)      [what] (otd or drift) pinned, or unpinned when it is: 1 pinned, 0 unpinned
#   pinned($client, $what)      1 when it is

use strict;
use warnings;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::ProtocolHandler;

my %WHAT = (
	otd   => { url => 'timemachine://otd',   cmd => 'otd_play',   name => 'On This Day',       weight => 5 },
	drift => { url => 'timemachine://drift', cmd => 'drift_play', name => 'Time-Travel Drift', weight => 6 },
);

sub _pref { "pinned_$_[0]" }
sub _id   { "audiotimemachine_$_[0]" }

sub _favorites {
	my $client = shift;
	return undef unless eval { Slim::Utils::Favorites->enabled };
	return eval { Slim::Utils::Favorites->new($client) };
}

sub _home {
	my $what = shift;
	my $w = $WHAT{$what};
	return {
		id => _id($what), node => 'home', text => $w->{name}, weight => $w->{weight},
		icon => Plugins::AudioTimeMachine::ProtocolHandler->getIcon,
		actions => { go => { player => 0, cmd => ['audiotimemachine', $w->{cmd}], nextWindow => 'nowPlaying' } },
	};
}

sub init {
	my @pinned = grep { Plugins::AudioTimeMachine::Jobs::prefs()->get(_pref($_)) } sort keys %WHAT;
	eval { Slim::Control::Jive::registerPluginMenu([ map { _home($_) } @pinned ]) } if @pinned;
}

sub pinned {
	my ($client, $what) = @_;
	my $w = $WHAT{$what} or return 0;
	my $fav = _favorites($client);
	return 1 if $fav && eval { $fav->hasUrl($w->{url}) };
	return Plugins::AudioTimeMachine::Jobs::prefs()->get(_pref($what)) ? 1 : 0;
}

sub toggle {
	my ($client, $what) = @_;
	my $w = $WHAT{$what} or return undef;
	my $fav = _favorites($client);
	my $prefs = Plugins::AudioTimeMachine::Jobs::prefs();
	if (pinned($client, $what)) {
		eval { $fav->deleteUrl($w->{url}) if $fav && $fav->hasUrl($w->{url}) };
		$prefs->set(_pref($what), 0);
		eval { Slim::Control::Jive::deleteMenuItem(_id($what)) };
		return 0;
	}
	eval { $fav->add($w->{url}, $w->{name}, 'audio', undef, undef, Plugins::AudioTimeMachine::ProtocolHandler->getIcon) } if $fav;
	$prefs->set(_pref($what), 1);
	eval { Slim::Control::Jive::registerPluginMenu([ _home($what) ]); Slim::Control::Jive::refreshPluginMenus() };   # to every player's Home
	return 1;
}

1;

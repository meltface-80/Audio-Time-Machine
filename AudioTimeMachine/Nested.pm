package Plugins::AudioTimeMachine::Nested;

# INSIDE LYRION'S OWN WORK (as Smart Picks' Nested.pm). While Lyrion runs a long statement — a library view's rebuild, a
# scan's step — it calls main::idleStreams(), which runs ONE PASS OF ITS EVENT LOOP: every timer that is due fires there,
# ours included, inside the outer statement. So a timer that does real work asks nested() first and, when it says so,
# comes back a little later (later(): a fresh timer, never one at 0 s).
#   nested()                       1 when called from inside main::idleStreams
#   later($code, $secs, @args)     [code] (with [args]) again in [secs] (0.5 by default) when nested(): 1 if put off

use strict;
use Time::HiRes ();

sub nested {
	for (my $i = 1; my @c = caller($i); $i++) { return 1 if ($c[3] // '') eq 'main::idleStreams' }
	return 0;
}

sub later {
	my ($code, $secs, @args) = @_;
	return 0 unless nested();
	Slim::Utils::Timers::killTimers(undef, $code);
	Slim::Utils::Timers::setTimer(undef, Time::HiRes::time() + ($secs || 0.5), $code, @args);
	return 1;
}

1;

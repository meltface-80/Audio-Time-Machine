package Plugins::AudioTimeMachine::Menu;

# THE APP'S MENUS (spec v2 §4.1), as Lyrion menus Material, the web pages and controllers draw: My Apps > Audio
# Time-Machine > On This Day, Time-Travel Drift, Historical Radio & Charts (MenuRadio.pm) and the date index. Each mode
# opens with its one-tap play item (a timemachine:// shortcut: playable, a favourite, pinnable to Material's Home), then
# Pin to Home and its quick settings. Every setting is kept at once, in the same prefs as the settings page.
#   feed($client, $cb)        the top level
#   said($cb, $words)         a menu of one line, as a choice answers
#   choice($name, $on, $pref, $value)   a setting's choice, ticked when [on]

use strict;
use warnings;
use utf8;
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::MenuRadio;
use Plugins::AudioTimeMachine::Pins;
use Plugins::AudioTimeMachine::ProtocolHandler;

# The values each setting may take, and what a menu calls them.
our %CHOICES = (
	otd_unit      => [['tracks', 'Tracks'], ['albums', 'Full Albums']],
	year_span     => [['all', 'All Years'], ['1950-1979', '1950s–1970s'], ['1980-1999', '1980s–1990s'], ['2000-', '2000s+']],
	interstitials => [[1, 'On'], [0, 'Off']],
	drift_rate    => [['week', '1 Week / Hour'], ['month', '1 Month / Hour'], ['year', '1 Year / Hour']],
	drift_source  => [['library', 'Library Release Dates'], ['charts', 'Historical Charts'], ['hybrid', 'Hybrid']],
	drift_own_genres => [[0, 'Same as On This Day'], [1, 'Its Own']],
	chart_region  => [['UK', 'UK'], ['US', 'US']],
	dsp           => [['none', 'Off'], ['stations', 'Era Stations Only'], ['am_1960s', '1960s AM Radio'], ['fm_1980s', '1980s FM Stereo'], ['vinyl', 'Vinyl']],
	svc_share     => [[0, 'Off'], [25, '25%'], [50, '50%'], [75, '75%'], [100, '100%']],
	src_own       => [[1, 'On'], [0, 'Off']],
	src_similar   => [[1, 'On'], [0, 'Off']],
	(map { ("svc_$_" => [[1, '1st'], [2, '2nd'], [3, '3rd'], [4, '4th'], [0, 'Never']]) } qw(qobuz tidal deezer spotify)),
);
my @STARTS = map { "$_-01-01" } (1950, 1955, 1960, 1965, 1970, 1975, 1980, 1985, 1990, 1995, 2000, 2005, 2010, 2015);

sub _prefs { Plugins::AudioTimeMachine::Jobs::prefs() }
sub said { my ($cb, $words) = @_; $cb->({ items => [ { name => $words, type => 'text' } ] }) }
sub _word { my ($pref, $v) = @_; my ($c) = grep { $_->[0] eq ($v // '') } @{ $CHOICES{$pref} || [] }; $c ? $c->[1] : $v // '' }

sub choice {
	my ($name, $on, $pref, $value) = @_;
	return { name => ($on ? "\x{2713} " : '') . $name, type => 'link', url => \&set, passthrough => [ { pref => $pref, value => $value } ], nextWindow => 'parent' };
}

# A setting and its choices, the one kept ticked.
sub setting {
	my ($title, $pref) = @_;
	my $now = _prefs()->get($pref);
	return { name => "$title: " . _word($pref, $now), type => 'link',
		items => [ map { choice($_->[1], $_->[0] eq ($now // ''), $pref, $_->[0]) } @{ $CHOICES{$pref} } ] };
}

sub feed {
	my ($client, $cb) = @_;
	$cb->({ items => [
		{ name => 'On This Day', type => 'link', url => \&otd },
		{ name => 'Time-Travel Drift', type => 'link', url => \&drift },
		{ name => 'Historical Radio & Charts', type => 'link', url => \&Plugins::AudioTimeMachine::MenuRadio::menu },
		{ name => 'Library Date Index', type => 'link', url => \&Plugins::AudioTimeMachine::MenuRadio::index },
	] });
}

sub _play { my ($name, $url) = @_; { name => $name, type => 'audio', url => $url, on_select => 'play', image => Plugins::AudioTimeMachine::ProtocolHandler->getIcon } }

sub _pin {
	my ($client, $what, $name) = @_;
	my $on = Plugins::AudioTimeMachine::Pins::pinned($client, $what);
	return { name => ($on ? "Unpin \x{201C}$name\x{201D} from Home" : "Pin \x{201C}$name\x{201D} to Home"), type => 'link', url => \&pin, passthrough => [ { what => $what, name => $name } ], nextWindow => 'parent' };
}

sub pin {
	my ($client, $cb, $args, $pass) = @_;
	my $on = Plugins::AudioTimeMachine::Pins::toggle($client, $pass->{what});
	return said($cb, "Couldn\x{2019}t do that") unless defined $on;
	said($cb, $on ? "\x{201C}$pass->{name}\x{201D} is in your Favourites and on Home" : "\x{201C}$pass->{name}\x{201D} is no longer on Home");
}

sub _genres {
	my ($title, $pref) = @_;
	my $n = scalar @{ _prefs()->get($pref) || [] };
	return { name => "$title: " . ($n ? "$n left out" : 'none left out'), type => 'link', url => \&genres, passthrough => [ { pref => $pref } ] };
}

sub otd {
	my ($client, $cb) = @_;
	my $today = Plugins::AudioTimeMachine::Dates::today();
	$cb->({ items => [
		_play('Play On This Day Now', 'timemachine://otd'),
		_pin($client, 'otd', 'On This Day'),
		setting('Play', 'otd_unit'),
		_genres('Excluded Genres', 'excluded_genres'),
		setting('Year Span', 'year_span'),
		setting('Spoken Bumpers', 'interstitials'),
	] });
}

sub drift {
	my ($client, $cb) = @_;
	my $p = _prefs();
	my $start = $p->get('drift_start');
	my @items = (
		_play('Start Time-Travel Drift', 'timemachine://drift'),
		_pin($client, 'drift', 'Time-Travel Drift'),
		{ name => "Start Date: $start", type => 'link', items => [
			(map { choice(substr($_, 0, 4), $_ eq $start, 'drift_start', $_) } @STARTS),
			{ name => 'Another date (YYYY-MM-DD)', type => 'search', url => \&startDate },
		] },
		setting('Drift Speed', 'drift_rate'),
		setting('Content Source', 'drift_source'),
		setting('Excluded Genres', 'drift_own_genres'),
		setting('Era Sound (experimental)', 'dsp'),
	);
	push @items, _genres('Its Excluded Genres', 'drift_excluded_genres') if $p->get('drift_own_genres');
	$cb->({ items => \@items });
}

sub startDate {
	my ($client, $cb, $args) = @_;
	my $d = ($args->{search} // '') =~ s/^\s+|\s+$//gr;
	return said($cb, 'A date is written YYYY-MM-DD, like 1965-01-01') unless $d =~ /^(\d{4})-(\d{2})-(\d{2})$/ && Plugins::AudioTimeMachine::Dates::valid($1, $2, $3);
	return said($cb, 'Drift starts in the past') if $d gt Plugins::AudioTimeMachine::Dates::today();
	_prefs()->set(drift_start => $d);
	said($cb, "Drift will start at $d");
}

# Lyrion's genres, each ticked when it is left out; a tap leaves it out or lets it back.
sub genres {
	my ($client, $cb, $args, $pass) = @_;
	my $pref = $pass->{pref};
	my $r = Slim::Control::Request::executeRequest(undef, ['genres', 0, 9999]);
	my @names = sort { lc $a cmp lc $b } grep { defined && length } map { $_->{genre} } @{ ($r && $r->getResult('genres_loop')) || [] };
	my %out = map { (lc($_) => 1) } @{ _prefs()->get($pref) || [] };
	my %seen;
	my @items = map { +{ name => ($out{ lc $_ } ? "\x{2713} " : '') . $_, type => 'link', url => \&toggleGenre, passthrough => [ { pref => $pref, genre => $_ } ], nextWindow => 'refresh' } }
		grep { !$seen{ lc $_ }++ } (@names, grep { my $g = $_; !grep { lc $_ eq $g } @names } sort keys %out);
	return said($cb, 'Lyrion has no genres yet') unless @items;
	$cb->({ items => [ { name => 'Ticked genres are left out', type => 'text' }, @items ] });
}

sub toggleGenre {
	my ($client, $cb, $args, $pass) = @_;
	my ($pref, $g) = @$pass{qw(pref genre)};
	return said($cb, "Couldn\x{2019}t do that") unless $pref && $pref =~ /^(?:drift_)?excluded_genres$/ && defined $g;
	my @now = @{ _prefs()->get($pref) || [] };
	my $was = grep { lc $_ eq lc $g } @now;
	_prefs()->set($pref, $was ? [ grep { lc $_ ne lc $g } @now ] : [ @now, lc $g ]);
	said($cb, $was ? "$g is played again" : "$g is left out");
}

# One choice kept.
sub set {
	my ($client, $cb, $args, $pass) = @_;
	my ($pref, $v) = ref $pass eq 'HASH' ? @$pass{qw(pref value)} : ();
	if (defined $pref && $pref eq 'drift_start') {
		return said($cb, "Couldn\x{2019}t save that") unless ($v // '') =~ /^\d{4}-\d{2}-\d{2}$/;
	}
	elsif (!defined $pref || !$CHOICES{$pref} || !grep { $_->[0] eq ($v // '') } @{ $CHOICES{$pref} }) {
		return said($cb, "Couldn\x{2019}t save that");
	}
	_prefs()->set($pref, $v);
	said($cb, 'Saved: ' . ($pref eq 'drift_start' ? "Drift starts at $v" : _word($pref, $v)));
}

1;

use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use File::Temp qw(tempdir);
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Commands;
use Plugins::AudioTimeMachine::Menu;
use Plugins::AudioTimeMachine::MenuRadio;
use Plugins::AudioTimeMachine::Pins;
use Plugins::AudioTimeMachine::ProtocolHandler;
use Plugins::AudioTimeMachine::HelperManager;

my $dir = tempdir(CLEANUP => 1);
$Stubs::PREFS{'server:cachedir'} = $dir;
Plugins::AudioTimeMachine::Jobs::init();
my $P = sub { $Stubs::PREFS{"plugin.audiotimemachine:$_[0]"} };
my $c = Stubs::Client->new('aa:aa');
@Slim::Player::Client::CLIENTS = ($c);
my $H = 'Plugins::AudioTimeMachine::ProtocolHandler';

# The shortcuts.
for my $u ('timemachine://otd', 'timemachine://drift', 'timemachine://station/fm_80s', 'timemachine://chart/us', 'timemachine://random/1980s', 'timemachine://random/1960s/uk') {
	my ($mode, $p) = $H->can('parse')->($u);
	is($H->can('url')->($mode, $p), $u, "$u read and written back");
}
is_deeply([ $H->can('parse')->($_) ], [], "$_ is not a shortcut") for 'timemachine://station/bbc_radio_1', 'timemachine://random/1985s', 'file:///x.flac', 'timemachine://track/1';
is_deeply([ map { $H->can('title')->($_) } 'timemachine://otd', 'timemachine://station/pirate_60s', 'timemachine://chart/uk', 'timemachine://random/1970s/us' ],
	['On This Day', '60s Pirate Radio', 'UK Number Ones on This Day', 'A Random Day in the 1970s (US)'], 'named');
my %cmd = ('timemachine://otd' => 'audiotimemachine otd_play', 'timemachine://drift' => 'audiotimemachine drift_play',
	'timemachine://station/radio_70s' => 'audiotimemachine station station:radio_70s', 'timemachine://chart/us' => 'audiotimemachine start region:US',
	'timemachine://random/1990s/uk' => 'audiotimemachine random decade:1990s region:UK');
for my $u (sort keys %cmd) {
	$c->{executed} = [];
	is(Stubs::lyrionPlays($H, $c, $u), 'overridden', "$u played as Lyrion plays it: taken over...");
	is(join(' ', @{ $c->{executed}[0] || [] }), $cmd{$u}, '...starts its mode on the player');
}
$c->{executed} = [];
is(Stubs::lyrionPlays($H, $c, 'timemachine://nothing'), 'refused: PROBLEM_OPENING', 'anything else is not played');
ok(!$H->overridePlayback($c, 'timemachine://nothing') && !@{ $c->{executed} }, '...and starts nothing');
is($H->getMetadataFor($c, 'timemachine://drift')->{title}, 'Time-Travel Drift', 'its name in Now Playing');

# Pinning to Home.
Plugins::AudioTimeMachine::Commands::init();
my $r = Slim::Control::Request::cli($c, 'audiotimemachine', 'otd_pin');
is($r->{results}{pinned}, 1, 'pinned');
is_deeply([ map { "$_->{url}|$_->{title}|$_->{type}" } @Slim::Utils::Favorites::FAVS ], ['timemachine://otd|On This Day|audio'], '...a favourite');
is_deeply($Slim::Control::Jive::MENUS{audiotimemachine_otd}{actions}{go}{cmd}, ['audiotimemachine', 'otd_play'], '...on the Home menu of controllers');
ok($Slim::Control::Jive::REFRESHED, '...told to them');
ok($P->('pinned_otd'), '...and kept');
%Slim::Control::Jive::MENUS = ();
Plugins::AudioTimeMachine::Pins::init();
ok($Slim::Control::Jive::MENUS{audiotimemachine_otd} && !$Slim::Control::Jive::MENUS{audiotimemachine_drift}, 'back on Home after a restart, only what was pinned');
is(Slim::Control::Request::cli($c, 'audiotimemachine', 'otd_pin')->{results}{pinned}, 0, 'unpinned');
ok(!@Slim::Utils::Favorites::FAVS && !$Slim::Control::Jive::MENUS{audiotimemachine_otd} && !$P->('pinned_otd'), '...everywhere');
{
	local $Slim::Utils::Favorites::ENABLED = 0;
	is(Plugins::AudioTimeMachine::Pins::toggle($c, 'drift'), 1, 'favourites off: pinned on Home all the same');
	Plugins::AudioTimeMachine::Pins::toggle($c, 'drift');
}

# The menus.
my $got;
my $cb = sub { $got = shift };
Plugins::AudioTimeMachine::Menu::feed($c, $cb);
is_deeply([ map { $_->{name} } @{ $got->{items} } ], ['On This Day', 'Time-Travel Drift', 'Historical Radio & Charts', 'Library Date Index'], 'the app');
Plugins::AudioTimeMachine::Menu::otd($c, $cb);
my @it = @{ $got->{items} };
is_deeply([ @{ $it[0] }{qw(type url on_select)} ], ['audio', 'timemachine://otd', 'play'], 'On This Day plays at a touch');
is($it[1]{name}, "Pin \x{201C}On This Day\x{201D} to Home", 'and can be pinned');
is($it[2]{name}, 'Play: Tracks', 'its settings, as they are');
is_deeply([ map { $_->{name} } @{ $it[2]{items} } ], ["\x{2713} Tracks", 'Full Albums'], '...the one kept ticked');
my $said;
my $sayCb = sub { $said = $_[0]{items}[0]{name} };
$it[2]{items}[1]{url}->($c, $sayCb, {}, @{ $it[2]{items}[1]{passthrough} });
is_deeply([ $P->('otd_unit'), $said ], ['albums', 'Saved: Full Albums'], 'a choice kept');
Plugins::AudioTimeMachine::Menu::set($c, $sayCb, {}, { pref => 'otd_unit', value => 'singles' });
is_deeply([ $P->('otd_unit'), $said ], ['albums', "Couldn\x{2019}t save that"], 'never a value that isn\'t one');
Plugins::AudioTimeMachine::Menu::set($c, $sayCb, {}, { pref => 'charts_dir', value => '/etc' });
is($P->('charts_dir'), '', '...nor a setting the menus don\'t have');

$Stubs::ANSWERS{'genres'} = { genres_loop => [ map { { genre => $_ } } 'Rock', 'Christmas' ] };
Plugins::AudioTimeMachine::Menu::genres($c, $cb, {}, { pref => 'excluded_genres' });
is_deeply([ map { $_->{name} } @{ $got->{items} } ], ['Ticked genres are left out', 'Christmas', 'Rock'], 'Lyrion\'s genres');
Plugins::AudioTimeMachine::Menu::toggleGenre($c, $sayCb, {}, $got->{items}[1]{passthrough}[0]);
is_deeply([ $P->('excluded_genres'), $said ], [['christmas'], 'Christmas is left out'], 'one left out');
Plugins::AudioTimeMachine::Menu::genres($c, $cb, {}, { pref => 'excluded_genres' });
is($got->{items}[1]{name}, "\x{2713} Christmas", '...ticked');
Plugins::AudioTimeMachine::Menu::toggleGenre($c, $sayCb, {}, { pref => 'excluded_genres', genre => 'Christmas' });
is_deeply($P->('excluded_genres'), [], '...and let back');
Plugins::AudioTimeMachine::Menu::toggleGenre($c, $sayCb, {}, { pref => 'otd_unit', genre => 'Christmas' });
is($P->('otd_unit'), 'albums', 'never another setting');

Plugins::AudioTimeMachine::Menu::drift($c, $cb);
is($got->{items}[2]{name}, 'Start Date: 1965-01-01', 'Drift\'s start date');
is(scalar @{ $got->{items} }, 7, 'Drift sharing On This Day\'s genres');
$Stubs::PREFS{'plugin.audiotimemachine:drift_own_genres'} = 1;
Plugins::AudioTimeMachine::Menu::drift($c, $cb);
is($got->{items}[-1]{name}, 'Its Excluded Genres: none left out', 'or its own');
Plugins::AudioTimeMachine::Menu::startDate($c, $sayCb, { search => ' 1972-06-30 ' });
is($P->('drift_start'), '1972-06-30', 'a start date typed');
Plugins::AudioTimeMachine::Menu::startDate($c, $sayCb, { search => '1972-06-31' });
is_deeply([ $P->('drift_start'), $said ], ['1972-06-30', 'A date is written YYYY-MM-DD, like 1965-01-01'], 'never a date that isn\'t one');
Plugins::AudioTimeMachine::Menu::startDate($c, $sayCb, { search => '2999-01-01' });
is($P->('drift_start'), '1972-06-30', '...nor one to come');

Plugins::AudioTimeMachine::MenuRadio::menu($c, $cb);
is_deeply([ map { $_->{url} } @{ $got->{items}[0]{items} } ], [ map { "timemachine://station/$_" } qw(pirate_60s radio_70s fm_80s radio_90s radio_00s) ], 'the era stations');
like($got->{items}[-1]{name}, qr/Wikipedia.*CC BY-SA/, 'Wikipedia credited');
$c->{executed} = [];
Plugins::AudioTimeMachine::MenuRadio::chartFor($c, $cb, { search => '1984-10-20' });
is(join(' ', @{ $c->{executed}[0] }), 'audiotimemachine start date:1984-10-20', 'the chart for a date typed');

my $status = Plugins::AudioTimeMachine::HelperManager::statusFile();
my $write = sub { open(my $fh, '>', $status) or die; print $fh shift; close $fh };
$write->('{"status":"ok","indexed_tracks":9,"exact_dates":6,"month_dates":7,"exact_pct":66.6,"by_source":{"tag":4,"album":2},"built_at":' . (time() - 7200) . '}');
Plugins::AudioTimeMachine::MenuRadio::index($c, $cb);
is_deeply([ map { $_->{name} } @{ $got->{items} } ], ['9 tracks; 6 with a release day (66.6%)', '7 with a release month', '4 by their tags, 2 by their album', 'Built 2 hours ago', 'Build the Index Again Now'], 'the index, as it is');
unlink $status;
Plugins::AudioTimeMachine::MenuRadio::index($c, $cb);
is($got->{items}[0]{name}, 'Not built yet', '...not yet built');
done_testing;

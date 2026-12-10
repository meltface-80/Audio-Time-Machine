use strict;
use warnings;
use Time::HiRes ();
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use Index;
use File::Temp qw(tempdir);
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Player;
use Plugins::AudioTimeMachine::Commands;
use Plugins::AudioTimeMachine::Indexing;
use Plugins::AudioTimeMachine::PlayerState;
use Plugins::AudioTimeMachine::HelperManager;
use Plugins::AudioTimeMachine::Dates;

my $dir = tempdir(CLEANUP => 1);
$Stubs::PREFS{'server:cachedir'} = $dir;
Plugins::AudioTimeMachine::Jobs::init();
$Stubs::PREFS{'plugin.audiotimemachine:tts'} = 'off';
my $c = Stubs::Client->new('aa:aa');
@Slim::Player::Client::CLIENTS = ($c);
my $S = sub { Plugins::AudioTimeMachine::PlayerState::get($c) };

# The helpers stood in for: what was asked, answered by the test.
my (@asked, @indexed, @indexedCb);
no warnings 'redefine';
*Plugins::AudioTimeMachine::HelperManager::resolve = sub { push @asked, { id => $_[0], job => $_[1], cb => $_[2] }; 1 };
*Plugins::AudioTimeMachine::CatalogFinder::run = sub { 0 };   # what follows a build: its own tests (t/56, t/57)
*Plugins::AudioTimeMachine::HelperManager::index = sub { push @indexed, { @_[1 .. $#_] }; push @indexedCb, $_[0]; 1 };
use warnings 'redefine';
my $answer = sub { my ($n, @items) = @_; my $q = $asked[$n]; $q->{cb}->({ status => 'ok', client_id => $q->{id}, epoch_id => $q->{job}{epoch_id}, target_date => $q->{job}{target_date}, items => \@items, found => scalar @items }) };
my $requests = sub { my @r = map { join(' ', @{ $_->{words} }) . ' <' . ($_->{source} // '') . '>' } @{ $c->{requests} || [] }; $c->{requests} = []; \@r };

Plugins::AudioTimeMachine::Player::init(Slim::Utils::Log::logger('plugin.audiotimemachine'));
Plugins::AudioTimeMachine::Commands::init();

# Jobs from the settings.
my $today = Plugins::AudioTimeMachine::Dates::today();
my $j = Plugins::AudioTimeMachine::Jobs::build($c, 'on_this_day', {});
is_deeply([ @$j{qw(mode target_date otd_unit otd_order limit interstitial_freq region wiki)} ], ['on_this_day', $today, 'tracks', 'shuffle', 25, 3, 'UK', 1], 'On This Day from the defaults');
ok(!exists $j->{min_year} && !exists $j->{tts}, '...all years, no speech program when speech is off');
$Stubs::PREFS{'plugin.audiotimemachine:year_span'} = '1980-1999';
$Stubs::PREFS{'plugin.audiotimemachine:excluded_genres'} = ['Christmas', 'Spoken Word'];
$j = Plugins::AudioTimeMachine::Jobs::build($c, 'on_this_day', { date => '2026-06-30', unit => 'albums' });
is_deeply([ @$j{qw(target_date otd_unit min_year max_year)}, $j->{excluded_genres} ], ['2026-06-30', 'albums', 1980, 1999, ['christmas', 'spoken word']], 'what was asked, the year span and the genres left out');
$Stubs::PREFS{'plugin.audiotimemachine:interstitials'} = 0;
is(Plugins::AudioTimeMachine::Jobs::build($c, 'chart', {})->{interstitial_freq}, 0, 'bumpers off');
$Stubs::PREFS{'plugin.audiotimemachine:interstitials'} = 1;

# The speech program found where Lyrion or the PATH has it.
my $bin = tempdir(CLEANUP => 1);
for my $p ('espeak-ng', 'piper') { open(my $fh, '>', "$bin/$p") or die; close $fh; chmod 0755, "$bin/$p" }
{
	local $ENV{PATH} = $bin;
	local %Slim::Utils::Misc::BIN = (sox => "$bin/espeak-ng");
	$Stubs::PREFS{'plugin.audiotimemachine:tts'} = 'auto';
	is_deeply(Plugins::AudioTimeMachine::Jobs::tts(), { engine => 'espeak-ng', path => "$bin/espeak-ng", sox => "$bin/espeak-ng" }, 'espeak-ng found, with SoX');
	open(my $fh, '>', "$dir/voice.onnx"); close $fh;
	$Stubs::PREFS{'plugin.audiotimemachine:piper_model'} = "$dir/voice.onnx";
	is(Plugins::AudioTimeMachine::Jobs::tts()->{engine}, 'piper', 'piper when it has a voice model');
	$Stubs::PREFS{'plugin.audiotimemachine:tts'} = 'espeak';
	is(Plugins::AudioTimeMachine::Jobs::tts(), undef, 'none when the one chosen is not there');
	$Stubs::PREFS{'plugin.audiotimemachine:tts'} = 'off';
}

# Starting: the answer loaded in order, as the plugin's own changes.
Plugins::AudioTimeMachine::Player::start($c, 'on_this_day', {});
is($asked[0]{job}{mode}, 'on_this_day', 'the resolver asked');
$answer->(0, { type => 'interstitial', text => 'December 10, 1973' }, { type => 'track', track_id => 1 },
	{ type => 'interstitial', text => '1984', file => "$dir/voice.onnx" }, { type => 'track', track_id => 2 }, { type => 'track', track_id => 3, label => 'UK #1, Dec 1984' });
is_deeply($requests->(), ['playlistcontrol cmd:load track_id:1 <PLUGIN_AUDIOTIMEMACHINE>', "playlist add file://$dir/voice.onnx <PLUGIN_AUDIOTIMEMACHINE>",
	'playlistcontrol cmd:add track_id:2,3 <PLUGIN_AUDIOTIMEMACHINE>'], 'tracks by id in order, a spoken bumper by its file');
is_deeply($S->()->{played}, [1, 2, 3], 'the tracks kept as played');

# Playlist events.
@{$c}{qw(playlist index)} = ([1, "file://$dir/voice.onnx", 2, 3], 0);
Slim::Control::Request::notify($c, 'playlist', 'newsong');
is_deeply($c->{shown}[-1]{line}, ['PLUGIN_AUDIOTIMEMACHINE', 'December 10, 1973'], 'a bumper with no voice shown as its track starts');
$c->{shown} = [];
Slim::Control::Request::notify($c, 'playlist', 'newsong');
is_deeply($c->{shown}, [], '...once');
Slim::Control::Request::notify($c, 'playlist', 'loadtracks');
is($S->()->{mode}, 'on_this_day', 'Lyrion\'s own step of the plugin\'s load (its loadtracks), the playlist holding only what was queued: not a replacement');
$c->{playlist} = [1, 2, 7];
Slim::Control::Request::notify($c, 'playlist', 'loadtracks');
is($S->()->{mode}, '', 'the playlist replaced by someone else, however soon after the plugin\'s own changes: the mode ends');
Plugins::AudioTimeMachine::Player::start($c, 'on_this_day', {});
$answer->($#asked, { type => 'track', track_id => 1 });
$requests->();
$c->{playlist} = [];
Slim::Control::Request::notify($c, 'playlist', 'clear');
is($S->()->{mode}, '', 'the playlist cleared: the mode ends');

# Started by a shortcut: Lyrion's notices of the playlist play that led to it come after the mode began.
Plugins::AudioTimeMachine::Player::start($c, 'drift', {});
$c->{playlist} = ['timemachine://drift'];
Slim::Control::Request::notify($c, 'playlist', 'clear');
is($S->()->{mode}, 'drift', 'started: the notices of what led to it (the shortcut still the playlist) are not a replacement');
Slim::Control::Request::notify($c, 'playlist', 'play', 'timemachine://drift');
is($S->()->{mode}, 'drift', '...nor, later, Lyrion\'s notice of the shortcut itself played');
Slim::Control::Request::notify($c, 'playlist', 'play', ['timemachine://otd', 'qobuz://1.flac']);
is($S->()->{mode}, 'drift', '...the first of a list (Lyrion\'s menus)');
$answer->($#asked, { type => 'track', track_id => 5 });
is_deeply($requests->(), ['playlistcontrol cmd:load track_id:5 <PLUGIN_AUDIOTIMEMACHINE>'], '...and what was chosen plays');
$c->{playlist} = [5];
Slim::Control::Request::notify($c, 'playlist', 'loadtracks');
is($S->()->{mode}, 'drift', '...nor Lyrion\'s own step of its load');
$c->{playlist} = ['qobuz://7.flac'];
Slim::Control::Request::notify($c, 'playlist', 'play', 'qobuz://7.flac');
is($S->()->{mode}, '', 'another URL played: the mode ends');

# Nothing to play.
Plugins::AudioTimeMachine::Player::start($c, 'on_this_day', { date => '2026-06-30' });
$asked[-1]{cb}->({ status => 'ok', client_id => 'aa:aa', epoch_id => $asked[-1]{job}{epoch_id}, items => [], note => 'nothing in the library was released on June 30' });
is_deeply($c->{shown}[-1]{line}, ['PLUGIN_AUDIOTIMEMACHINE', 'Nothing in the library was released on June 30'], 'nothing found: said on the player');
ok((grep { $_->[0] eq 'warn' && $_->[1] =~ /on_this_day on .*: nothing in the library was released on June 30/ } @Stubs::LOG), '...and in the server log, as it logs by default');
is($S->()->{mode}, '', '...and the mode not begun');
is_deeply($requests->(), [], '...the playlist untouched');

# Drift: its clock, and more tracks as they run low.
my $r = Slim::Control::Request::cli($c, 'audiotimemachine', 'drift_play', 'start_date:1973-12-10', 'rate:month');
is($r->{status}, 'done', 'drift_play');
is_deeply([ @{ $asked[-1]{job} }{qw(mode target_date limit)} ], ['drift', '1973-12-10', 6], 'Drift starts at its date with a few tracks');
$answer->($#asked, map { { type => 'track', track_id => $_ } } 10 .. 15);
@{$c}{qw(playlist index playing)} = ([10 .. 15], 1, 1);
my $n = @asked;
Slim::Control::Request::notify($c, 'playlist', 'newsong');
is(scalar @asked, $n, 'four left: nothing more asked');
$S->()->{drift_elapsed_secs} = 5400;
$c->{index} = 2;
Slim::Control::Request::notify($c, 'playlist', 'newsong');
is(scalar @asked, $n + 1, 'three left: more asked');
is_deeply([ @{ $asked[-1]{job} }{qw(target_date limit)}, $asked[-1]{job}{exclude_ids} ], ['1974-01-25', 4, [10 .. 15]], '...for the date Drift has reached, none played again');
Slim::Control::Request::notify($c, 'playlist', 'newsong');
is(scalar @asked, $n + 1, '...once while it is choosing');
$answer->($#asked, map { { type => 'track', track_id => $_ } } 16, 17);
is_deeply($requests->()->[-1], 'playlistcontrol cmd:add track_id:16,17 <PLUGIN_AUDIOTIMEMACHINE>', '...added after the rest');
my $before = $S->()->{drift_elapsed_secs};
$S->()->{last_tick} = time() - 30;
@Stubs::TIMERS = grep { $_->{code} == \&Plugins::AudioTimeMachine::Player::_tick } @Stubs::TIMERS;
Stubs::runOne();
cmp_ok($S->()->{drift_elapsed_secs}, '>=', $before + 30, 'Drift\'s clock moves while the player plays');
ok((grep { $_->{code} == \&Plugins::AudioTimeMachine::Player::_tick } @Stubs::TIMERS), '...and looks again');

# Commands.
$r = Slim::Control::Request::cli($c, 'audiotimemachine', 'status');
is_deeply([ @{ $r->{results} }{qw(mode drift_date drift_rate queue)} ], ['drift', '1974-01-25', 'month', 3], 'status: the mode, Drift\'s date and rate, the tracks queued');
is(Slim::Control::Request::cli(undef, 'audiotimemachine', 'otd_play')->{status}, 'badparams', 'playing needs a player');
is(Slim::Control::Request::cli($c, 'audiotimemachine', 'otd_play', 'date:2026-02-30')->{status}, 'badparams', 'never a date that is not one');
is(Slim::Control::Request::cli($c, 'audiotimemachine', 'drift_play', 'rate:decade')->{status}, 'badparams', 'never a rate that is not one');
is(Slim::Control::Request::cli($c, 'audiotimemachine', 'station', 'station:bbc')->{status}, 'badparams', 'never a station that is not one');
$r = Slim::Control::Request::cli($c, 'audiotimemachine', 'station', 'station:fm_80s');
is_deeply([ $r->{status}, @{ $asked[-1]{job} }{qw(mode station)} ], ['done', 'station', 'fm_80s'], 'a station');
$r = Slim::Control::Request::cli($c, 'audiotimemachine', 'start', 'date:1984-10-20', 'region:us');
is_deeply([ @{ $asked[-1]{job} }{qw(mode target_date region)} ], ['chart', '1984-10-20', 'US'], 'a chart for a date');
my @days = map { Slim::Control::Request::cli($c, 'audiotimemachine', 'random', 'decade:1980s'); $asked[-1]{job}{target_date} } 1 .. 20;
is_deeply([ grep { !/^198\d-\d\d-\d\d$/ || !Plugins::AudioTimeMachine::Dates::valid(split /-/) } @days ], [], 'random: real days of the 80s');
like(Plugins::AudioTimeMachine::Commands::randomDate('2020s'), qr/^202\d/, 'a random day of this decade...');
is_deeply([ grep { $_ gt $today } map { Plugins::AudioTimeMachine::Commands::randomDate('2020s') } 1 .. 50 ], [], '...never in the future');
Slim::Control::Request::cli($c, 'audiotimemachine', 'stop');
is($S->()->{mode}, '', 'stop');

# The index: built when there is none, after a scan, and when asked.
@Stubs::TIMERS = ();
Plugins::AudioTimeMachine::Indexing::init();
ok((grep { $_->{code} == \&Plugins::AudioTimeMachine::Indexing::_soon && $_->{at} > time() + 50 } @Stubs::TIMERS), 'no index: built a minute after Lyrion starts');
Slim::Control::Request::notify(undef, 'rescan', 'done');
my @soon = grep { $_->{code} == \&Plugins::AudioTimeMachine::Indexing::_soon } @Stubs::TIMERS;
ok(@soon == 1 && $soon[0]{at} <= Time::HiRes::time() + 10, 'a scan ended: built ten seconds later, once');
Stubs::runTimers();
is_deeply($indexed[-1], { musicbrainz => 1, ua => Plugins::AudioTimeMachine::Jobs::ua() }, 'with MusicBrainz as set');
$indexedCb[-1]->({ status => 'ok', indexed_tracks => 1, exact_dates => 0 });
is(Plugins::AudioTimeMachine::Jobs::prefs()->get('index_format'), Plugins::AudioTimeMachine::Indexing::FORMAT, 'built: kept with how it was built');
Index::make(Plugins::AudioTimeMachine::HelperManager::indexFile(), []);   # an index, newer than any scan
my $soon = sub { @Stubs::TIMERS = (); Plugins::AudioTimeMachine::Indexing::init(); scalar grep { $_->{code} == \&Plugins::AudioTimeMachine::Indexing::_soon } @Stubs::TIMERS };
is($soon->(), 0, 'an index built this way, and no scan since: not built again (an update that leaves it as it was)');
my $ip = Plugins::AudioTimeMachine::Jobs::prefs();
$ip->set('index_format', Plugins::AudioTimeMachine::Indexing::FORMAT() - 1);
is($soon->(), 1, 'one built another way (an update that changed how): built again a minute after Lyrion starts');
$ip->set('index_format', undef);
$ip->set('index_version', '0.0.3');
is(Plugins::AudioTimeMachine::Indexing::built(), 1, '...one 0.0.3 built, before the format was kept: format 1');
$ip->set('index_version', '0.0.1');
is(Plugins::AudioTimeMachine::Indexing::built(), 0, '...one 0.0.1 built: not known');
is($soon->(), 1, '...so built again');
$ip->set('index_format', Plugins::AudioTimeMachine::Indexing::FORMAT());
$r = Slim::Control::Request::cli(undef, 'audiotimemachine', 'reindex');
is_deeply([ $r->{results}{started}, scalar @indexed ], [1, 2], 'reindex');
# a scan that ends while the index is being built: built again once that build ends (what it read may be older)
{
	no warnings 'redefine';
	my $busy = 1;
	local *Plugins::AudioTimeMachine::HelperManager::running = sub { $_[0] eq 'index' ? $busy : 0 };
	@Stubs::TIMERS = ();
	Slim::Control::Request::notify(undef, 'rescan', 'done');
	Stubs::runTimers();
	is(scalar @indexed, 2, 'a scan ended while the index is built: not two builds at once');
	$busy = 0;
	$indexedCb[-1]->({ status => 'ok', indexed_tracks => 1, exact_dates => 0 });
	Stubs::runTimers();
	is(scalar @indexed, 3, '...built again once that build ends');
	$indexedCb[-1]->(undef, 'it failed');
	Stubs::runTimers();
	is(scalar @indexed, 3, '...once');
	$busy = 1;
	Slim::Control::Request::notify(undef, 'rescan', 'done');
	Stubs::runTimers();
	$busy = 0;
	$indexedCb[-1]->(undef, 'it failed');
	Stubs::runTimers();
	is(scalar @indexed, 4, '...also when that build failed');
}
open(my $fh, '>', Plugins::AudioTimeMachine::HelperManager::statusFile()) or die;
print $fh '{"status":"ok","indexed_tracks":9,"exact_dates":6,"exact_pct":66.6}'; close $fh;
$r = Slim::Control::Request::cli(undef, 'audiotimemachine', 'status');
is_deeply([ @{ $r->{results} }{qw(index_status index_indexed_tracks index_exact_pct)} ], ['ok', 9, 66.6], 'status: the index\'s');
open($fh, '>', Plugins::AudioTimeMachine::HelperManager::statusFile()) or die; print $fh '{"status":"running"}'; close $fh;
is(Plugins::AudioTimeMachine::Indexing::status()->{status}, 'error', 'an indexer that stopped part way is not "running"');
done_testing;

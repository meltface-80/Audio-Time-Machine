use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use File::Temp qw(tempdir);
use DBI;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Player;
use Plugins::AudioTimeMachine::PlayerState;
use Plugins::AudioTimeMachine::Resolver;
use Plugins::AudioTimeMachine::Services;

# Four streaming plugins as their sources have them: each answers only through its callback, later (a timer), as an
# HTTP answer would come.
my (%SEARCHED, %RESULT, %HANDLER_ARGS);
sub later { my $cb = shift; my @a = @_; Slim::Utils::Timers::setTimer(undef, time(), sub { $cb->(@a) }) }
package Stubs::Svc;
sub new { my ($c, $name) = @_; bless { name => $name }, $c }
package Plugins::Qobuz::Plugin;
sub getAPIHandler { $HANDLER_ARGS{qobuz} = [@_]; Stubs::QobuzApi->new('qobuz') }
package Plugins::Qobuz::API::Common;
our $ACCOUNT = 1;
sub hasAccount { $ACCOUNT }
sub getUrl { my (undef, $client, $t) = @_; 'qobuz://' . (ref $t ? $t->{id} : $t) . '.flac' }
package Stubs::QobuzApi;
our @ISA = ('Stubs::Svc');
sub search { my ($s, $cb, $q, $type, $args) = @_; push @{ $SEARCHED{qobuz} }, [$q, $type, $args]; my $r = $RESULT{qobuz};
	die "Qobuz broke\n" if ($r // '') eq 'die'; return if ($r // '') eq 'silent'; main::later($cb, $r) }
package Plugins::TIDAL::Plugin;
sub getAPIHandler { Stubs::TidalApi->new('tidal') }
package Plugins::TIDAL::API;
sub getFormat { 'flc' }
package Stubs::TidalApi;
our @ISA = ('Stubs::Svc');
our $TOKEN = 'tok';
sub getToken { my ($s, $cb) = @_; main::later($cb, $TOKEN) }
sub search { my ($s, $cb, $args) = @_; push @{ $SEARCHED{tidal} }, $args; main::later($cb, $RESULT{tidal}) }
sub album { my ($s, $cb, $id) = @_; main::later($cb, $id eq '7' ? { id => 7, releaseDate => '1973-03-01' } : { error => 'no' }) }
package Plugins::Deezer::Plugin;
sub getAPIHandler { Stubs::DeezerApi->new('deezer') }
package Plugins::Deezer::API;
sub getFormat { 'mp3' }
package Stubs::DeezerApi;
our @ISA = ('Stubs::Svc');
sub search { my ($s, $cb, $args) = @_; push @{ $SEARCHED{deezer} }, $args; main::later($cb, $RESULT{deezer}) }
sub album { my ($s, $cb, $id) = @_; main::later($cb, { id => $id, release_date => '1977-01-23' }) }
package Plugins::Spotty::Plugin;
sub getAPIHandler { my ($class, $client) = @_; $HANDLER_ARGS{spotify} = [@_]; Stubs::SpottyApi->new('spotify') }
package Stubs::SpottyApi;
our @ISA = ('Stubs::Svc');
sub search { my ($s, $cb, $args) = @_; push @{ $SEARCHED{spotify} }, $args; main::later($cb, $RESULT{spotify}) }
sub album { my ($s, $cb, $args) = @_; main::later($cb, { uri => $args->{uri}, release_date => $args->{uri} eq 'spotify:album:y' ? '1971' : '1971-02-01' }) }
package main;

my $dir = tempdir(CLEANUP => 1);
$Stubs::PREFS{'server:cachedir'} = $dir;
Plugins::AudioTimeMachine::Jobs::init();
my $c = Stubs::Client->new('aa:aa');
@Slim::Player::Client::CLIENTS = ($c);
my $P = sub { $Stubs::PREFS{"plugin.audiotimemachine:$_[0]"} = $_[1] };
my %on = map { ($_ => 1) } qw(Plugins::Qobuz::Plugin Plugins::TIDAL::Plugin Plugins::Deezer::Plugin Plugins::Spotty::Plugin);
my $enable = sub { %Slim::Utils::PluginManager::ENABLED = map { ($_ => 1) } @_ };
my $find = sub {
	my ($want) = @_;
	my @got;
	Plugins::AudioTimeMachine::Services::find($c, $want, sub { @got = @_ });
	Stubs::runTimers();
	return @got;
};
my $reset = sub { %SEARCHED = (); %RESULT = (); Plugins::AudioTimeMachine::Services::forget(); @Stubs::TIMERS = () };

# The order asked in.
is_deeply([ Plugins::AudioTimeMachine::Services::order() ], [qw(qobuz tidal deezer spotify)], 'Qobuz, TIDAL, Deezer, Spotify unless changed');
$P->(svc_spotify => 1); $P->(svc_qobuz => 3); $P->(svc_deezer => 0);
is_deeply([ Plugins::AudioTimeMachine::Services::order() ], [qw(spotify tidal qobuz)], 'as set; a service set to never is not asked');
$P->($_->[0], $_->[1]) for [svc_qobuz => 1], [svc_tidal => 2], [svc_deezer => 3], [svc_spotify => 4];

# Whether any can be asked.
$enable->();
ok(!Plugins::AudioTimeMachine::Services::available($c), 'none enabled: none to ask');
$enable->('Plugins::Deezer::Plugin');
ok(Plugins::AudioTimeMachine::Services::available($c), 'one enabled: there is one');
$P->(svc_share => 0);
ok(!Plugins::AudioTimeMachine::Services::available($c), 'services set to 0%: none asked');
my @got = $find->({ artist => 'ABBA', title => 'Waterloo' });
is_deeply([ $got[0], scalar keys %SEARCHED ], [undef, 0], '...and nothing searched for');
$P->(svc_share => 50);

# Each service's answer read as its plugin gives it.
$enable->(keys %on);
$RESULT{qobuz} = { tracks => { items => [
	{ id => 11, title => 'Waterloo', duration => 168, performer => { name => 'ABBA' }, album => { title => 'Gold', release_date_original => '1992-09-21', release_date_stream => '2014-01-01' } },
	{ id => 12, title => 'Waterloo', duration => 166, performer => { name => 'ABBA' }, album => { title => 'Waterloo', release_date_original => '1974-03-04' } },
	{ id => 13, title => 'Waterloo Sunset', duration => 200, performer => { name => 'The Kinks' }, album => { title => 'Something Else' } },
	{ id => 14, title => 'Waterloo', performer => { name => 'ABBA' }, streamable => 0, album => {} } ] } };
@got = $find->({ artist => 'Abba', title => 'Waterloo', year => 1974 });
is_deeply($got[0], { url => 'qobuz://12.flac', title => 'Waterloo', artist => 'ABBA', album => 'Waterloo', secs => 166, date => '1974-03-04', service => 'qobuz' },
	'Qobuz: the same song, from the album released nearest the year wanted, by its original date');
is_deeply($SEARCHED{qobuz}[0], ['Abba Waterloo', 'tracks', { limit => 10, _dontPreCache => 1 }], '...asked for its raw answer');
is(scalar keys %SEARCHED, 1, '...and the next service not asked');
$reset->();
$RESULT{qobuz} = { tracks => { items => [ { id => 13, title => 'Waterloo Sunset', performer => { name => 'The Kinks' } },
	{ id => 18, title => 'Waterloo', performer => { name => 'Stonewall Jackson' } } ] } };
$RESULT{tidal} = [ { id => 21, title => 'Waterloo', artist => { name => 'ABBA' }, album => 'Waterloo', duration => 167 } ];
@got = $find->({ artist => 'ABBA', title => 'Waterloo' });
is_deeply([ $got[0]{url}, $got[0]{service} ], ['tidal://21.flc', 'tidal'], 'not on Qobuz (another\'s song of that name isn\'t it): TIDAL, in its own format');
is_deeply($SEARCHED{tidal}[0], { type => 'tracks', search => 'ABBA Waterloo', limit => 10 }, '...searched for its tracks');
$reset->();
$enable->(grep { !/Qobuz|TIDAL/ } keys %on);
$RESULT{deezer} = [ { id => 31, title => 'Waterloo', artist => { name => 'ABBA' }, album => { title => 'Waterloo', release_date => '1974-03-04' }, duration => 168 } ];
@got = $find->({ artist => 'ABBA', title => 'Waterloo' });
is_deeply([ @{ $got[0] }{qw(url date)} ], ['deezer://31.mp3', '1974-03-04'], 'Deezer');
$reset->();
$enable->('Plugins::Spotty::Plugin');
$RESULT{spotify} = [ { uri => 'spotify:track:41', name => 'Waterloo', artists => [ { name => 'ABBA' } ], album => { name => 'Waterloo', release_date => '1974' }, duration_ms => 168500 } ];
@got = $find->({ artist => 'ABBA', title => 'Wa"terloo' });
is_deeply([ @{ $got[0] }{qw(url secs date)} ], ['spotify:track:41', 168, '1974'], 'Spotify');
is_deeply([ $SEARCHED{spotify}[0]{query}, $HANDLER_ARGS{spotify}[1] ], ['artist:"ABBA" track:"Waterloo"', $c], '...by its fields, without quotes in them, for the player');

# What is found is kept; what is not, a while; a service that doesn't answer is asked again.
$reset->();
$enable->('Plugins::Qobuz::Plugin');
$RESULT{qobuz} = { tracks => { items => [ { id => 12, title => 'Waterloo', performer => { name => 'ABBA' } } ] } };
$find->({ artist => 'ABBA', title => 'Waterloo' });
@got = $find->({ artist => 'abba', title => 'WATERLOO' });
is_deeply([ $got[0]{url}, scalar @{ $SEARCHED{qobuz} } ], ['qobuz://12.flac', 1], 'found once, kept');
$RESULT{qobuz} = { tracks => { items => [] } };
$find->({ artist => 'Nobody', title => 'Nothing' }) for 1 .. 2;
is(scalar @{ $SEARCHED{qobuz} }, 2, 'not found: not searched for again at once');
$RESULT{qobuz} = 'silent';
@got = $find->({ artist => 'Someone', title => 'Something' });
is_deeply([ $got[0], $got[1] ], [undef, 'Qobuz did not answer in time'], 'a service that never answers: given up on in time');
$RESULT{qobuz} = { tracks => { items => [ { id => 15, title => 'Something', performer => { name => 'Someone' } } ] } };
@got = $find->({ artist => 'Someone', title => 'Something' });
is($got[0]{url}, 'qobuz://15.flac', '...and asked again next time');
$reset->();
$enable->('Plugins::Qobuz::Plugin', 'Plugins::Deezer::Plugin');
$RESULT{qobuz} = 'die';
$RESULT{deezer} = [ { id => 31, title => 'Waterloo', artist => { name => 'ABBA' }, album => {} } ];
@got = $find->({ artist => 'ABBA', title => 'Waterloo' });
is($got[0]{url}, 'deezer://31.mp3', 'a plugin that fails: caught, and the next asked');
$reset->();
$Plugins::Qobuz::API::Common::ACCOUNT = 0;
$enable->('Plugins::Qobuz::Plugin');
@got = $find->({ artist => 'ABBA', title => 'Waterloo' });
is_deeply([ $got[0], $SEARCHED{qobuz} ], [undef, undef], 'no Qobuz account: not asked');
$Plugins::Qobuz::API::Common::ACCOUNT = 1;
$reset->();
$Stubs::TidalApi::TOKEN = undef;
$enable->('Plugins::TIDAL::Plugin');
@got = $find->({ artist => 'ABBA', title => 'Waterloo' });
is_deeply([ $got[0], $got[1], $SEARCHED{tidal} ], [undef, 'TIDAL is not signed in', undef], 'TIDAL signed out: said, not taken for "no songs"');
$Stubs::TidalApi::TOKEN = 'tok';

# An album's release date, as each service has it.
my $date = sub { my @a = @_; my @r; Plugins::AudioTimeMachine::ServiceApi::albumDate($a[0], $c, @a[1 .. 3], sub { @r = @_ }); Stubs::runTimers(); \@r };
$enable->(keys %on);
$RESULT{qobuz} = { albums => { items => [ { id => 'x1', release_date_original => '2011-01-01' }, { id => 'x2', release_date_original => '1973-03-01', release_date_stream => '2011-05-05' } ] } };
is_deeply($date->('qobuz', 'x2', 'Pink "Floyd', 'Dark Side'), ['1973-03-01'], 'Qobuz: the album\'s original release, found by its id in an album search');
is_deeply($SEARCHED{qobuz}[-1], ['Pink Floyd Dark Side', 'albums', { limit => 10, _dontPreCache => 1 }], '...its raw answer');
is_deeply($date->('qobuz', 'x9', 'A', 'B'), [''], '...none when it isn\'t among them');
$RESULT{qobuz} = { albums => { items => [ { id => 'y1', title => 'Dark Side (2011 Remaster)', artist => { name => 'Pink Floyd' }, release_date_original => '2011-01-01' },
	{ id => 'y2', title => 'Dark Side (Deluxe Edition)', artist => { name => 'Pink Floyd' }, release_date_original => '1973-03-01' },
	{ id => 'y3', title => 'Dark Side', artist => { name => 'Pink Floyd Tribute' }, release_date_original => '1960-01-01' },
	{ id => 'y4', title => 'Wish You Were Here', artist => { name => 'Pink Floyd' }, release_date_original => '1965-09-12' } ] } };
is_deeply($date->('qobuz', 'x2', 'Pink Floyd', 'Dark Side'), ['1973-03-01'], '...else the earliest of its other editions: the same artist and title');
is_deeply($date->('tidal', '7', 'A', 'B'), ['1973-03-01'], 'TIDAL: the album\'s');
is_deeply($date->('tidal', '8', 'A', 'B'), [undef, 'TIDAL has no such album'], '...and one it hasn\'t');
is_deeply($date->('deezer', '5', 'A', 'B'), ['1977-01-23'], 'Deezer');
is_deeply($date->('spotify', 'z', 'A', 'B'), ['1971-02-01'], 'Spotify');
is_deeply($date->('spotify', 'y', 'A', 'B'), ['1971'], '...a year only, as it has it');
$reset->();

# The resolver: a chart's songs the library hasn't, asked for when a service can be.
my %fromChart = (entries => [ { date => '1974-04-06', artist => 'ABBA', title => 'Waterloo', position => 1 } ], source => 'wikipedia');
my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1 });
$dbh->do('CREATE TABLE indexed_tracks (track_id, album_id, release_year, release_month, release_day, secs, lossless, bitrate, norm_artist, norm_title, genres)');
no warnings 'redefine';
local *Plugins::AudioTimeMachine::Pick::_filter = sub { ('') };
use warnings 'redefine';
my ($items) = Plugins::AudioTimeMachine::Resolver::_fromChart($dbh, { region => 'UK' }, \%fromChart);
is_deeply($items, [], 'no service: a song the library hasn\'t is left out');
($items) = Plugins::AudioTimeMachine::Resolver::_fromChart($dbh, { region => 'UK', services => 1 }, \%fromChart);
is_deeply($items, [ { type => 'search', artist => 'ABBA', title => 'Waterloo', year => 1974, date => '1974-04-06', label => 'UK #1, Apr 1974', chart_date => '1974-04-06' } ],
	'with one: asked for');
($items) = Plugins::AudioTimeMachine::Resolver::_fromChart($dbh, { region => 'UK', services => 1,
	exclude_songs => [ Plugins::AudioTimeMachine::PlayerState::songKey('ABBA', 'Waterloo') ] }, \%fromChart);
is_deeply($items, [], '...unless played already');

# Played in the chart's order: the library's tracks, and each song when its service has answered.
$reset->();
$enable->('Plugins::Qobuz::Plugin');
no warnings 'redefine';
my @asked;
*Plugins::AudioTimeMachine::HelperManager::resolve = sub { push @asked, { id => $_[0], job => $_[1], cb => $_[2] }; 1 };
use warnings 'redefine';
my $answer = sub { my $q = $asked[-1]; $q->{cb}->({ status => 'ok', client_id => $q->{id}, epoch_id => $q->{job}{epoch_id}, items => [ @_ ] }) };
my $words = sub { my @r = map { join ' ', @{ $_->{words} } } @{ $c->{requests} || [] }; $c->{requests} = []; \@r };
my $search = sub { { type => 'search', artist => $_[0], title => $_[1], label => "L$_[1]" } };
my ($done, $why);
Plugins::AudioTimeMachine::Player::start($c, 'chart', {}, sub { ($done, $why) = @_ });
ok($asked[-1]{job}{services}, 'the resolver is told a service can be asked');
$RESULT{qobuz} = { tracks => { items => [ { id => 12, title => 'Waterloo', performer => { name => 'ABBA' } } ] } };
$answer->({ type => 'track', track_id => 5 }, $search->('ABBA', 'Waterloo'), { type => 'track', track_id => 6 }, { type => 'track', track_id => 7 });
is_deeply($words->(), ['playlistcontrol cmd:load track_id:5'], 'the tracks before the song play at once; those after it wait');
Stubs::runTimers();
is_deeply($words->(), ['playlist add qobuz://12.flac', 'playlistcontrol cmd:add track_id:6,7'], '...then the song, and the rest, in order');
my $s = Plugins::AudioTimeMachine::PlayerState::get($c);
is($s->{labels}{'qobuz://12.flac'}, 'LWaterloo', '...labelled as the chart has it');
ok((grep { $_ eq Plugins::AudioTimeMachine::PlayerState::songKey('ABBA', 'Waterloo') } @{ $s->{played} }), '...and not chosen again in this start');
is($done->{status}, 'ok', 'the start answered');
Plugins::AudioTimeMachine::Player::start($c, 'chart', {});
is_deeply($asked[-1]{job}{exclude_songs}, [], 'a new start: songs may be played again');

# A new start while a song is searched for: the rest of the old one is dropped.
$RESULT{qobuz} = { tracks => { items => [ { id => 16, title => 'Fernando', performer => { name => 'ABBA' } } ] } };
$answer->($search->('ABBA', 'Fernando'), { type => 'track', track_id => 8 });
Plugins::AudioTimeMachine::Player::start($c, 'chart', {});
Stubs::runTimers();
is_deeply($words->(), [], 'a new start: what the old one was still finding is never queued');

# None of it found: as if nothing was chosen.
($done, $why) = ();
Plugins::AudioTimeMachine::Player::start($c, 'chart', {}, sub { ($done, $why) = @_ });
$RESULT{qobuz} = { tracks => { items => [] } };
$answer->($search->('Nobody', 'Here'));
Stubs::runTimers();
is_deeply([ $done, $why, $s->{mode} ], [undef, 'none of it was found on your streaming services', ''], 'none found: the mode ends and says so');
like($c->{shown}[-1]{line}[1] // '', qr/^None of it was found/, '...on the player too');

# A bumper with no voice before a song from a service: shown when that song starts.
Plugins::AudioTimeMachine::Player::start($c, 'chart', {});
$RESULT{qobuz} = { tracks => { items => [ { id => 17, title => 'SOS', performer => { name => 'ABBA' } } ] } };
$answer->({ type => 'track', track_id => 9 }, { type => 'interstitial', text => 'April 6, 1974' }, $search->('ABBA', 'SOS'));
Stubs::runTimers();
is($s->{texts}{'qobuz://17.flac'}, 'April 6, 1974', 'a bumper\'s words wait for the song from a service');
@{$c}{qw(playlist index shown)} = ([9, 'qobuz://17.flac'], 1, []);
Plugins::AudioTimeMachine::Player::init();   # listening for the song starting
@Stubs::TIMERS = ();                         # (Drift's clock not wanted here)
Slim::Control::Request::notify($c, 'playlist', 'newsong');
is_deeply(($c->{shown} || [])->[-1] ? $c->{shown}[-1]{line} : undef, ['PLUGIN_AUDIOTIMEMACHINE', 'April 6, 1974'], '...and shown as it starts');

done_testing;

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use Index;
use File::Temp qw(tempdir);
use Plugins::AudioTimeMachine::Catalog;
use Plugins::AudioTimeMachine::CatalogPick;
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Pick;
use Plugins::AudioTimeMachine::Player;
use Plugins::AudioTimeMachine::PlayerState;
use Plugins::AudioTimeMachine::Resolver;
use Plugins::AudioTimeMachine::ServiceAlbums;
use Plugins::AudioTimeMachine::Services;

# Albums the library hasn't, from the catalog, mixed into On This Day, Drift and the stations, and played from a
# streaming service: one of their tracks, or the whole album.
my $dir = tempdir(CLEANUP => 1);
$Stubs::PREFS{'server:cachedir'} = $dir;
Plugins::AudioTimeMachine::Jobs::init();

# The library: Alpha's "Owned" (1973-12-10), Beta's two Christmas tracks, Gamma's 1965 album, tracks for the 60s.
my $index = Index::make("$dir/index.db", [
	[1, 10, 'Alpha', 'Owned', 'A1', 1973, 12, 10, 1, 'Rock'],
	[2, 10, 'Alpha', 'Owned', 'A2', 1973, 12, 10, 2, 'Rock'],
	[3, 11, 'Beta', 'Xmas', 'B1', 1984, 12, 10, 1, 'Christmas'],
	[4, 11, 'Beta', 'Xmas', 'B2', 1984, 12, 10, 2, 'Christmas'],
	[5, 12, 'Gamma', 'Spring', 'G1', 1965, 3, 3, 1, 'Pop'],
	[6, 13, 'Gamma', 'Later', 'G2', 1966, 6, 6, 1, 'Pop'],
]);
my $idx = Plugins::AudioTimeMachine::IndexDB::connect($index, 1);

# The catalog: own artists' albums, and a similar artist's (like Beta).
my $cat = Plugins::AudioTimeMachine::Catalog::connect("$dir/catalog.db");
$cat->do(q{INSERT INTO artists (norm, name, source, rank, seed) VALUES (?, ?, ?, ?, ?)}, undef, @$_)
	for ['alpha', 'Alpha', 'own', 1, undef], ['beta', 'Beta', 'own', 2, undef], ['gamma', 'Gamma', 'own', 3, undef], ['delta', 'Delta', 'similar', 2, 'beta'],
		['zed', 'Zed', 'similar', 1, 'alpha'];
my $al = $cat->prepare(q{INSERT INTO albums (artist_norm, norm_title, title, date, year, month, day) VALUES (?, ?, ?, ?, ?, ?, ?)});
$al->execute(@$_) for
	['alpha', 'owned', 'Owned', '1973-12-10', 1973, 12, 10],          # the library has it
	['alpha', 'second', 'Second', '1975-12-10', 1975, 12, 10],
	['zed', 'zed one', 'Zed One', '1980-12-10', 1980, 12, 10],         # like Alpha
	['beta', 'carols', 'Carols', '1990-12-10', 1990, 12, 10],          # Beta: Christmas, all of it
	['delta', 'snow', 'Snow', '1991-12-10', 1991, 12, 10],             # like Beta
	['gamma', 'early', 'Early', '1965-03-10', 1965, 3, 10],
	['gamma', 'march', 'March', '1965-03', 1965, 3, undef],
	['gamma', 'sixty five', 'Sixty Five', '1965', 1965, undef, undef],
	['gamma', 'far', 'Far', '1965-09-30', 1965, 9, 30];
$cat->disconnect;
$cat = Plugins::AudioTimeMachine::Catalog::connect("$dir/catalog.db", 1);
my $titles = sub { [ sort map { $_->{title} } @{ $_[0] } ] };

# What the catalog gives each mode.
my %otd = (target_date => '2026-12-10', limit => 25);
is_deeply($titles->(Plugins::AudioTimeMachine::CatalogPick::onThisDay($cat, $idx, \%otd)), [qw(Carols Second Snow), 'Zed One'],
	'On This Day: the catalog\'s albums released on the day, not those the library has');
is_deeply($titles->(Plugins::AudioTimeMachine::CatalogPick::onThisDay($cat, $idx, { %otd, excluded_genres => ['christmas'] })), ['Second', 'Zed One'],
	'...an artist whose music is mostly a genre left out, and those like it, left out');
is_deeply($titles->(Plugins::AudioTimeMachine::CatalogPick::onThisDay($cat, $idx, { %otd, src_similar => 0 })), [qw(Carols Second)], '...similar artists\' not when set so');
is_deeply($titles->(Plugins::AudioTimeMachine::CatalogPick::onThisDay($cat, $idx, { %otd, src_own => 0 })), ['Snow', 'Zed One'], '...nor your own artists\'');
is_deeply($titles->(Plugins::AudioTimeMachine::CatalogPick::onThisDay($cat, $idx, { %otd, src_own => 0, src_similar => 0 })), [], '...none, with neither');
is_deeply($titles->(Plugins::AudioTimeMachine::CatalogPick::onThisDay($cat, $idx, { %otd, min_year => 1976, max_year => 1990 })), ['Carols', 'Zed One'], '...in the years set');
is_deeply($titles->(Plugins::AudioTimeMachine::CatalogPick::onThisDay($cat, $idx, { %otd, exclude_songs => [ Plugins::AudioTimeMachine::CatalogPick::albumKey('Beta', 'Carols') ] })),
	[qw(Second Snow), 'Zed One'], '...not one played already in this start');
is(scalar @{ Plugins::AudioTimeMachine::CatalogPick::onThisDay($cat, $idx, { %otd, limit => 2 }) }, 2, '...at most [limit]');
is_deeply([ map { $_->{title} } @{ Plugins::AudioTimeMachine::CatalogPick::drift($cat, $idx, { target_date => '1965-03-05', limit => 2 }) } ], ['Early', 'Far'],
	'Drift: the nearest days first, the window widening, in date order');
is_deeply($titles->(Plugins::AudioTimeMachine::CatalogPick::drift($cat, $idx, { target_date => '1965-03-05', limit => 4 })), [qw(Early Far March), 'Sixty Five'],
	'...then the month, then the year');
is_deeply($titles->(Plugins::AudioTimeMachine::CatalogPick::station($cat, $idx, { station => 'pirate_60s' })), [qw(Early Far March), 'Sixty Five'], 'a station: its years');
is_deeply($titles->(Plugins::AudioTimeMachine::CatalogPick::station($cat, $idx, { station => 'radio_70s', target_date => '1981-01-01' })), ['Zed One'], '...or the two up to a date');

# The resolver: [share]% of what plays from the catalog.
my %job = (index_db => $index, cache_dir => $dir, seed => 3, epoch_id => 1, client_id => 'aa:aa');
my $run = sub { Plugins::AudioTimeMachine::Resolver::run({ %job, @_ }) };
my $kinds = sub { my $m = shift; [ map { $_->{type} eq 'track' ? $_->{track_id} : $_->{title} } grep { $_->{type} ne 'interstitial' } @{ $m->{items} } ] };
my %svc = (services => 1, share => 50, catalog_db => "$dir/catalog.db");
my $from = sub { my $m = shift; my %n; $n{ $_->{type} }++ for grep { $_->{type} ne 'interstitial' } @{ $m->{items} }; [ $n{track} // 0, $n{search} // 0 ] };
my $dated = sub { my @d = map { $_->{date} } grep { $_->{type} ne 'interstitial' } @{ $_[0]{items} }; join(',', @d) eq join(',', sort @d) };
my $m = $run->(mode => 'on_this_day', target_date => '2026-12-10', limit => 4, otd_order => 'chronological', %svc);
is_deeply($from->($m), [2, 2], 'On This Day: half the library\'s, half the catalog\'s') or diag explain $kinds->($m);
ok($dated->($m), '...by date, in chronological order');
my ($srch) = grep { $_->{type} eq 'search' } @{ $m->{items} };
is_deeply([ sort keys %$srch ], [qw(artist date kind title type year)], '...an album to find on a service: its artist, title, year and date');
is($srch->{kind}, 'album', '...an album');
is_deeply($kinds->($run->(mode => 'on_this_day', target_date => '2026-12-10', limit => 4, otd_order => 'chronological')), [1, 2, 3, 4],
	'no services: the library\'s alone, as before');
is_deeply($kinds->($run->(mode => 'on_this_day', target_date => '2026-12-10', limit => 4, otd_order => 'chronological', %svc, share => 0)), [1, 2, 3, 4], '...nor at 0%');
is_deeply($kinds->($run->(mode => 'on_this_day', target_date => '2026-12-10', limit => 4, otd_order => 'chronological', %svc, services => 0)), [1, 2, 3, 4],
	'...nor with a catalog but no service to ask');
srand(5);
my @pick = map { $_->{track_id} } @{ Plugins::AudioTimeMachine::Pick::onThisDay($idx, { target_date => '2026-12-10', limit => 3 }) };
is_deeply($kinds->($run->(mode => 'on_this_day', target_date => '2026-12-10', limit => 3, seed => 5)), \@pick, '...the library\'s chosen just as before, shuffled once');
is_deeply($from->($run->(mode => 'on_this_day', target_date => '2026-12-10', limit => 4, %svc, share => 100)), [0, 4], '...all of it at 100%');
is_deeply($from->($run->(mode => 'on_this_day', target_date => '2026-12-10', limit => 8, %svc, share => 25)), [4, 4], 'the library short (4 of 6): more of the catalog');
is_deeply($from->($run->(mode => 'on_this_day', target_date => '2026-12-10', limit => 5, %svc, share => 100, src_similar => 0)), [3, 2],
	'the catalog short (2 of 5): more of the library');
my @order = map { my $k = $kinds->($run->(mode => 'on_this_day', target_date => '2026-12-10', limit => 4, otd_order => 'chronological', %svc, share => 25, seed => $_));
	my @l = grep { /^\d+$/ } @$k; join(',', @l) eq join(',', sort { $a <=> $b } @l) ? () : "@l" } 1 .. 12;
is_deeply(\@order, [], 'the library\'s kept in their order, the same day\'s too');
$m = $run->(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'albums', album_limit => 2, otd_order => 'chronological', %svc);
my @k = @{ $kinds->($m) };
is_deeply([ scalar(grep { /^\d+$/ } @k), scalar(grep { !/^\d+$/ } @k) ], [2, 1], 'full albums: one of the library\'s, whole; one of the catalog\'s');
ok(join(',', grep { /^\d+$/ } @k) =~ /^(1,2|3,4)$/, '...the library\'s album all of it, in order');
ok((grep { $_->{whole} } @{ $m->{items} }), '...the catalog\'s asked for whole');
is_deeply($kinds->($run->(mode => 'on_this_day', target_date => '2026-03-10', limit => 4, %svc)), ['Early'], 'a day the library has nothing on: the catalog\'s');
is($run->(mode => 'on_this_day', target_date => '2026-03-11', limit => 4, %svc)->{note}, 'nothing in the library was released on March 11', '...and when neither has, said');
$m = $run->(mode => 'drift', target_date => '1965-03-05', limit => 2, drift_source => 'library', %svc);
is_deeply($kinds->($m), [5, 'Early'], 'Drift: the library\'s and the catalog\'s, by date');
is(scalar @{ $kinds->($run->(mode => 'station', station => 'pirate_60s', limit => 4, %svc)) }, 4, 'a station: mixed in');
is_deeply($kinds->($run->(mode => 'on_this_day', target_date => '2026-12-10', limit => 4, otd_order => 'chronological', %svc, catalog_db => "$dir/none.db")),
	[1, 2, 3, 4], 'no catalog yet: the library\'s alone');

# A service's albums: the one wanted, nearest its year.
my @alb = ({ id => 1, title => 'Second (Deluxe)', artist => 'Alpha', date => '2010-01-01' }, { id => 2, title => 'Second', artist => 'Alpha', date => '1975-12-10' },
	{ id => 3, title => 'Second', artist => 'Alpha Tribute', date => '1975-01-01' }, { id => 4, title => 'Third', artist => 'Alpha', date => '1975-12-10' });
is(Plugins::AudioTimeMachine::ServiceAlbums::pick({ artist => 'Alpha', title => 'Second', year => 1975 }, \@alb)->{id}, 2, 'an album: its artist and title, nearest its year');
is(Plugins::AudioTimeMachine::ServiceAlbums::pick({ artist => 'Alpha', title => 'Second' }, \@alb)->{id}, 1, '...the first, with no year');
is(Plugins::AudioTimeMachine::ServiceAlbums::pick({ artist => 'Alpha', title => 'Fourth', year => 1975 }, \@alb), undef, '...none when it isn\'t there');

# Each service's album search and tracks, as their plugins answer.
my (%RESULT, %ASKED);
sub later { my $cb = shift; my @a = @_; Slim::Utils::Timers::setTimer(undef, time(), sub { $cb->(@a) }) }
package Plugins::Qobuz::Plugin; sub getAPIHandler { bless {}, 'QobuzApi' }
package Plugins::Qobuz::API::Common; sub hasAccount { 1 } sub getUrl { 'qobuz://' . $_[2]{id} . '.flac' }
package QobuzApi;
sub search { my ($s, $cb, $q, $type, $a) = @_; push @{ $ASKED{qobuz} }, [$q, $type]; main::later($cb, { albums => { items => $RESULT{qobuz} } }) }
sub getAlbum { my ($s, $cb, $id) = @_; push @{ $ASKED{qobuz} }, ['album', $id]; main::later($cb, { id => $id, tracks => { items => [ { id => "$id-1", title => 'One' }, { id => "$id-2", title => 'Two' } ] } }) }
package Plugins::TIDAL::Plugin; sub getAPIHandler { bless {}, 'TidalApi' }
package Plugins::TIDAL::API; sub getFormat { 'flc' }
package TidalApi;
sub getToken { main::later($_[1], 'tok') }
sub search { my ($s, $cb, $a) = @_; push @{ $ASKED{tidal} }, $a; main::later($cb, $RESULT{tidal}) }
sub albumTracks { my ($s, $cb, $id) = @_; main::later($cb, [ { id => 71, title => 'T1' }, { id => 72, title => 'T2' } ]) }
package Plugins::Deezer::Plugin; sub getAPIHandler { bless {}, 'DeezerApi' }
package Plugins::Deezer::API; sub getFormat { 'mp3' }
package DeezerApi;
sub search { my ($s, $cb, $a) = @_; push @{ $ASKED{deezer} }, $a; main::later($cb, $RESULT{deezer}) }
sub albumTracks { my ($s, $cb, $id) = @_; main::later($cb, [ { id => 81, title => 'D1' } ]) }
package Plugins::Spotty::Plugin; sub getAPIHandler { bless {}, 'SpottyApi' }
package SpottyApi;
sub search { my ($s, $cb, $a) = @_; push @{ $ASKED{spotify} }, $a; main::later($cb, $RESULT{spotify}) }
sub album { my ($s, $cb, $a) = @_; main::later($cb, { uri => $a->{uri}, tracks => [ { uri => 'spotify:track:91', name => 'S1', duration_ms => 200000 } ] }) }
package main;
my $c = Stubs::Client->new('aa:aa');
@Slim::Player::Client::CLIENTS = ($c);
%Slim::Utils::PluginManager::ENABLED = map { ($_ => 1) } qw(Plugins::Qobuz::Plugin Plugins::TIDAL::Plugin Plugins::Deezer::Plugin Plugins::Spotty::Plugin);
my $album = sub { my ($svc, $want) = @_; my @r; Plugins::AudioTimeMachine::ServiceAlbums::find($svc, $c, $want, sub { @r = @_ }); Stubs::runTimers(); @r };
my %want = (artist => 'Alpha', title => 'Second', year => 1975);
$RESULT{qobuz} = [ { id => 'q1', title => 'Second', artist => { name => 'Alpha' }, release_date_original => '1975-12-10' } ];
my ($got) = $album->('qobuz', \%want);
is_deeply([ $got->{id}, map { $_->{url} } @{ $got->{tracks} } ], ['q1', 'qobuz://q1-1.flac', 'qobuz://q1-2.flac'], 'Qobuz: its album search, then the album\'s tracks');
is_deeply($ASKED{qobuz}[0], ['Alpha Second', 'albums'], '...searched for by artist and title');
$RESULT{tidal} = [ { id => 7, title => 'Second', artist => { name => 'Alpha' }, releaseDate => '1975-12-10' } ];
($got) = $album->('tidal', \%want);
is_deeply([ map { $_->{url} } @{ $got->{tracks} } ], ['tidal://71.flc', 'tidal://72.flc'], 'TIDAL');
$RESULT{deezer} = [ { id => 8, title => 'Second', artist => { name => 'Alpha' } } ];
($got) = $album->('deezer', \%want);
is_deeply([ map { $_->{url} } @{ $got->{tracks} } ], ['deezer://81.mp3'], 'Deezer');
$RESULT{spotify} = [ { uri => 'spotify:album:9', name => 'Second', artists => [ { name => 'Alpha' } ], release_date => '1975-12-10' } ];
($got) = $album->('spotify', { %want, title => 'Sec"ond' });
is_deeply([ (map { $_->{url} } @{ $got->{tracks} }), $ASKED{spotify}[0]{query} ], ['spotify:track:91', 'artist:"Alpha" album:"Second"'], 'Spotify, its fields quoted');
$RESULT{qobuz} = [ { id => 'q2', title => 'Other', artist => { name => 'Alpha' } } ];
is_deeply([ $album->('qobuz', \%want) ], [''], 'none that is it: not found');

# Played: one track of each album, or all of it; the album not chosen again in this start.
Plugins::AudioTimeMachine::Services::forget();
$Stubs::PREFS{"plugin.audiotimemachine:svc_$_"} = 0 for qw(tidal deezer spotify);
$RESULT{qobuz} = [ { id => 'q1', title => 'Second', artist => { name => 'Alpha' }, release_date_original => '1975-12-10' } ];
no warnings 'redefine';
my @asked;
*Plugins::AudioTimeMachine::HelperManager::resolve = sub { push @asked, { id => $_[0], job => $_[1], cb => $_[2] }; 1 };
use warnings 'redefine';
my $answer = sub { my $q = $asked[-1]; $q->{cb}->({ status => 'ok', client_id => $q->{id}, epoch_id => $q->{job}{epoch_id}, items => [ @_ ] }) };
my $words = sub { my @r = map { join ' ', @{ $_->{words} } } @{ $c->{requests} || [] }; $c->{requests} = []; \@r };
Plugins::AudioTimeMachine::Player::start($c, 'on_this_day', {});
is_deeply([ @{ $asked[-1]{job} }{qw(services share src_own src_similar)} ], [1, 50, 1, 1], 'the resolver is told the share and the albums to take');
open(my $fh, '>', Plugins::AudioTimeMachine::HelperManager::catalogFile()) or die; print $fh 'x'; close $fh;
Plugins::AudioTimeMachine::Player::start($c, 'on_this_day', {});
is($asked[-1]{job}{catalog_db}, Plugins::AudioTimeMachine::HelperManager::catalogFile(), '...and the catalog, once there is one');
$answer->({ type => 'track', track_id => 1 }, { type => 'search', kind => 'album', artist => 'Alpha', title => 'Second', year => 1975 }, { type => 'track', track_id => 2 });
Stubs::runTimers();
my $w = $words->();
is(scalar @$w, 3, 'one track of the album, between the library\'s') or diag explain $w;
like($w->[1], qr{^playlist add qobuz://q1-[12]\.flac$}, '...from its service');
my $s = Plugins::AudioTimeMachine::PlayerState::get($c);
ok((grep { $_ eq Plugins::AudioTimeMachine::CatalogPick::albumKey('Alpha', 'Second') } @{ $s->{played} }), '...the album kept as played');
Plugins::AudioTimeMachine::PlayerState::resolve($c, { mode => 'on_this_day' }, sub {});
ok((grep { $_ eq Plugins::AudioTimeMachine::CatalogPick::albumKey('Alpha', 'Second') } @{ $asked[-1]{job}{exclude_songs} }), '...and the resolver told to avoid it');
Plugins::AudioTimeMachine::Player::start($c, 'on_this_day', {});
$answer->({ type => 'search', kind => 'album', artist => 'Alpha', title => 'Second', year => 1975, whole => 1 });
Stubs::runTimers();
is_deeply($words->(), ['playlist play qobuz://q1-1.flac', 'playlist add qobuz://q1-2.flac'], 'a full album: all of it, in order');

done_testing;

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use Index;
use File::Temp qw(tempdir);
use JSON::XS ();
use Plugins::AudioTimeMachine::Resolver;

plan skip_all => 'DBD::SQLite and JSON::XS are needed' unless eval { require DBD::SQLite; 1 };

my $dir = tempdir(CLEANUP => 1);
my $index = Index::make("$dir/timemachine_index.db", [
	# id, album, artist, album title, title, y, m, d, track, genres
	[1,  10, 'Alpha', 'Seventy Three', 'A1', 1973, 12, 10, 1, 'Rock'],
	[2,  10, 'Alpha', 'Seventy Three', 'A2', 1973, 12, 10, 2, 'Rock'],
	[3,  10, 'Alpha', 'Seventy Three', 'A3', 1973, undef, undef, 3, 'Rock'],   # its own date unknown: still part of the album
	[4,  11, 'Beta',  'Xmas',          'B1', 1984, 12, 10, 1, 'Christmas'],
	[5,  11, 'Beta',  'Xmas',          'B2', 1984, 12, 10, 2, 'Pop'],          # an album with a Christmas track
	[6,  12, 'Gamma', 'Nineties',      'C1', 1999, 12, 10, 1, 'Pop'],
	[7,  13, 'Delta', 'Next Day',      'D1', 1973, 12, 11, 1, 'Rock'],         # the day after: never On This Day
	[8,  14, 'Eps',   'Later',         'E1', 2005, 12, 10, 1, 'Spoken Word'],
	# Drift around 1965-03-01
	[20, 30, 'Zed', 'Spring', 'Z1', 1965, 3, 3, 1, 'Pop'],
	[21, 31, 'Yon', 'Late Feb', 'Y1', 1965, 2, 26, 1, 'Pop'],
	[22, 32, 'Xav', 'Later March', 'X1', 1965, 3, 20, 1, 'Pop'],
	[23, 33, 'Wes', 'Month Only', 'W1', 1965, 3, undef, 1, 'Pop'],
	[24, 34, 'Vic', 'Year Only', 'V1', 1965, undef, undef, 1, 'Pop'],
	[25, 35, 'Uma', 'Too Late', 'U1', 1966, 6, 1, 1, 'Pop'],
]);
my %base = (index_db => $index, cache_dir => $dir, seed => 1, epoch_id => 7, client_id => 'aa:bb');
sub run { Plugins::AudioTimeMachine::Resolver::run({ %base, @_ }) }
sub ids { [ map { $_->{track_id} } grep { $_->{type} eq 'track' } @{ $_[0]{items} } ] }
sub sorted { [ sort { $a <=> $b } @{ ids(shift) } ] }

# On This Day: tracks released on 10 December, any year, excluded genres left out.
my $m = run(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'tracks');
is($m->{status}, 'ok', 'On This Day answers');
is($m->{epoch_id}, 7, 'with the job\'s epoch');
is_deeply(sorted($m), [1, 2, 4, 5, 6, 8], 'every track released on 10 December, never the 11th, never an unknown day');
$m = run(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'tracks', excluded_genres => ['christmas', 'Spoken Word']);
is_deeply(sorted($m), [1, 2, 5, 6], 'excluded genres left out (any case)');
$m = run(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'tracks', min_year => 1980, max_year => 2000);
is_deeply(sorted($m), [4, 5, 6], 'only the year span');
$m = run(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'tracks', otd_order => 'chronological');
is_deeply(ids($m), [1, 2, 4, 5, 6, 8], 'chronological: by year');
is($m->{items}[0]{date}, '1973-12-10', 'each track carries its date');
$m = run(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'tracks', limit => 2);
is(scalar @{ ids($m) }, 2, 'at most [limit] tracks');

# On This Day, whole albums: each album in track order, its undated track too; an album with an excluded genre anywhere
# left out whole.
$m = run(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'albums', otd_order => 'chronological', album_limit => 10);
is_deeply(ids($m), [1, 2, 3, 4, 5, 6, 8], 'whole albums, in order, by year');
$m = run(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'albums', otd_order => 'chronological', excluded_genres => ['christmas']);
is_deeply(ids($m), [1, 2, 3, 6, 8], 'an album with a Christmas track left out whole');
$m = run(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'albums', album_limit => 1);
my %albums = map { ({ 1 => 10, 2 => 10, 3 => 10, 4 => 11, 5 => 11, 6 => 12, 8 => 14 }->{$_} => 1) } @{ ids($m) };
is(scalar keys %albums, 1, 'at most [album_limit] albums');

$m = run(mode => 'on_this_day', target_date => '2026-06-30', otd_unit => 'tracks');
is_deeply(ids($m), [], 'a day with nothing');
like($m->{note}, qr/nothing in the library was released on June 30/, 'and says so');

# Bumpers between years, never closer than interstitial_freq tracks.
$m = run(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'tracks', otd_order => 'chronological', interstitial_freq => 1);
is_deeply([ map { $_->{type} eq 'track' ? $_->{track_id} : $_->{text} } @{ $m->{items} } ],
	['December 10, 1973', 1, 2, 'December 10, 1984', 4, 5, 'December 10, 1999', 6, 'December 10, 2005', 8], 'a bumper at each new year');
$m = run(mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'tracks', otd_order => 'chronological', interstitial_freq => 3);
is_deeply([ map { $_->{type} eq 'track' ? $_->{track_id} : $_->{text} } @{ $m->{items} } ],
	['December 10, 1973', 1, 2, 4, 5, 'December 10, 1999', 6, 8], 'never closer than three tracks apart');
ok(!grep({ $_->{file} } @{ $m->{items} }), 'no speech program: bumpers are words only');

# Time-Travel Drift: the nearest days first, the window widening, then the month, then the year; avoided tracks never.
$m = run(mode => 'drift', target_date => '1965-03-01', limit => 2, drift_window_days => 7);
is_deeply(ids($m), [21, 20], 'the two within a week, in date order');
$m = run(mode => 'drift', target_date => '1965-03-01', limit => 3, drift_window_days => 7);
is_deeply(ids($m), [21, 20, 22], 'the window widens for a third');
$m = run(mode => 'drift', target_date => '1965-03-01', limit => 5, drift_window_days => 7);
is_deeply(sorted($m), [20, 21, 22, 23, 24], 'then the month, then the year');
$m = run(mode => 'drift', target_date => '1965-03-01', limit => 2, drift_window_days => 7, exclude_ids => [21]);
is_deeply(ids($m), [20, 22], 'played tracks avoided');
$m = run(mode => 'drift', target_date => '1965-03-01', limit => 4, interstitial_freq => 1);
is($m->{items}[0]{text}, 'March 1, 1965', 'drift opens with its date');

# Stations: their years from the library.
$m = run(mode => 'station', station => 'pirate_60s', limit => 50);
is_deeply(sorted($m), [20, 21, 22, 23, 24, 25], 'the 60s pirate station plays 1964 to 1967');
$m = run(mode => 'station', station => 'radio_70s', limit => 50, excluded_genres => ['rock']);
is_deeply(sorted($m), [], 'excluded genres left out of stations too');
$m = run(mode => 'station', station => 'nowhere');
is_deeply(ids($m), [], 'an unknown station plays nothing');

# What can't be done says why.
is(run(mode => 'sideways')->{status}, 'error', 'an unknown mode');
is(Plugins::AudioTimeMachine::Resolver::run({ mode => 'on_this_day', index_db => "$dir/none.db" })->{error}, 'the date index is not built yet', 'no index yet');

# tm_resolver.pl, as HelperManager starts it: job file in, manifest file out (renamed into place), the same on STDOUT.
my $script = "$FindBin::Bin/../AudioTimeMachine/bin/tm_resolver.pl";
open(my $inc, '>', "$dir/inc") or die; print $inc "$_\n" for grep { !ref } @INC; close $inc;
open(my $jf, '>', "$dir/job.json") or die;
print $jf JSON::XS->new->encode({ %base, mode => 'on_this_day', target_date => '2026-12-10', otd_unit => 'tracks' });
close $jf;
my $out = `"$^X" "$script" --inc-file "$dir/inc" --job-file "$dir/job.json" --out-file "$dir/manifest.json"`;
is($? >> 8, 0, 'the resolver program ends well');
my $file = JSON::XS->new->utf8->decode(do { local $/; open(my $f, '<:raw', "$dir/manifest.json") or die; <$f> });
is_deeply(JSON::XS->new->utf8->decode($out), $file, 'STDOUT and the manifest file agree');
is_deeply([ sort { $a <=> $b } map { $_->{track_id} } @{ $file->{items} } ], [1, 2, 4, 5, 6, 8], 'the manifest holds the tracks');
ok(!glob("$dir/manifest.json.tmp.*"), 'no temporary file left');
done_testing;

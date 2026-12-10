use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use LmsDb;
use DBI;
use File::Temp qw(tempdir);
use JSON::XS ();
use Time::HiRes ();
use Plugins::AudioTimeMachine::DayFinder;
use Plugins::AudioTimeMachine::HelperManager;
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::IndexDays;
use Plugins::AudioTimeMachine::Indexing;
use Plugins::AudioTimeMachine::Jobs;

my $json = JSON::XS->new->utf8->canonical;
my $dir = tempdir(CLEANUP => 1);
sub put { my ($f, $d) = @_; open(my $fh, '>:raw', $f) or die; print $fh $json->encode($d); close $fh }
sub got { my $f = shift; open(my $fh, '<:raw', $f) or return undef; my $d = $json->decode(do { local $/; <$fh> }); close $fh; $d }

# The indexer: the days found applied, the albums still without one listed.
my ($lms, $id) = LmsDb::make($dir);
my ($index, $status, $found, $ask) = map { "$dir/$_" } qw(timemachine_index.db status.json found.json ask.json);
open(my $inc, '>', "$dir/inc") or die; print $inc "$_\n" for grep { !ref } @INC; close $inc;
my $script = "$FindBin::Bin/../AudioTimeMachine/bin/tm_db_indexer.pl";
sub build {
	my $out = `"$^X" "$script" --inc-file "$dir/inc" --lms-db "$lms" --index-db "$index" --status-file "$status" --found-file "$found" --ask-file "$ask" 2>&1`;
	return eval { $json->decode((split /\n/, $out)[-1]) } || { raw => $out };
}
sub ymd {
	my $dbh = Plugins::AudioTimeMachine::IndexDB::connect($index, 1);
	my $r = $dbh->selectrow_hashref('SELECT * FROM indexed_tracks WHERE track_id = ?', undef, $id->{ $_[0] });
	$dbh->disconnect;
	join '-', map { $_ // 'x' } @$r{qw(release_year release_month release_day date_source)};
}
my $now = time();
put($found, { 'qobuz:album:onl1' => { date => '2010-06-15', source => 'qobuz', at => $now },
	"fleetwood mac\trumours" => { date => '1977-02-04', source => 'mai', at => $now } });
my $r = build();
is($r->{status}, 'ok', 'the indexer ends well') or diag explain $r;
is(ymd('q'), '2010-6-15-qobuz', 'an album added from Qobuz: the day Qobuz gave, in the year it has');
is(ymd('r1'), '1977-2-4-mai', 'Music & Artist Information\'s day: the first release\'s, a reissue\'s year made it');
is_deeply(got($ask), [ { key => "delta\tmbid album", artist => 'Delta', title => 'Mbid Album', year => 1999, extid => undef } ],
	'the albums still without a day, listed to ask about');
is_deeply([ @$r{qw(days_applied days_to_ask)} ], [2, 1], '...and counted');
put($found, { 'qobuz:album:onl1' => { date => '2014-06-15', source => 'qobuz', at => $now } });
build();
is(ymd('q'), '2010-x-x-library', 'Qobuz\'s original release in a later year than the album has: not taken');
is_deeply([ map { $_->{key} } @{ got($ask) } ], ["fleetwood mac\trumours", "delta\tmbid album"], '...nor asked about again; the others are');
put($found, { 'qobuz:album:onl1' => { date => '1965-03-22', source => 'qobuz', at => $now } });
build();
is(ymd('q'), '1965-3-22-qobuz', 'Qobuz\'s original release, where Lyrion has the year the album came to Qobuz: taken, year and all');
my $l = DBI->connect("dbi:SQLite:dbname=$lms", '', '', { RaiseError => 1 });
$l->do(q{UPDATE albums SET extid = 'tidal:album:onl1' WHERE id = 7});
put($found, { 'tidal:album:onl1' => { date => '1965-03-22', source => 'tidal', at => $now } });
build();
is(ymd('q'), '2010-x-x-library', 'TIDAL\'s day in another year (a reissue\'s): not taken');
put($found, { 'tidal:album:onl1' => { date => '2010-06-15', source => 'tidal', at => $now } });
build();
is(ymd('q'), '2010-6-15-tidal', '...in the year the album has: taken');

# A Lyrion whose albums have no extid: read all the same.
$l->do('ALTER TABLE albums DROP COLUMN extid');
$l->disconnect;
put($found, {});
$r = build();
is($r->{status}, 'ok', 'no albums.extid: indexed all the same') or diag explain $r;
ok((grep { $_->{key} eq "zeta\tonline" } @{ got($ask) }), '...an album from a service known by its name instead');

# Who is asked again.
my $dbh = DBI->connect('dbi:SQLite:dbname=:memory:', '', '', { RaiseError => 1 });
Plugins::AudioTimeMachine::IndexDB::create($dbh);
$dbh->do(q{INSERT INTO album_info (album_id, artist, title, extid) VALUES (?, ?, ?, ?)}, undef, @$_)
	for [1, 'A', 'One', 'tidal:album:1'], [2, 'B', 'Two', undef], [3, 'C', 'Three', undef], [4, 'D', 'Four', undef];
$dbh->do(q{INSERT INTO indexed_tracks (track_id, album_id, url, norm_artist, norm_album, norm_title, release_year) VALUES (?, ?, 'x', '', '', '', 2000)}, undef, $_, $_) for 1 .. 4;
my $asked = Plugins::AudioTimeMachine::IndexDays::toAsk($dbh, { 'tidal:album:1' => { date => '', at => $now - 31 * 86400 },
	"b\ttwo" => { date => '', at => $now - 86400 }, "c\tthree" => { date => '1999-01-02', source => 'tidal', at => 0 } }, $now);
is_deeply([ map { $_->{key} } @$asked ], ['tidal:album:1', "d\tfour"], 'asked again a month after no answer, and the never asked; not the rest');

# The plugin: asks Music & Artist Information, then the album's own service; keeps the answers; the index built again.
$Stubs::PREFS{'server:cachedir'} = $dir;
Plugins::AudioTimeMachine::Jobs::init();
Plugins::AudioTimeMachine::HelperManager::init();
my (%MAI, @MAI, %QOBUZ, @rebuilt);
package Plugins::MusicArtistInfo::MusicBrainz;
sub getAlbum { my ($class, $client, $cb, $args) = @_; push @MAI, $args->{album}; my $a = $MAI{ $args->{album} };
	return if ($a // '') eq 'silent'; Slim::Utils::Timers::setTimer(undef, time(), sub { $cb->($a) }) }
package Plugins::Qobuz::Plugin;
sub getAPIHandler { bless {}, 'Stubs::QobuzDays' }
package Stubs::QobuzDays;
sub search { my ($s, $cb, $q) = @_; Slim::Utils::Timers::setTimer(undef, time(), sub { $cb->({ albums => { items => $QOBUZ{$q} || [] } }) }) }
package main;
no warnings 'redefine';
*Plugins::AudioTimeMachine::HelperManager::index = sub { $_[0]->({ status => 'ok', indexed_tracks => 1, exact_dates => 0 }); 1 };
my $catalogue = 0;
*Plugins::AudioTimeMachine::CatalogFinder::run = sub { $catalogue++ };
put(Plugins::AudioTimeMachine::HelperManager::askFile(), [ { key => "a\tb", artist => 'A', title => 'B' } ]);
Plugins::AudioTimeMachine::Indexing::start();
ok(Plugins::AudioTimeMachine::DayFinder::running(), 'the index built: the albums it left without a day are asked about');
Stubs::runTimers(50);
is($catalogue, 1, '...and then the catalog kept up to date');
*Plugins::AudioTimeMachine::Indexing::start = sub { push @rebuilt, 1; 1 };
use warnings 'redefine';
my $f = Plugins::AudioTimeMachine::HelperManager::foundFile();
my $af = Plugins::AudioTimeMachine::HelperManager::askFile();
my @albums = ({ key => "pink floyd\tanimals", artist => 'Pink Floyd', title => 'Animals', year => 1977 },
	{ key => 'qobuz:album:q9', artist => 'Kate Bush', title => 'Hounds of Love', year => 1985 },
	{ key => "nobody\tnothing", artist => 'Nobody', title => 'Nothing', year => 2001 },
	{ key => 'spotify:album:s1', artist => 'Can', title => 'Tago Mago', year => 1971 });
put($af, \@albums);
%MAI = (Animals => { title => 'Animals', 'first-release-date' => '1977-01-23', 'artist-credit' => [ { name => 'Pink Floyd' } ] },
	'Hounds of Love' => { title => 'Hounds of Love: The Remasters', 'first-release-date' => '2018-11-16', 'artist-credit' => [ { name => 'Kate Bush' } ] },
	Nothing => undef, 'Tago Mago' => 'silent');
%QOBUZ = ('Kate Bush Hounds of Love' => [ { id => 'q1', release_date_original => '1990-01-01' }, { id => 'q9', release_date_original => '1985-09-16' } ]);
$Stubs::PREFS{'plugin.audiotimemachine:musicbrainz'} = 1;
%Slim::Utils::PluginManager::ENABLED = map { ($_ => 1) } qw(Plugins::MusicArtistInfo::Plugin Plugins::Qobuz::Plugin);
@Slim::Player::Client::CLIENTS = ();
ok(Plugins::AudioTimeMachine::DayFinder::run(), 'the asking starts');
ok(!Plugins::AudioTimeMachine::DayFinder::run(), '...once');
my @gaps;
for (1 .. 500) {
	push @gaps, map { my $g = $_->{at} - Time::HiRes::time(); sprintf '%.1f', $g < 0 ? 0 : $g } grep { $_->{code} == \&Plugins::AudioTimeMachine::DayFinder::_next } @Stubs::TIMERS;
	Stubs::runOne() or last;
}
my $kept = got($f);
is_deeply($kept->{"pink floyd\tanimals"}{date}, '1977-01-23', 'Music & Artist Information\'s day for the album');
is_deeply([ @{ $kept->{'qobuz:album:q9'} }{qw(date source)} ], ['1985-09-16', 'qobuz'], 'its first match another album: not taken; Qobuz\'s original release instead');
is_deeply([ @{ $kept->{"nobody\tnothing"} || {} }{qw(date source)} ], ['', ''], 'none has a day for it: kept as asked (asked again in a month)');
ok(!exists $kept->{'spotify:album:s1'}, 'Music & Artist Information silent, Spotify with no player to ask: asked again next time');
is_deeply(\@MAI, ['Animals', 'Hounds of Love', 'Nothing', 'Tago Mago'], 'each album asked about once, in turn');
is(scalar @rebuilt, 1, 'days found: the index built again to take them');
ok(!Plugins::AudioTimeMachine::DayFinder::running(), 'and the asking is over');
is_deeply(\@gaps, ['1.1', '1.1', '1.1', '0.0'], 'a pause after each album an answer came for (MusicBrainz takes one a second); none after 20 s of silence');

# MusicBrainz off: Music & Artist Information isn't asked; nothing new found: the index isn't built again.
($Stubs::PREFS{'plugin.audiotimemachine:musicbrainz'}, @MAI, @rebuilt) = (0);
put($af, [ { key => "pink floyd\tanimals", artist => 'Pink Floyd', title => 'Animals' } ]);
unlink $f;
Plugins::AudioTimeMachine::DayFinder::run();
Stubs::runTimers(50);
is_deeply([ scalar @MAI, scalar @rebuilt, got($f) ], [0, 0, {}], 'MusicBrainz off: Music & Artist Information not asked, nothing rebuilt');
put($af, []);
ok(!Plugins::AudioTimeMachine::DayFinder::run(), 'nothing to ask: nothing started');

done_testing;

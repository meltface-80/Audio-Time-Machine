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
use Plugins::AudioTimeMachine::Catalog;
use Plugins::AudioTimeMachine::CatalogFinder;
use Plugins::AudioTimeMachine::HelperManager;
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::ListenBrainz;
use Plugins::AudioTimeMachine::MusicBrainz;

my $json = JSON::XS->new->utf8->canonical;
my $dir = tempdir(CLEANUP => 1);
sub put { my ($f, $d) = @_; open(my $fh, '>:raw', $f) or die; print $fh $json->encode($d); close $fh }
sub got { my $f = shift; open(my $fh, '<:raw', $f) or return undef; my $d = $json->decode(do { local $/; <$fh> }); close $fh; $d }
my $A = '11111111-1111-1111-1111-111111111111';
my $B = '22222222-2222-2222-2222-222222222222';
sub rg { my ($n, $title, $date, @sec) = @_; { id => sprintf('%08d-0000-0000-0000-000000000000', $n), title => $title, 'first-release-date' => $date,
	'primary-type' => 'Album', 'secondary-types' => [@sec] } }

# Web services as stand-ins: [url pattern => answer]; what is asked, kept.
my (@asked, @answers);
package FakeHttp;
sub new { bless {}, shift }
sub get { my (undef, $url) = @_; push @asked, $url; for (@answers) { my ($re, $a) = @$_; next unless $url =~ $re;
	return defined $a ? { success => 1, content => JSON::XS->new->utf8->encode($a) } : { success => 0, status => 503 } }
	{ success => 0, status => 404 } }
package main;
my $mb = Plugins::AudioTimeMachine::MusicBrainz->new(http => FakeHttp->new, wait => sub {});

# MusicBrainz: an artist by its name; its studio albums.
@answers = ([ qr{/artist/\?query=} => { artists => [ { id => $B, name => 'Fleetwood Mac Tribute', score => 100 }, { id => $A, name => 'Fleetwood Mac', score => 99 } ] } ]);
is($mb->artist('Fleetwood Mac'), $A, 'MusicBrainz: the artist of that very name');
@answers = ([ qr{/artist/} => { artists => [ { id => $B, name => 'Someone Else', score => 100 } ] } ]);
is($mb->artist('Fleetwood Mac'), '', '...none when it has none');
@answers = ([ qr{/artist/} => undef ]);
is($mb->artist('Fleetwood Mac'), undef, '...undef when it can\'t be asked');
@answers = ([ qr{offset=0} => { 'release-group-count' => 103, 'release-groups' => [ rg(1, 'Rumours', '1977-02-04'), rg(2, 'Live', '1980-12-08', 'Live'),
		rg(3, 'Greatest Hits', '1988-11-21', 'Compilation'), rg(4, 'Undated', ''), map { rg(10 + $_, "Album $_", '1990') } 1 .. 96 ] } ],
	[ qr{offset=100} => { 'release-group-count' => 103, 'release-groups' => [ rg(200, 'Tusk', '1979-10-12'), rg(201, 'Mirage', '1982-06-18'), rg(202, 'Tango', '1987-04-13') ] } ]);
@asked = ();
my $albums = $mb->albums($A);
is_deeply([ map { $_->{title} } grep { $_->{title} !~ /^Album / } @$albums ], ['Rumours', 'Tusk', 'Mirage', 'Tango'], 'its studio albums with dates, every page; no live albums or compilations');
is(scalar @asked, 2, '...two pages asked for, no more');
like($asked[0], qr{/release-group\?artist=$A&type=album&fmt=json&limit=100&offset=0$}, '...by its id');

# ListenBrainz: artists like the library's, ten asked about at a time.
my @ids = map { sprintf('%08d-1111-1111-1111-111111111111', $_) } 1 .. 12;
@answers = ([ qr{artist_mbids=$ids[0]} => [ { artist_mbid => $B, name => 'Like One', score => 50, reference_mbid => $ids[0] },
	{ artist_mbid => $A, name => 'Like One More', score => 90, reference_mbid => $ids[0] } ] ], [ qr{similar-artists} => [] ]);
@asked = ();
my $lb = Plugins::AudioTimeMachine::ListenBrainz->new(http => FakeHttp->new);
my $sim = $lb->similar(\@ids);
is_deeply([ map { $_->{name} } @{ $sim->{ $ids[0] } } ], ['Like One More', 'Like One'], 'ListenBrainz: the artists like one, the most alike first');
is_deeply([ scalar @asked, scalar(() = $asked[0] =~ /artist_mbids=/g), exists $sim->{ $ids[11] } ], [2, 10, 1], '...ten at a time; one with none known as answered');
@answers = ();
is($lb->similar(\@ids), undef, '...undef when it can\'t be asked');

# The catalog: the library's artists, most held first; who is asked about; what is kept.
my ($lms) = LmsDb::make($dir);
my $l = DBI->connect("dbi:SQLite:dbname=$lms", '', '', { RaiseError => 1 });
$l->do(q{INSERT INTO contributors (id, name) VALUES (8, 'Various Artists')});
$l->do(q{INSERT INTO contributor_track (role, contributor, track) VALUES (5, 8, 1)});
$l->do(q{UPDATE contributors SET musicbrainz_id = ? WHERE id = 4}, undef, $A);
# a spoken bumper Lyrion kept as a track once it was played: its artist is the plugin, not the library's
$l->do(q{INSERT INTO contributors (id, name) VALUES (9, 'Audio Time-Machine')});
$l->do(q{INSERT INTO tracks (id, url, urlmd5, title, audio, remote, timestamp) VALUES (90, ?, 'md5-90', 'A bumper', 1, 0, 1000)}, undef,
	"file:///cache/AudioTimeMachine/bumpers/$_.flac") for '0a1b';
$l->do(q{INSERT INTO contributor_track (role, contributor, track) VALUES (1, 9, 90)});
my $artists = Plugins::AudioTimeMachine::Catalog::libraryArtists($l);
is_deeply([ map { $_->{norm} } @$artists[0, 1] ], ['alpha', 'fleetwood mac'], 'the library\'s artists, most held first');
ok(!(grep { $_->{norm} eq 'various artists' } @$artists), '...never Various Artists');
ok(!(grep { $_->{norm} eq 'audio time machine' } @$artists), '...nor the plugin, the artist of its spoken bumpers Lyrion kept as tracks');
is((grep { $_->{norm} eq 'fleetwood mac' } @$artists)[0]{mbid}, $A, '...with the MusicBrainz id its files give');
my $cat = Plugins::AudioTimeMachine::Catalog::connect("$dir/catalog.db");
Plugins::AudioTimeMachine::Catalog::sync($cat, $artists);
$cat->do(q{INSERT INTO artists (norm, name, source, rank, seed) VALUES ('like one', 'Like One', 'similar', 1, 'alpha')});
my $ask = Plugins::AudioTimeMachine::Catalog::toAsk($cat);
is_deeply([ map { $_->{norm} } @$ask ], [ (map { $_->{norm} } @$artists), 'like one' ], 'asked about: the library\'s artists first, then those like them');
is_deeply([ map { $_->{norm} } @{ Plugins::AudioTimeMachine::Catalog::toAsk($cat, own => 0) } ], ['like one'], '...only those, when its own are off');
Plugins::AudioTimeMachine::Catalog::saveAlbums($cat, 'alpha', [ { title => 'One', date => '1973-12-07' }, { title => 'One (Remastered 2009)', date => '2009-01-01' },
	{ title => 'Undated', date => '' } ], 'musicbrainz', $A);
is_deeply($cat->selectall_arrayref(q{SELECT title, year, month, day FROM albums WHERE artist_norm = 'alpha'}), [['One', 1973, 12, 7]],
	'an album kept once, its first release; one with no date not at all');
ok(!(grep { $_->{norm} eq 'alpha' } @{ Plugins::AudioTimeMachine::Catalog::toAsk($cat) }), '...and that artist not asked about again for a while');
Plugins::AudioTimeMachine::Catalog::sync($cat, [ grep { $_->{norm} ne 'alpha' } @$artists ]);
is_deeply([ $cat->selectrow_array(q{SELECT COUNT(*) FROM albums WHERE artist_norm = 'alpha'}),
	$cat->selectrow_array(q{SELECT COUNT(*) FROM artists WHERE norm = 'alpha'}) ], [0, 0], 'an artist gone from the library: gone, and its albums');
Plugins::AudioTimeMachine::Catalog::sync($cat, $artists);

# What Music & Artist Information found: saved, unless MusicBrainz was asked since.
$cat->do(q{UPDATE artists SET looked_at = ? WHERE norm = 'alpha'}, undef, time());   # MusicBrainz asked about it now
my $n = Plugins::AudioTimeMachine::Catalog::importMai($cat, { beta => { at => time(), albums => [ { title => 'Two', date => '1984-10-01' } ] },
	alpha => { at => 1, albums => [ { title => 'Old', date => '1970' } ] }, nobody => { at => time(), albums => [ { title => 'X', date => '1999' } ] } });
is($n, 1, 'Music & Artist Information\'s albums saved for an artist of the catalog not asked about since');
is_deeply($cat->selectrow_arrayref(q{SELECT a.title, r.via FROM albums a JOIN artists r ON r.norm = a.artist_norm WHERE a.artist_norm = 'beta'}), ['Two', 'mai'], '...as its');

# Similar artists: of the most-held own artists, their ids found first; not the library's own; a few each.
my $mbStub = bless { ids => { 'Alpha' => $B } }, 'MbStub';
sub MbStub::artist { my ($s, $name) = @_; push @{ $s->{asked} }, $name; $s->{ids}{$name} // '' }
sub MbStub::albums { my ($s, $id) = @_; push @{ $s->{albums} }, $id; $s->{fail}{$id} ? undef : [ { title => "By $id", date => '1975-05-05' } ] }
my $lbStub = bless {}, 'LbStub';
sub LbStub::similar { my ($s, $ids) = @_; push @{ $s->{asked} }, @$ids;
	return +{ map { my $id = $_; ($id => [ { mbid => $A, name => 'Beta', score => 9 }, map { { mbid => sprintf('%08d-2222-2222-2222-222222222222', $_), name => "Like $id $_", score => 8 - $_ } } 1 .. 7 ]) } @$ids } }
my $seeds = Plugins::AudioTimeMachine::Catalog::similar($cat, $lbStub, $mbStub);
is($seeds, scalar(grep { $_->{mbid} || $_->{norm} eq 'alpha' } @$artists), 'seeds: own artists whose MusicBrainz ids are known or found');
my $simRows = $cat->selectcol_arrayref(qq{SELECT name FROM artists WHERE source = 'similar' AND seed = 'fleetwood mac' ORDER BY score DESC});
is_deeply($simRows, [ map { "Like $A $_" } 1 .. 5 ], '...five like each, never one the library has');
is(Plugins::AudioTimeMachine::Catalog::similar($cat, $lbStub, $mbStub), 0, '...not asked about again for a month');
$cat->do(q{UPDATE artists SET mbid = NULL WHERE norm = 'alpha'});
@{ $mbStub->{asked} } = ();
Plugins::AudioTimeMachine::Catalog::similar($cat, $lbStub, $mbStub, until => time() - 1);
is_deeply($mbStub->{asked}, [], '...and no id looked for once the time is up');
$cat->do(q{UPDATE artists SET mbid = ? WHERE norm = 'alpha'}, undef, $B);
my $r = Plugins::AudioTimeMachine::Catalog::albumsFor($cat, $mbStub, until => time() + 60);
ok($r->{done} >= 5, 'albums asked for, for the artists to ask about');
$mbStub->{fail}{$A} = 1;
$cat->do(q{UPDATE artists SET looked_at = NULL WHERE norm = 'fleetwood mac'});
Plugins::AudioTimeMachine::Catalog::albumsFor($cat, $mbStub, until => time() + 60);
ok((grep { $_->{norm} eq 'fleetwood mac' } @{ Plugins::AudioTimeMachine::Catalog::toAsk($cat) }), 'not answered: asked about again next run');
delete $mbStub->{fail}{$A};   # one left to ask, answerable
$r = Plugins::AudioTimeMachine::Catalog::albumsFor($cat, $mbStub, until => time() - 1);
is($r->{done}, 0, '...and none once the time is up');
$cat->disconnect;

# The helper program: plan and build, with no network wanted.
open(my $inc, '>', "$dir/inc") or die; print $inc "$_\n" for grep { !ref } @INC; close $inc;
my $script = "$FindBin::Bin/../AudioTimeMachine/bin/tm_catalog.pl";
unlink "$dir/catalog.db";
sub helper { my $out = `"$^X" "$script" --inc-file "$dir/inc" --lms-db "$lms" --catalog-db "$dir/catalog.db" --status-file "$dir/st.json" --ask-file "$dir/ask.json" --mai-file "$dir/mai.json" @_ 2>&1`;
	eval { $json->decode((split /\n/, $out)[-1]) } || { raw => $out } }
my $s = helper('--mode', 'plan');
is_deeply([ @$s{qw(status mode)}, $s->{to_ask} > 0 ], ['ok', 'plan', 1], 'tm_catalog.pl plans') or diag explain $s;
is(got("$dir/ask.json")->[0]{name}, 'Alpha', '...listing the artists for Music & Artist Information');
put("$dir/mai.json", { alpha => { at => time(), albums => [ { title => 'One', date => '1973-12-07' } ] } });
$s = helper('--mode', 'build', '--own', 0, '--similar', 0, '--secs', 5);
is_deeply([ @$s{qw(status mai_saved albums albums_with_day)} ], ['ok', 1, 1, 1], '...and builds: what it found saved') or diag explain $s;

# On Lyrion's thread: plan, Music & Artist Information, build; again later.
$Stubs::PREFS{'server:cachedir'} = $dir;
Plugins::AudioTimeMachine::Jobs::init();
Plugins::AudioTimeMachine::HelperManager::init();
my (@steps, %DISC, @DISC);
no warnings 'redefine';
*Plugins::AudioTimeMachine::HelperManager::catalog = sub { my ($mode, $cb) = @_; push @steps, $mode;
	Slim::Utils::Timers::setTimer(undef, time(), sub { $cb->({ status => 'ok', albums => 1, artists_own => 1, artists_similar => 0, pending => $mode eq 'build' ? 3 : 0 }) }) };
use warnings 'redefine';
package Plugins::MusicArtistInfo::MusicBrainz;
sub getDiscography { my ($c, $client, $cb, $args) = @_; push @DISC, $args->{artist}; my $d = $DISC{ $args->{artist} }; return if ($d // '') eq 'silent';
	Slim::Utils::Timers::setTimer(undef, time(), sub { $cb->($d) }) }
package main;
put(Plugins::AudioTimeMachine::HelperManager::catalogAskFile(), [ { norm => 'alpha', name => 'Alpha' }, { norm => 'beta', name => 'Beta' }, { norm => 'gamma', name => 'Gamma' } ]);
%DISC = (Alpha => [ { title => 'One', date => '1973-12-07', mbid => 'x' }, { title => 'Undated', date => '' } ], Beta => [], Gamma => 'silent');
%Slim::Utils::PluginManager::ENABLED = ('Plugins::MusicArtistInfo::Plugin' => 1);
my $P = sub { $Stubs::PREFS{"plugin.audiotimemachine:$_[0]"} = $_[1] };
$P->(svc_share => 0);
ok(!Plugins::AudioTimeMachine::CatalogFinder::run(), 'streaming services off: no catalog');
$P->(svc_share => 50); $P->(musicbrainz => 0);
ok(!Plugins::AudioTimeMachine::CatalogFinder::run(), 'MusicBrainz off: none');
$P->(musicbrainz => 1);
{
	no warnings 'redefine';
	my %busy = (index => 1);
	local *Plugins::AudioTimeMachine::HelperManager::running = sub { $busy{ $_[0] } ? 1 : 0 };
	local *Plugins::AudioTimeMachine::DayFinder::running = sub { $busy{days} ? 1 : 0 };
	@Stubs::TIMERS = ();
	ok(!Plugins::AudioTimeMachine::CatalogFinder::run(), 'not while the index is built (it asks MusicBrainz too)');
	Plugins::AudioTimeMachine::CatalogFinder::_soon();
	my ($t) = grep { $_->{code} == \&Plugins::AudioTimeMachine::CatalogFinder::_soon } @Stubs::TIMERS;
	ok($t && abs($t->{at} - Time::HiRes::time() - 600) < 5 && !@steps, '...its own timer waits its turn, ten minutes');
	%busy = (days => 1);
	ok(!Plugins::AudioTimeMachine::CatalogFinder::run(), '...nor while release days are asked about');
}
@Stubs::TIMERS = ();
ok(Plugins::AudioTimeMachine::CatalogFinder::run(), 'otherwise built');
ok(!Plugins::AudioTimeMachine::CatalogFinder::run(), '...once at a time');
for (1 .. 200) { last unless grep { $_->{code} != \&Plugins::AudioTimeMachine::CatalogFinder::_soon } @Stubs::TIMERS; Stubs::runOne() }
is_deeply([ \@steps, \@DISC ], [ ['plan', 'build'], ['Alpha', 'Beta', 'Gamma'] ], 'planned; each artist asked of Music & Artist Information in turn; built');
is_deeply(got(Plugins::AudioTimeMachine::HelperManager::catalogMaiFile()), { alpha => { at => got(Plugins::AudioTimeMachine::HelperManager::catalogMaiFile())->{alpha}{at},
	albums => [ { title => 'One', date => '1973-12-07', mbid => 'x' } ] } }, '...its albums with dates kept; none, or silence, left to MusicBrainz');
my ($again) = grep { $_->{code} == \&Plugins::AudioTimeMachine::CatalogFinder::_soon } @Stubs::TIMERS;
ok($again && abs($again->{at} - Time::HiRes::time() - 3600) < 5, 'artists left: again in an hour');
ok(!Plugins::AudioTimeMachine::CatalogFinder::running(), 'and over');

done_testing;

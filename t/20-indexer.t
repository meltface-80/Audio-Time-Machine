use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use LmsDb;
use File::Temp qw(tempdir);
use JSON::XS ();
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::IndexEnrich;
use Plugins::AudioTimeMachine::MusicBrainz;

plan skip_all => 'Audio::Scan, DBD::SQLite and JSON::XS are needed' unless eval { require Audio::Scan; require DBD::SQLite; 1 };

# tm_db_indexer.pl as HelperManager starts it: a program of its own, Lyrion's library read-only, the index renamed into
# place, the status file and STDOUT saying what it did.
my $dir = tempdir(CLEANUP => 1);
my ($lms, $id) = LmsDb::make($dir);
{   # what Lyrion keeps of what the plugin played: a spoken bumper (a file in its cache folder) and its own URLs
	my $l = DBI->connect("dbi:SQLite:dbname=$lms", '', '', { RaiseError => 1 });
	$l->do(q{INSERT INTO tracks (id, url, urlmd5, title, year, audio, remote, timestamp) VALUES (?, ?, ?, ?, ?, 1, ?, 1000)}, undef, @$_)
		for [90, 'file:///cache/AudioTimeMachine/bumpers/0a1b.flac', 'md5-90', 'December 10, 1973', undef, 0],
			[91, 'timemachine://otd', 'md5-91', 'On This Day', undef, 0], [92, 'timemachine://track/1?dsp=vinyl', 'md5-92', 'Song A', 1973, 0];
	$l->disconnect;
}
my $index = "$dir/timemachine_index.db";
my $status = "$dir/status.json";
my $script = "$FindBin::Bin/../AudioTimeMachine/bin/tm_db_indexer.pl";
open(my $inc, '>', "$dir/inc") or die; print $inc "$_\n" for grep { !ref } @INC; close $inc;

sub run {
	my $out = `"$^X" "$script" --inc-file "$dir/inc" --lms-db "$lms" --index-db "$index" --status-file "$status" 2>&1`;
	return (($? >> 8), eval { JSON::XS->new->utf8->decode((split /\n/, $out)[-1]) } || { raw => $out });
}

my $mtime = (stat $lms)[9];
my ($code, $r) = run();
is($code, 0, 'the indexer ends well') or diag explain $r;
is($r->{status}, 'ok', 'and says so');
is($r->{indexed_tracks}, 9, 'every audio track indexed');
is($r->{files_read}, 8, 'each local file read once (not the streaming track)');
is((stat $lms)[9], $mtime, "Lyrion's library untouched");
ok(-f $index && !glob("$index.tmp.*"), 'the index in place, no temporary file left');
my $st = JSON::XS->new->utf8->decode(do { local $/; open(my $f, '<', $status) or die; <$f> });
is($st->{status}, 'ok', 'the status file says the same');

my $dbh = Plugins::AudioTimeMachine::IndexDB::connect($index, 1);
sub row { $dbh->selectrow_hashref('SELECT * FROM indexed_tracks WHERE track_id = ?', undef, $id->{ $_[0] }) }
sub ymd { my $r = row(shift); join '-', map { $_ // 'x' } @$r{qw(release_year release_month release_day)}, $r->{date_source} // 'x' }
is(ymd('a'), '1973-12-7-tag', 'FLAC: ORIGINALDATE before DATE');
is(ymd('a2'), '1973-12-7-album', "a track with no date of its own takes its album's day");
is(ymd('b'), '1984-10-1-tag', 'MP3 ID3v2.4: TDOR');
is(ymd('c'), '1969-7-22-tag', 'MP3 ID3v2.3: TORY with TYER/TDAT');
is(ymd('d'), '2001-3-5-tag', 'MP4: ©day');
is(ymd('r1'), '2004-x-x-library', "no tags: Lyrion's year");
is(ymd('q'), '2010-x-x-library', 'a streaming track: Lyrion\'s year');
is(row('a')->{norm_artist}, 'alpha', 'artist normalized');
is(row('r1')->{norm_album}, 'rumours', 'album normalized (Deluxe dropped)');
is_deeply($dbh->selectcol_arrayref('SELECT genre_name FROM track_genres WHERE track_id = ?', undef, $id->{b}), ['christmas'], 'genres, lowercase');
is($r->{exact_dates}, 5, 'five tracks with an exact day');
$dbh->disconnect;

# Again, nothing changed: no file is read again.
($code, $r) = run();
is($r->{files_read}, 0, 'a second build reads no unchanged file again');
is($r->{exact_dates}, 5, 'and knows the same dates');

# MusicBrainz, through a stand-in for its web service: the reissue gets the first release's day, the album with a
# release id is asked by that id, each answer kept so it is never asked again.
my @asked;
my %answer = (
	'release-group/?query' => { 'release-groups' => [
		{ score => 100, title => 'Rumours', 'first-release-date' => '1977-02-04', 'artist-credit' => [{ name => 'Fleetwood Mac' }] },
		{ score => 95, title => 'Rumours', 'first-release-date' => '2004-03-01', 'artist-credit' => [{ name => 'Fleetwood Mac' }] },
		{ score => 99, title => 'Rumours Live', 'first-release-date' => '1970-01-01', 'artist-credit' => [{ name => 'Fleetwood Mac' }] } ] },
	'release/0f1e2d3c' => { 'release-group' => { 'first-release-date' => '1999-01-02' } },
);
my $http = bless {}, 'FakeHttp';
sub FakeHttp::get {
	my (undef, $url) = @_;
	push @asked, $url;
	my ($k) = grep { index($url, $_) > 0 } keys %answer;
	return { success => 0, status => 599 } unless $k;
	return { success => 1, content => JSON::XS->new->utf8->encode($answer{$k}) };
}
my @waited;
my $mb = Plugins::AudioTimeMachine::MusicBrainz->new(http => $http, wait => sub { push @waited, shift });
is($mb->available, '', 'MusicBrainz can be asked');
$dbh = Plugins::AudioTimeMachine::IndexDB::connect($index);
my $lk = Plugins::AudioTimeMachine::IndexEnrich::lookup($dbh, $mb, max => 10);
is($lk->{found}, 2, 'two albums dated by MusicBrainz');
is(ymd('r1') . ' ' . ymd('r2'), '1977-2-4-musicbrainz 1977-2-4-musicbrainz', 'the reissue takes the first release, all its tracks');
is(ymd('m'), '1999-1-2-musicbrainz', 'asked by its release id');
like(join(' ', @asked), qr{/release/0f1e2d3c-4b5a-6978-8a9b-0c1d2e3f4a5b\?inc=release-groups}, 'the release id asked for directly');
like(join(' ', @asked), qr{musicbrainz\.org/ws/2/release-group/\?query=releasegroup%3A%22rumours%22}, 'the search asks for the album without its edition tag');
ok(@waited >= 1 && !(grep { $_ > 1.1 } @waited), 'requests 1.1 s apart, never more than that waited');
my $n = @asked;
$lk = Plugins::AudioTimeMachine::IndexEnrich::lookup($dbh, $mb, max => 10);
is(scalar @asked, $n, 'nothing asked twice');
my %keys = map { ($_->[0] => $_->[1]) } @{ $dbh->selectall_arrayref('SELECT album_key, date FROM mb_cache') };
ok(exists $keys{"zeta\tonline"} && $keys{"zeta\tonline"} eq '', 'no match kept too, as ""');
$dbh->disconnect;

# A rebuild keeps what MusicBrainz said without asking again.
($code, $r) = run();
$dbh = Plugins::AudioTimeMachine::IndexDB::connect($index, 1);
is(ymd('r1'), '1977-2-4-musicbrainz', 'a rebuild applies the kept answers');
is($r->{exact_dates}, 8, 'eight exact days now');

# A search never takes a later release group, nor one whose title or artist differ.
@asked = ();
is($mb->search('Fleetwood Mac', 'Rumours', 1976), '', 'nothing earlier than the library\'s own year matches: no date');
is($mb->search('Fleetwood Mac', 'Rumours (Super Deluxe)', 2004), '1977-02-04', 'an edition in brackets still matches');
done_testing;

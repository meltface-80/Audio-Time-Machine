use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use Index;
use File::Temp qw(tempdir);
use Plugins::AudioTimeMachine::WikiCharts;
use Plugins::AudioTimeMachine::Charts;
use Plugins::AudioTimeMachine::Match;
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::Resolver;

plan skip_all => 'DBD::SQLite and JSON::XS are needed' unless eval { require DBD::SQLite; require JSON::XS; 1 };

# Wikitext written for these tests in the three layouts Wikipedia's lists of number ones use (no page of Wikipedia's
# is copied here): a UK decade page, a US decade page, and a page with a row for every week.
my $UK = <<'W';
Intro text.<ref>{{cite web|title=x}}</ref>
{|class="wikitable plainrowheaders sortable"
|-
!scope=col|{{Abbr|No.|Number}}
!scope=col|Artist{{#tag:ref|Notes {{cite web|url=http://x|title=y}}|group="nb"}}
!scope=col|Single<ref group="nb" name="all"/>
!scope=col|Record label
!scope=col|Week ending date<ref group="nb" name="all"/>
!scope=col|Weeks at<br />number one
|-class="unsortable"
!scope=row style="text-align:center;" colspan=6 bgcolor=#F2F2F2|{{anchor|1980}}{{sort|447.1|1980}}
|-
!scope=row style="text-align:center;"|448
| [[Pink Floyd]]||"[[Another Brick in the Wall|Another Brick in the Wall (Part II)]]"
| [[Harvest Records|Harvest]]||{{dts|format=dmy|1979|12|15}}||align="center"|5
|-
!scope=row style="text-align:center;"|449
| [[The Pretenders|Pretenders]]||"[[Brass in Pocket]]"
| Real ||{{dts|format=dmy|1980|1|19}}||align="center"|2
|-
!scope=row style="text-align:center;"|451
| {{sortname|Kenny|Rogers}}||"[[Coward of the County]]"
| [[United Artists Records|United Artists]]||{{dts|format=dmy|1980|2|16}}||align="center"|2
|-
!scope=row style="text-align:center;"|452
| [[Snap!]]||"{{sortname|The|Power|The Power (Snap! song)}}"
| Arista ||{{dts|format=dmy|1980|03|1}}||align="center"|2
|-
!scope=row style="text-align:center;"|453
| [[Westlife]]||"[[I Have a Dream]]" / "[[Seasons in the Sun]]"
| RCA ||{{dts|format=dmy|1980|3|15}}||align="center"|4
|}
{| class="wikitable sortable"
! Artist !! Single !! Date
|-
| [[Elsewhere]] || "Side Table" || 1 January 1975
|}
W
my $uk = Plugins::AudioTimeMachine::WikiCharts::parse($UK, undef, 1980);
is_deeply([ map { "$_->{date}|$_->{artist}|$_->{title}" } @$uk ], [
	'1979-12-15|Pink Floyd|Another Brick in the Wall (Part II)',
	'1980-01-19|Pretenders|Brass in Pocket',
	'1980-02-16|Kenny Rogers|Coward of the County',
	'1980-03-01|Snap!|The Power',
	'1980-03-15|Westlife|I Have a Dream',
	'1980-03-15|Westlife|Seasons in the Sun',
], 'UK layout: dts dates, links, sortname, both sides of a double A-side, never the side table');

my $US = <<'W';
{|class="sortable wikitable"
|- class="unsortable"
! #
! <span id="1980"></span>Reached number one
!Artist(s)
!Single
!Record label
!Weeks at<br />number one
!Ref
|-
!colspan=7|{{anchor|10}}[[List of Billboard Hot 100 number ones of 1980|1980]]
|-
| 480 || January 5, 1980 || [[KC and the Sunshine Band]] || "[[Please Don't Go (KC and the Sunshine Band song)|Please Don't Go]]" || <div>[[TK Records]]</div> || 1 || <ref name=a>{{cite magazine|title=x}}</ref>
|-
| 485 || April 19, 1980 || [[Blondie (band)|Blondie]]
| style="background:#ff9;"|"[[Call Me (Blondie song)|Call Me]]"♪ <small>(1980)</small> || Chrysalis || 6 || <ref name=a />
|-
|1096
|January 18, 1981
|[[Roddy Ricch]]
|"[[The Box (Roddy Ricch song)|The Box]]"
|align="center"|11
|align="center"|<ref name="The Box">"The Box":
* {{Cite magazine|url=https://example.org|title=A}}
* {{Cite magazine|url=https://example.org|title=B}}</ref>
|}
W
my $us = Plugins::AudioTimeMachine::WikiCharts::parse($US, undef, 1980);
is_deeply([ map { "$_->{date}|$_->{artist}|$_->{title}" } @$us ], [
	"1980-01-05|KC and the Sunshine Band|Please Don't Go",
	'1980-04-19|Blondie|Call Me',
	'1981-01-18|Roddy Ricch|The Box',
], 'US layout: written dates, attributes on a cell, a row a line, a reference over several lines');

my $WEEKS = <<'W';
{| class="wikitable sortable plainrowheaders"
!scope=col|{{abbr|No.|Hot 100 No.1}}
! scope="col" |Issue date
! scope="col" |Title
! scope="col" |Artist(s)
|-
|align="center" rowspan=2|542
!scope=row|{{dts|January 7}}
| rowspan="2"| "[[Say Say Say]]"
| rowspan="2"| {{sortname|Paul|McCartney}} and [[Michael Jackson]]
|-
!scope=row|{{dts|January 14}}
|-
|align="center" rowspan=1|543
| January 21
| "[[Owner of a Lonely Heart]]"
| [[Yes (band)|Yes]]
|}
W
my $wk = Plugins::AudioTimeMachine::WikiCharts::parse($WEEKS, 1984);
is_deeply([ map { "$_->{date}|$_->{artist}|$_->{title}" } @$wk ], [
	'1984-01-07|Paul McCartney and Michael Jackson|Say Say Say',
	'1984-01-21|Yes|Owner of a Lonely Heart',
], 'a row a week: cells spanning rows, dates without a year, one entry for each run at number one');

is_deeply([ Plugins::AudioTimeMachine::WikiCharts::pages('UK', 1984) ], ['List of UK singles chart number ones of the 1980s'], 'the UK page for a year');
is_deeply([ Plugins::AudioTimeMachine::WikiCharts::pages('US', 1965) ], ['List of Billboard Hot 100 number-one singles from 1958 to 1969'], 'the US page for the 60s');
is_deeply([ Plugins::AudioTimeMachine::WikiCharts::pages('US', 1994) ], ['List of Billboard Hot 100 number-one singles of the 1990s'], 'the US page for the 90s');
is_deeply([ Plugins::AudioTimeMachine::WikiCharts::pages('US', 1950) ], [], 'none before the Hot 100');

# Fetching: index.php?action=raw, a redirect followed, failures said.
my @got;
my %pages;
my $http = bless {}, 'FakeHttp';
sub FakeHttp::get {
	my (undef, $url) = @_;
	push @got, $url;
	my ($k) = grep { index($url, "title=$_&") > 0 } keys %pages;
	return defined $k ? { success => 1, status => 200, content => $pages{$k} } : { success => 0, status => 404 };
}
%pages = ('List_of_UK_singles_chart_number_ones_of_the_1980s' => "#REDIRECT [[Moved Page]]\n", 'Moved_Page' => $UK);
my ($text) = Plugins::AudioTimeMachine::WikiCharts::fetch($http, 'List of UK singles chart number ones of the 1980s');
like($text, qr/Brass in Pocket/, 'a redirect followed');
like($got[0], qr{^https://en\.wikipedia\.org/w/index\.php\?title=List_of_UK_singles_chart_number_ones_of_the_1980s&action=raw$}, 'the raw page asked for');

# The library the charts are matched in.
my $dir = tempdir(CLEANUP => 1);
my $index = Index::make("$dir/timemachine_index.db", [
	[1, 1, 'Pretenders', 'Pretenders', 'Brass in Pocket', 1979, 11, 9, 1, 'Rock'],
	[2, 2, 'Kenny Rogers', 'Kenny', 'Coward of the County', 1979, undef, undef, 1, 'Country'],
	[3, 3, 'Pink Floyd', 'The Wall', 'Another Brick in the Wall, Part 2', 1979, 11, 30, 1, 'Rock'],
	[4, 4, 'Pink Floyd', 'Echoes Live', 'Another Brick in the Wall (Part II)', 2001, 11, 5, 1, 'Rock'],
	[5, 5, 'Paul McCartney', 'Pipes', 'Say Say Say', 1983, 10, 3, 1, 'Pop'],
	[6, 6, 'Snap!', 'World Power', 'The Power', 1990, 5, 1, 1, 'Dance'],
	[7, 3, 'Pink Floyd', 'The Wall', 'Another Brick in the Wall, Part 1', 1979, 11, 30, 1, 'Rock'],
]);
my $dbh = Plugins::AudioTimeMachine::IndexDB::connect($index, 1);
my $find = sub { my $t = Plugins::AudioTimeMachine::Match::find($dbh, @_); $t ? $t->{track_id} : undef };
is($find->('The Pretenders', 'Brass in Pocket', 1980), 1, 'the same artist and title ("The" aside)');
is($find->('Paul McCartney and Michael Jackson', 'Say Say Say', 1983), 5, 'an artist who is part of the chart\'s credit');
is($find->('Pink Floyd', 'Another Brick in the Wall (Part II)', 1979), 3, '"Part II" is "Part 2"; of two, the release nearest the chart\'s year, not the live one');
is($find->('Pink Floyd', 'Another Brick in the Wall (Part II)', 2001), 4, '...and nearest the other year');
is($find->('Pink Floyd', 'Another Brick in the Wall, Pt. 3', 1979), undef, 'an alike title with another number is another song');
is($find->('Kenny Rogers', 'Coward of the Countie', 1980), 2, 'an alike title by the same artist');
is($find->('Nobody', 'Brass in Pocket Edit', 1980), undef, 'nothing by someone else');
is($find->('Pretenders', 'Brass in Pocket', 1980, ' AND t.track_id NOT IN (1)'), undef, 'avoided tracks never');
$dbh->disconnect;

# Chart mode: Wikipedia's number ones up to the date, fetched once and kept.
%pages = ('List_of_UK_singles_chart_number_ones_of_the_1980s' => $UK, 'List_of_UK_singles_chart_number_ones_of_the_1970s' => <<'W');
{|class="wikitable"
! No. !! Artist !! Single !! Week ending date
|-
| 447 || [[Nobody Here]] || "Not Kept" || {{dts|format=dmy|1979|11|24}}
|}
W
@got = ();
my %job = (mode => 'chart', region => 'UK', target_date => '1980-02-20', index_db => $index, cache_dir => $dir, wiki => 1, chart_count => 10);
my $m = Plugins::AudioTimeMachine::Resolver::run({ %job }, $http);
is($m->{status}, 'ok', 'a chart answers');
is_deeply([ map { $_->{track_id} } @{ $m->{items} } ], [3, 1, 2], 'the number ones up to the date found in the library, oldest first');
is($m->{items}[1]{label}, 'UK #1, Jan 1980', 'each labelled');
ok(-f "$dir/charts/wiki-list-of-uk-singles-chart-number-ones-of-the-1980s.json", 'the page kept');
my $asked = @got;
$m = Plugins::AudioTimeMachine::Resolver::run({ %job }, $http);
is(scalar @got, $asked, 'a past decade is never fetched again');
$m = Plugins::AudioTimeMachine::Resolver::run({ %job, wiki => 0 }, undef);
is(scalar @{ $m->{items} }, 3, 'and is there with fetching off');
$m = Plugins::AudioTimeMachine::Resolver::run({ %job, region => 'US', wiki => 0 }, undef);
like($m->{note}, qr/fetching from Wikipedia is off/, 'nothing kept and fetching off: it says so');

# Chart files the owner adds win over Wikipedia: the week's whole chart as a countdown; read again when they change.
mkdir "$dir/csv";
open(my $fh, '>:utf8', "$dir/csv/uk.csv") or die;
print $fh qq{Date,Region,Position,Artist,Title\n1980-02-16,UK,1,Kenny Rogers,Coward of the County\n1980-02-16,UK,2,"Pretenders, The",Brass in Pocket\n1980-02-16,UK,3,Snap!,"The Power"\n1980-02-09,UK,1,Pink Floyd,Another Brick in the Wall (Part II)\n};
close $fh;
$m = Plugins::AudioTimeMachine::Resolver::run({ %job, charts_dir => "$dir/csv" }, $http);
is_deeply([ map { $_->{track_id} } @{ $m->{items} } ], [6, 1, 2], 'the week\'s chart, last position first, what the library has');
is($m->{items}[0]{label}, '#3 UK Chart, Feb 1980', 'labelled with its position');
$m = Plugins::AudioTimeMachine::Resolver::run({ %job, charts_dir => "$dir/csv", target_date => '1980-02-12' }, $http);
is_deeply([ map { $_->{track_id} } @{ $m->{items} } ], [3], 'the latest week on or before the date');
open($fh, '>>:utf8', "$dir/csv/uk.csv") or die; print $fh "1980-02-23,UK,1,Pretenders,Brass in Pocket\n"; close $fh;
utime time + 5, time + 5, "$dir/csv/uk.csv";
$m = Plugins::AudioTimeMachine::Resolver::run({ %job, charts_dir => "$dir/csv", target_date => '1980-02-25' }, $http);
is_deeply([ map { $_->{track_id} } @{ $m->{items} } ], [1], 'a changed file read again');
$m = Plugins::AudioTimeMachine::Resolver::run({ %job, charts_dir => "$dir/csv", target_date => '1980-06-01' }, $http);
is($m->{items}[0]{label}, 'UK #1, Dec 1979', 'no chart file near the date: Wikipedia\'s number ones');
done_testing;

use strict;
use warnings;
use utf8;
use FindBin;
use lib "$FindBin::Bin/lib";
use File::Spec::Functions qw(catfile catdir);
use Test::More;
use RealLyrion;

# THE PLUGIN IN A REAL LYRION, END TO END (CI's "Real Lyrion" job; LYRION_SRC names a checkout of Lyrion's source).
# Installed from its zip as Lyrion installs a plugin from a repository; a library of FLAC files scanned by Lyrion; a
# squeezelite player; then every way to play is used as Material uses it (its menus' play actions, the plugin's
# commands, a favourite) and what Lyrion then plays is checked: the right tracks, and the player playing them.
plan skip_all => 'set LYRION_SRC to a checkout of Lyrion (slimserver.pl) to run this' unless $ENV{LYRION_SRC} && -f catfile($ENV{LYRION_SRC}, 'slimserver.pl');
for my $p (qw(flac squeezelite zip)) { system("command -v $p >/dev/null") == 0 or BAIL_OUT("$p is needed") }

my $MAC = '02:00:00:00:00:01';
my $root = "$FindBin::Bin/..";
my $L = RealLyrion->new(src => $ENV{LYRION_SRC}, port => $ENV{LYRION_PORT});

# THE LIBRARY: three albums released on today's month and day (one of them Christmas), one released on another day,
# four for Drift from 1965-01-01 (a fifth known only to its year) and an 80s album known only to its year.
my ($Y, $M, $D) = (localtime)[5, 4, 3];
my $md = sprintf('%02d-%02d', $M + 1, $D);
my @lib;
sub album {
	my ($group, $artist, $album, $date, $genre, $n) = @_;
	my ($year) = $date =~ /^(\d{4})/;
	push @lib, map { { file => "$group-$year-$_.flac", artist => $artist, album => $album, title => "$album $_", track => $_, genre => $genre, date => $date, group => $group } } 1 .. $n;
}
album('otdA', 'Artist A', 'Seventy Three', "1973-$md", 'Rock', 3);
album('otdB', 'Artist B', 'Eighty Four', "1984-$md", 'Pop', 3);
album('otdC', 'Artist C', 'Ninety', "1990-$md", 'Christmas', 2);
album('off', 'Artist D', 'Another Day', sprintf('1977-%02d-15', ($M + 6) % 12 + 1), 'Rock', 2);
for my $d ('01-05', '02-10', '03-20', '04-15') {
	my $day = $d eq $md ? substr($d, 0, 3) . sprintf('%02d', substr($d, 3) + 1) : $d;
	album('drift' . substr($d, 0, 2), "Drifter $d", "Sixty Five $d", "1965-$day", 'Beat', 3);
}
album('driftY', 'Drifter Y', 'Sixty Five', '1965', 'Beat', 2);
album('fm', 'Artist F', 'Eighties FM', '1985', 'Pop', 3);
my @OTD = map { $_->{file} } grep { $_->{group} =~ /^otd/ } @lib;
my $yearOf = sub { $_[0] =~ /-(\d{4})-\d+\.flac$/ ? $1 : 0 };

my $zipDir = catdir($L->dir('base'), 'dist');
my $sha = `"$root/tools/build-zip.sh" "$zipDir"`;
like($sha, qr/^[0-9a-f]{40}$/, 'the zip is built');
is($L->writeLibrary(\@lib), 27, 'the library is written');
$L->installPlugin(catfile($zipDir, 'AudioTimeMachine.zip'));
ok($L->start, 'Lyrion starts') or BAIL_OUT('Lyrion did not start: ' . join('', ($L->stdout)[-40 .. -1]));

ok(-f catfile($L->dir('cache'), qw(InstalledPlugins Plugins AudioTimeMachine install.xml)), 'Lyrion installed the plugin from its zip');
my $st = $L->rpc(undef, 'audiotimemachine', 'status');
ok($st && exists $st->{index_status}, 'the plugin is loaded: its status command answers') or BAIL_OUT('the plugin is not loaded');

sub pref { my ($k, $v) = @_; $L->rpc(undef, 'pref', "plugin.audiotimemachine:$k", $v) }
sub prefOf { my $r = $L->rpc(undef, 'pref', "plugin.audiotimemachine:$_[0]", '?'); $r ? $r->{_p2} : undef }
pref(musicbrainz => 0);   # no asking the internet: what is tested is this library
pref(wiki => 0);
pref(charts_dir => $L->dir('charts'));
is(prefOf('wiki'), 0, 'a setting is kept through Lyrion\'s pref command');

ok($L->player($MAC), 'the squeezelite player is connected');

# Lyrion scans the folder, then the plugin builds its date index (after the scan, or when asked)
$L->rpc(undef, 'pref', 'mediadirs', [ $L->dir('music') ]);
ok($L->waitFor(240, 'the scan', sub {
	my $n = $L->rpc(undef, 'info', 'total', 'songs', '?');
	my $r = $L->rpc(undef, 'rescan', '?');
	$n && ($n->{_songs} // 0) == @lib && $r && !$r->{_rescan};
}), 'Lyrion scanned the library') or BAIL_OUT('no scan');
my $asked = 0;
my $ix = $L->waitFor(300, 'the date index', sub {
	my $s = $L->rpc(undef, 'audiotimemachine', 'status') or return 0;
	return $s if ($s->{index_status} // '') eq 'ok' && ($s->{index_indexed_tracks} // 0) == @lib;
	if (($s->{index_status} // '') ne 'running' && time() - $asked > 20) { $L->rpc(undef, 'audiotimemachine', 'reindex'); $asked = time() }
	return 0;
});
ok($ix, 'the date index is built from the whole library') or BAIL_OUT('no index: ' . explain($L->rpc(undef, 'audiotimemachine', 'status')));
is($ix->{index_exact_dates}, 22, 'the files\' tags give 22 tracks their release day');

# WHAT LYRION PLAYS
my %urlOf;
sub entry {
	my $u = shift // '';
	return { kind => 'lib', file => $1 } if $u =~ m{^file://.*/music/([^/]+\.flac)$};
	return { kind => 'bumper' } if $u =~ m{/AudioTimeMachine/bumpers/};
	if ($u =~ m{^timemachine://track/(\d+)\?dsp=(\w+)$}) {
		my ($id, $dsp) = ($1, $2);
		$urlOf{$id} ||= do { my $r = $L->rpc(undef, 'songinfo', 0, 100, "track_id:$id", 'tags:u'); my ($h) = grep { $_->{url} } @{ ($r && $r->{songinfo_loop}) || [] }; $h ? $h->{url} : undef };
		my $e = entry($urlOf{$id});
		return { %$e, kind => 'era', dsp => $dsp, id => $id };
	}
	return { kind => 'other', url => $u };
}
sub now {
	my $r = $L->rpc($MAC, 'status', 0, 200, 'tags:u') or return undef;
	my $p = $L->rpc($MAC, 'audiotimemachine', 'status') || {};
	return { mode => $r->{mode} // '', time => $r->{time} // 0, cur => $r->{playlist_cur_index} // 0, plugin => $p->{mode} // '', resolving => $p->{resolving},
		drift_date => $p->{drift_date}, entries => [ map { entry($_->{url}) } @{ $r->{playlist_loop} || [] } ] };
}
sub files { [ map { $_->{file} } grep { $_->{kind} =~ /^(?:lib|era)$/ } @{ $_[0]{entries} } ] }

# [mode] started and Lyrion playing what it queued: the playlist when it is, else undef (and why, shown)
sub playing {
	my ($what, $mode, $min) = @_;
	my ($played, $last);
	my $ok = $L->waitFor(60, $what, sub {
		$last = now() or return 0;
		$played ||= $last->{mode} eq 'play' && ($last->{time} > 0 || $last->{cur} > 0);
		return $last->{plugin} eq $mode && !$last->{resolving} && @{ files($last) } >= ($min || 1) && $played ? $last : 0;
	});
	diag("$what: " . explain($last)) unless $ok;
	return $ok;
}

sub sameSet { my ($got, $want, $name) = @_; is_deeply([ sort @$got ], [ sort @$want ], $name) }

# Material's menus: an item found by its words, played with the action Lyrion gives it
sub items {
	my $id = shift;
	return $L->rpc($MAC, 'audiotimemachine', 'items', 0, 200, 'menu:audiotimemachine', (defined $id ? "item_id:$id" : ()));
}
sub menuPlay {
	my @path = @_;
	my ($id, $item, $base);
	for my $words (@path) {
		my $r = items($id) or return fail("the menu at $words answers");
		$base = $r->{base};
		($item) = grep { ($_->{text} // '') eq $words } @{ $r->{item_loop} || [] };
		return fail("the menu has \x{201C}$words\x{201D}: " . join(', ', map { $_->{text} // '' } @{ $r->{item_loop} || [] })) unless $item;
		$id = ($item->{params} || {})->{item_id} // ((($item->{actions} || {})->{go} || {})->{params} || {})->{item_id};
	}
	my $a = ($item->{actions} || {})->{play};
	my ($cmd, %p) = $a ? ($a->{cmd}, %{ $a->{params} || {} })
		: ($base->{actions}{play}{cmd}, %{ $base->{actions}{play}{params} || {} }, %{ $item->{ $base->{actions}{play}{itemsParams} || 'params' } || {} });
	return fail("\x{201C}$path[-1]\x{201D} can be played") unless $cmd;
	$L->rpc($MAC, @$cmd, map { "$_:$p{$_}" } sort keys %p);
	return 1;
}

my $top = items();
is_deeply([ map { $_->{text} } @{ $top->{item_loop} || [] } ], ['On This Day', 'Time-Travel Drift', 'Historical Radio & Charts', 'Library Date Index'],
	'My Apps > Audio Time-Machine has its four menus');

# ON THIS DAY, from its menu's play item (as Material plays it)
ok(menuPlay('On This Day', 'Play On This Day Now'), 'On This Day is played from its menu');
my $now = playing('On This Day', 'on_this_day', scalar @OTD);
sameSet(files($now || {}), \@OTD, 'On This Day plays every track released on this day, and only those');
ok((grep { $_->{kind} eq 'bumper' } @{ ($now || {})->{entries} || [] }), 'with a spoken bumper (espeak-ng)');

# the user's own choice ends it
$L->rpc($MAC, 'playlist', 'play', 'file://' . catfile($L->dir('music'), 'off-1977-1.flac'));
ok($L->waitFor(20, 'the mode ending', sub { my $s = $L->rpc($MAC, 'audiotimemachine', 'status'); $s && ($s->{mode} // 'x') eq '' }), 'playing something else ends On This Day');

# a genre left out; then whole albums, in their order
pref(excluded_genres => ['christmas']);
$L->rpc($MAC, 'audiotimemachine', 'otd_play');
$now = playing('On This Day without Christmas', 'on_this_day', 6);
sameSet(files($now || {}), [ grep { !/^otdC/ } @OTD ], 'a genre left out is never played');
pref(excluded_genres => []);
$L->rpc($MAC, 'audiotimemachine', 'otd_play', 'unit:albums');
$now = playing('On This Day, full albums', 'on_this_day', scalar @OTD);
my @f = @{ files($now || {}) };
sameSet(\@f, \@OTD, 'full albums: every track of the day\'s albums');
my $inOrder = 1;
for my $i (1 .. $#f) { my ($g0, $n0) = $f[$i - 1] =~ /^(\w+)-\d+-(\d+)/; my ($g1, $n1) = $f[$i] =~ /^(\w+)-\d+-(\d+)/; $inOrder = 0 if $g0 eq $g1 && $n1 != $n0 + 1 }
my %runs; my $prev = ''; for (@f) { my ($g) = /^(\w+)-/; $runs{$g}++ if $g ne $prev; $prev = $g }
ok($inOrder && !grep({ $_ > 1 } values %runs), 'each album whole and in its order') or diag(explain(\@f));

# TIME-TRAVEL DRIFT from 1965-01-01, from its menu; more is queued as it plays
ok(menuPlay('Time-Travel Drift', 'Start Time-Travel Drift'), 'Drift is played from its menu');
$now = playing('Time-Travel Drift', 'drift', 4);
ok($now && !grep({ $yearOf->($_) != 1965 } @{ files($now) }), 'Drift from 1965-01-01 plays 1965\'s tracks') or diag(explain(files($now || {})));
ok($now && $now->{drift_date}, 'Drift says the date it has reached');
my %seen;
ok($L->waitFor(150, 'Drift adding more', sub { my $n = now() or return 0; $seen{$_}++ for @{ files($n) }; keys(%seen) > 6 }),
	'Drift adds more tracks as the player plays them (' . scalar(keys %seen) . ' seen)');
ok(!grep({ $yearOf->($_) != 1965 } keys %seen), 'all from 1965') or diag(explain([ sort keys %seen ]));

# AN ERA STATION, from Historical Radio & Charts
ok(menuPlay('Historical Radio & Charts', 'Era Stations', '80s FM'), 'the 80s station is played from its menu');
$now = playing('80s FM', 'station', 6);
sameSet(files($now || {}), [ map { $_->{file} } grep { $_->{date} =~ /^198/ } @lib ], '80s FM plays the library\'s 1980s');

# A CHART from the chart folder: a countdown, the song the library hasn't left out
open(my $csv, '>', catfile($L->dir('charts'), 'uk.csv')) or die $!;
print $csv "date,region,position,artist,title\n1984-$md,UK,1,Artist B,Eighty Four 1\n1984-$md,UK,2,Artist B,Eighty Four 2\n1984-$md,UK,3,Nobody,Not In This Library\n";
close $csv;
$L->rpc($MAC, 'audiotimemachine', 'start', "date:1984-$md", 'region:UK');
$now = playing('the chart', 'chart', 2);
is_deeply(files($now || {}), ['otdB-1984-2.flac', 'otdB-1984-1.flac'], 'a chart file\'s chart plays as a countdown of the songs the library has');

# THE ERA SOUND (experimental): tracks streamed through SoX
pref(dsp => 'am_1960s');
$L->rpc($MAC, 'audiotimemachine', 'otd_play');
$now = playing('On This Day with the AM sound', 'on_this_day', 1);
my @era = grep { $_->{kind} eq 'era' } @{ ($now || {})->{entries} || [] };
# (Lyrion lists the track playing by the file it is playing: one may show as the library's)
ok(@era && grep({ $_->{kind} eq 'lib' } @{ $now->{entries} }) <= 1, 'with an era sound, its tracks are queued as era-sound tracks') or diag(explain($now));
ok(@era && !grep({ my $f = $_->{file} // ''; !grep { $_ eq $f } @OTD } @era), 'and they are the day\'s tracks') or diag(explain(\@era));
# past the spoken bumper: an era-sound track itself playing, a second into it (Lyrion lists it by its file)
ok($L->waitFor(30, 'an era-sound track playing', sub {
	my $n = now() or return 0;
	$n->{mode} eq 'play' && $n->{time} > 1 && (($n->{entries}[ $n->{cur} ] || {})->{kind} // '') =~ /^(?:lib|era)$/;
}), 'Lyrion plays them') or diag(explain(now()));
ok(grep({ /Matched: tmam->\w+ via: \[sox\]/ } $L->log), 'through SoX, with the AM filters (custom-convert.conf)')
	or diag(join '', grep { /Matched:|Using command|am_1960s|overrid/i } $L->log);
$L->rpc($MAC, 'time', 2);
ok($L->waitFor(20, 'SoX started at 2 s', sub { grep { /Using command for conversion: .*sox.* - trim 2(?:\.0*)? rate 44100/ } $L->log }), 'a seek in it: SoX starts at the time asked')
	or diag(join '', grep { /Matched:|Using command|seek/i } $L->log);
pref(dsp => 'none');

# PINNED TO HOME: a favourite, played as Material plays one
my $pin = $L->rpc($MAC, 'audiotimemachine', 'otd_pin');
is($pin && $pin->{pinned}, 1, 'On This Day is pinned');
my $fav = $L->rpc($MAC, 'favorites', 'exists', 'timemachine://otd');
ok($fav && $fav->{exists}, 'and is in Lyrion\'s favourites');
$L->rpc($MAC, 'playlist', 'play', 'file://' . catfile($L->dir('music'), 'off-1977-2.flac'));
$L->waitFor(20, 'the mode ending', sub { my $s = $L->rpc($MAC, 'audiotimemachine', 'status'); $s && ($s->{mode} // 'x') eq '' });
$L->rpc($MAC, 'favorites', 'playlist', 'play', 'item_id:' . ($fav->{index} // 0)) if $fav;
$now = playing('On This Day from its favourite', 'on_this_day', scalar @OTD);
sameSet(files($now || {}), \@OTD, 'the favourite plays On This Day');
$pin = $L->rpc($MAC, 'audiotimemachine', 'otd_pin');
is($pin && $pin->{pinned}, 0, 'and is unpinned again');

$L->rpc($MAC, 'audiotimemachine', 'stop');
is(($L->rpc($MAC, 'audiotimemachine', 'status') || {})->{mode}, '', 'stop leaves the mode');

# THE SETTINGS PAGE: shown, and saved as the browser sends it
my $page = $L->get('/plugins/AudioTimeMachine/settings/basic.html');
ok($page->{success} && $page->{content} =~ /name="pref_otd_limit"/, 'the settings page is shown') or diag(substr($page->{content} // '', 0, 2000));
my %form;
my $html = $page->{content} // '';
while ($html =~ /<select\b[^>]*\bname="([^"]+)"[^>]*>(.*?)<\/select>/gs) {
	my ($n, $opts) = ($1, $2);
	my ($v) = $opts =~ /<option\s+value="([^"]*)"\s*selected/;
	($v) = $opts =~ /<option\s+value="([^"]*)"/ unless defined $v;
	$form{$n} = $v;
}
while ($html =~ /<input\b([^>]*)>/g) {
	my $a = $1;
	my ($n) = $a =~ /\bname="([^"]+)"/ or next;
	my ($t) = $a =~ /\btype="([^"]+)"/;
	my ($v) = $a =~ /\bvalue="([^"]*)"/;
	next if ($t // 'text') =~ /^(?:submit|button|reset)$/;
	next if ($t // '') eq 'checkbox' && $a !~ /\bchecked\b/;
	$v = ($v // '') =~ s/&amp;/&/gr =~ s/&quot;/"/gr =~ s/&lt;/</gr =~ s/&gt;/>/gr;
	$form{$n} = exists $form{$n} ? [ (ref $form{$n} ? @{ $form{$n} } : $form{$n}), $v ] : $v;
}
my @keep = qw(otd_unit year_span interstitials drift_start drift_rate drift_source chart_region wiki musicbrainz charts_dir dsp svc_share svc_qobuz src_own);
my %before = map { ($_ => prefOf($_)) } @keep;
$form{pref_otd_limit} = 7;
$form{saveSettings} = 1;
my $saved = $L->post('/plugins/AudioTimeMachine/settings/basic.html', \%form);
ok($saved->{success}, 'the settings page saves');
is(prefOf('otd_limit'), 7, 'what was changed is kept');
is_deeply({ map { ($_ => prefOf($_)) } @keep }, \%before, 'and what was not is as it was');

# THE INDEX BUILT AGAIN after all that played: what the plugin played of its own (the spoken bumpers Lyrion keeps as
# tracks, the era-sound URLs) is not the library
my ($since, $again) = (time(), 0);
my $ix2 = $L->waitFor(180, 'the date index built again', sub {
	my $s = $L->rpc(undef, 'audiotimemachine', 'status') or return 0;
	return $s if ($s->{index_status} // '') eq 'ok' && ($s->{index_built_at} // 0) >= $since;
	if (($s->{index_status} // '') ne 'running' && time() - $again > 20) { $L->rpc(undef, 'audiotimemachine', 'reindex'); $again = time() }
	return 0;
});
ok($ix2, 'the date index is built again');
is($ix2 && $ix2->{index_indexed_tracks}, scalar @lib, 'from the library alone: none of the plugin\'s own bumpers or era-sound tracks');

# NOTHING WENT WRONG IN THE PLUGIN, AND IT STOPS CLEANLY
my @log = $L->log;
my @ours = grep { /AudioTimeMachine|audio time-machine/i } @log;
diag("the plugin's log:\n" . join('', @ours[ ($#ours > 200 ? $#ours - 200 : 0) .. $#ours ]));
my @perl = grep { m{Plugins/AudioTimeMachine/\S+ line \d+} } (@log, $L->stdout);
ok(!@perl, 'no Perl error or warning from the plugin') or diag(join '', @perl);
ok($L->stop, 'Lyrion stops');
my @left = grep { /tm_(?:db_indexer|resolver|catalog)\.pl/ && index($_, $L->dir('base')) >= 0 } `ps -eo args`;
ok(!@left, 'no helper is left running') or diag(join '', @left);

diag("server.log (end):\n" . join('', @log[ ($#log > 300 ? $#log - 300 : 0) .. $#log ])) unless Test::More->builder->is_passing;
done_testing;

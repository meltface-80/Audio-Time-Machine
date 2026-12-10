use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use File::Temp qw(tempdir);
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Settings;

my $dir = tempdir(CLEANUP => 1);
$Stubs::PREFS{'server:cachedir'} = $dir;
Plugins::AudioTimeMachine::Jobs::init();
my $P = sub { $Stubs::PREFS{"plugin.audiotimemachine:$_[0]"} };
$Stubs::ANSWERS{'genres'} = { genres_loop => [ map { { genre => $_ } } 'Rock', 'Christmas', 'Spoken Word', 'rock' ] };

# What is sent, checked: a value that isn't one keeps what was set.
my %sent = (saveSettings => 1, pref_otd_unit => 'albums', pref_otd_order => 'random', pref_otd_limit => '40', pref_otd_album_limit => '99',
	pref_year_span => '1980-1999', pref_excluded_genres => ['Christmas', 'Spoken Word'], pref_drift_excluded_genres => 'Rock',
	pref_drift_start => '1972-02-30', pref_drift_rate => 'year', pref_drift_source => 'hybrid', pref_chart_region => 'US', pref_tts => 'piper',
	pref_charts_dir => "  $dir/none  ", pref_interstitial_freq => '0', pref_wiki => 'on',
	pref_svc_share => '33', pref_svc_tidal => '1', pref_svc_qobuz => '9', pref_svc_spotify => '0');
my %p = %sent;
Plugins::AudioTimeMachine::Settings->handler(undef, \%p);
is_deeply([ map { $P->($_) } qw(otd_unit otd_order otd_limit otd_album_limit year_span drift_start drift_rate drift_source chart_region tts interstitial_freq) ],
	['albums', 'shuffle', 40, 3, '1980-1999', '1965-01-01', 'year', 'hybrid', 'US', 'piper', 3], 'kept, or what was set when not a value');
is_deeply([ $P->('excluded_genres'), $P->('drift_excluded_genres') ], [['christmas', 'spoken word'], ['rock']], 'genres, one ticked or several');
is_deeply([ map { $P->($_) } qw(wiki musicbrainz interstitials drift_own_genres) ], [1, 0, 0, 0], 'a box not sent is unticked');
is($P->('charts_dir'), "$dir/none", 'a folder without spaces around it');
is_deeply([ map { $P->("svc_$_") } qw(share qobuz tidal deezer spotify) ], [50, 1, 1, 3, 0], 'the streaming services\' share and order: one of the choices, or what was set');
is_deeply([ map { "$_->{name}:$_->{on}" } @{ $p{excluded_genres} } ], ['Christmas:1', 'Rock:0', 'Spoken Word:1'], 'Lyrion\'s genres, each once, the left out ticked');
ok($p{charts_dir_missing}, 'a chart folder that isn\'t there is said');

# The page drawn, with stand-ins for Lyrion's header, footer and its setting wrapper.
SKIP: {
	skip 'Template Toolkit is not installed', 8 unless eval { require Template; 1 };
	my $inc = tempdir(CLEANUP => 1);
	mkdir "$inc/settings";
	open(my $fh, '>', "$inc/settings/header.html"); print $fh "[% BLOCK setting %]<h2>[% title %]</h2>[% content %][% END %]"; close $fh;
	open($fh, '>', "$inc/settings/footer.html"); print $fh ''; close $fh;
	my $tt = Template->new({ INCLUDE_PATH => ["$FindBin::Bin/../AudioTimeMachine/HTML/EN", $inc], FILTERS => { string => sub { $_[0] } } });
	my $html = '';
	%p = ();
	Plugins::AudioTimeMachine::Settings->handler(undef, \%p);
	$p{prefs} = { map { ("pref_$_" => $P->($_)) } keys %Plugins::AudioTimeMachine::Jobs::DEFAULTS };
	ok($tt->process('plugins/AudioTimeMachine/settings/basic.html', \%p, \$html), 'the page is drawn') or diag $tt->error;
	like($html, qr{<option value="albums" selected="selected">Full Albums</option>}, 'the choice kept is selected');
	like($html, qr{<option value="1980-1999" selected="selected">}, '...each of them');
	like($html, qr{name="pref_excluded_genres" value="christmas" checked="checked"> Christmas}, 'a genre left out is ticked');
	unlike($html, qr{name="pref_excluded_genres" value="rock" checked}, '...one played is not');
	like($html, qr{CC BY-SA 4\.0}, 'Wikipedia\'s licence given');
	like($html, qr{Spotify: <select class="stdedit" name="pref_svc_spotify" id="pref_svc_spotify">.*?<option value="0" selected="selected">Never</option>}s, 'each service by name, its place kept');
	like($html, qr{name="pref_svc_share".*?<option value="50" selected="selected">50%</option>}s, '...and the share');
}
done_testing;

package Plugins::AudioTimeMachine::Jobs;

# THE PLUGIN'S SETTINGS, AND THE JOB A HELPER IS GIVEN FROM THEM (spec v2 §5.1), on Lyrion's thread. Settings are
# Lyrion's prefs (plugin.audiotimemachine); a job is the settings for a mode with what the player asked for.
#   init()                          the settings' defaults
#   prefs()                         the settings
#   build($client, $mode, \%p)      the job for [mode] (on_this_day, drift, station, chart) on [client]; p: date,
#                                   start_date, rate, station, region, limit (what was asked overrides the settings)
#   yearSpan($span)                 (min_year, max_year) of a year-span setting: all, 1950-1979, 1980-1999, 2000-
#   tts()                           the speech program this server has, as Bumpers.pm takes it, or undef
#   ua()                            the User-Agent MusicBrainz and Wikipedia are asked with

use strict;
use warnings;
use File::Spec;
use File::Spec::Functions qw(catfile);
use Slim::Utils::Prefs;
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::PlayerState;

our %DEFAULTS = (
	otd_unit => 'tracks', otd_order => 'shuffle', otd_limit => 25, otd_album_limit => 3, year_span => 'all',
	excluded_genres => [], interstitials => 1, interstitial_freq => 3,
	drift_start => '1965-01-01', drift_rate => 'week', drift_source => 'library', drift_window_days => 7,
	drift_own_genres => 0, drift_excluded_genres => [],
	chart_region => 'UK', chart_count => 20, wiki => 1, charts_dir => '', musicbrainz => 1,
	tts => 'auto', piper_model => '', dsp => 'none',
	svc_share => 50, svc_qobuz => 1, svc_tidal => 2, svc_deezer => 3, svc_spotify => 4, src_own => 1, src_similar => 1,
);
our %SPANS = ('all' => [undef, undef], '1950-1979' => [1950, 1979], '1980-1999' => [1980, 1999], '2000-' => [2000, undef]);
use constant DRIFT_FIRST => 6;   # tracks queued when Drift starts; then a few more as they run low
use constant DRIFT_MORE  => 4;

my $prefs = preferences('plugin.audiotimemachine');

sub init  { $prefs->init({ %DEFAULTS }) }
sub prefs { $prefs }

sub yearSpan { @{ $SPANS{ $_[0] // 'all' } || $SPANS{all} } }

sub _version { eval { Plugins::AudioTimeMachine::Plugin->_pluginDataFor('version') } || '0' }
sub ua { 'AudioTimeMachineForLMS/' . _version() . ' (https://github.com/meltface-80/Audio-Time-Machine)' }

sub _which {
	my $name = shift;
	my $found = eval { Slim::Utils::Misc::findbin($name) };
	return $found if $found && -x $found;
	for my $dir (File::Spec->path) { my $f = catfile($dir, $name); return $f if -x $f && !-d $f }
	return undef;
}

sub tts {
	my $want = $prefs->get('tts') // 'auto';
	return undef if $want eq 'off';
	my %t = (sox => _which('sox'));
	my $model = $prefs->get('piper_model');
	if ($want =~ /^(?:auto|piper)$/ && $model && -f $model && (my $p = _which('piper'))) { return { %t, engine => 'piper', path => $p, model => $model } }
	return undef if $want eq 'piper';
	for my $e ($want eq 'auto' ? ('espeak-ng', 'espeak') : ($want)) { my $p = _which($e) or next; return { %t, engine => $e, path => $p } }
	return undef;
}

sub _genres { [ map { lc } grep { defined && length } @{ $_[0] || [] } ] }

sub build {
	my ($client, $mode, $p) = @_;
	$p ||= {};
	my %j = (mode => $mode, wiki => $prefs->get('wiki') ? 1 : 0, ua => ua(), charts_dir => $prefs->get('charts_dir') || undef,
		region => uc($p->{region} || $prefs->get('chart_region') || 'UK'), chart_count => $prefs->get('chart_count') || 20,
		excluded_genres => _genres($prefs->get('excluded_genres')));
	if ($prefs->get('interstitials')) { $j{interstitial_freq} = $prefs->get('interstitial_freq') // 3; $j{tts} = tts() }
	else { $j{interstitial_freq} = 0 }
	if ($mode eq 'on_this_day') {
		@j{qw(target_date otd_unit otd_order limit album_limit)} = ($p->{date} || Plugins::AudioTimeMachine::Dates::today(),
			$p->{unit} || $prefs->get('otd_unit'), $prefs->get('otd_order'), $p->{limit} || $prefs->get('otd_limit'), $prefs->get('otd_album_limit'));
		@j{qw(min_year max_year)} = yearSpan($prefs->get('year_span'));
	}
	elsif ($mode eq 'drift') {
		@j{qw(target_date drift_source drift_window_days limit)} = (Plugins::AudioTimeMachine::PlayerState::driftDate($client) || $p->{start_date} || $prefs->get('drift_start'),
			$prefs->get('drift_source'), $prefs->get('drift_window_days'), $p->{limit} || DRIFT_FIRST);
		$j{excluded_genres} = _genres($prefs->get('drift_excluded_genres')) if $prefs->get('drift_own_genres');
		$j{otd_unit} = 'tracks';
	}
	elsif ($mode eq 'station') { @j{qw(station target_date)} = ($p->{station}, $p->{date}) }
	elsif ($mode eq 'chart')   { $j{target_date} = $p->{date} || Plugins::AudioTimeMachine::Dates::today() }
	delete @j{ grep { !defined $j{$_} } keys %j };
	return \%j;
}

1;

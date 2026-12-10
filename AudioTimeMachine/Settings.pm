package Plugins::AudioTimeMachine::Settings;

# THE PLUGIN'S SETTINGS PAGE (Settings > Plugins > Audio Time-Machine, spec v2 §4): On This Day's and Drift's defaults,
# the genres each leaves out (Lyrion's genres as checkboxes), bumpers and the speech program, the chart sources
# (Wikipedia, with its licence, and a folder of chart files) and MusicBrainz; the streaming services asked for what
# the library hasn't, and in what order; the date index's state, and building it again. The same prefs as the app's menus. What is sent is checked first: a value that isn't one keeps what was set.
#   clean(\%params)   the sent values made what the prefs keep

use strict;
use warnings;
use base qw(Slim::Web::Settings);
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::Indexing;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Menu;
use Plugins::AudioTimeMachine::ServiceApi;

my @PREFS = qw(otd_unit otd_order otd_limit otd_album_limit year_span excluded_genres interstitials interstitial_freq tts piper_model
	drift_start drift_rate drift_source drift_window_days drift_own_genres drift_excluded_genres chart_region chart_count wiki charts_dir musicbrainz dsp
	svc_share svc_qobuz svc_tidal svc_deezer svc_spotify src_own src_similar);
my %ENUM = (
	(map { ($_ => [ map { $_->[0] } @{ $Plugins::AudioTimeMachine::Menu::CHOICES{$_} } ]) } qw(otd_unit year_span drift_rate drift_source chart_region dsp
		svc_share svc_qobuz svc_tidal svc_deezer svc_spotify)),
	otd_order => [qw(shuffle chronological)], tts => ['auto', 'espeak-ng', 'espeak', 'piper', 'off'],
);
my %INT = (otd_limit => [1, 200], otd_album_limit => [1, 20], interstitial_freq => [1, 20], drift_window_days => [1, 60], chart_count => [1, 100]);
my @BOXES = qw(interstitials drift_own_genres wiki musicbrainz src_own src_similar);

sub name  { Slim::Web::HTTP::CSRF->protectName('PLUGIN_AUDIOTIMEMACHINE') }
sub page  { Slim::Web::HTTP::CSRF->protectURI('plugins/AudioTimeMachine/settings/basic.html') }
sub prefs { (Plugins::AudioTimeMachine::Jobs::prefs(), @PREFS) }

sub _list { my $v = shift; [ map { lc } grep { defined && length } (ref $v eq 'ARRAY' ? @$v : defined $v ? ($v) : ()) ] }

sub clean {
	my $p = shift;
	my $prefs = Plugins::AudioTimeMachine::Jobs::prefs();
	for my $k (keys %ENUM) { my $v = $p->{"pref_$k"}; $p->{"pref_$k"} = $prefs->get($k) unless defined $v && grep { $_ eq $v } @{ $ENUM{$k} } }
	for my $k (keys %INT) {
		my $v = $p->{"pref_$k"};
		$p->{"pref_$k"} = defined $v && $v =~ /^\s*(\d+)\s*$/ && $1 >= $INT{$k}[0] && $1 <= $INT{$k}[1] ? 0 + $1 : $prefs->get($k);
	}
	$p->{"pref_$_"} = $p->{"pref_$_"} ? 1 : 0 for @BOXES;
	$p->{"pref_$_"} = _list($p->{"pref_$_"}) for qw(excluded_genres drift_excluded_genres);
	my $d = $p->{pref_drift_start} // '';
	$p->{pref_drift_start} = $prefs->get('drift_start') unless $d =~ /^(\d{4})-(\d{2})-(\d{2})$/ && Plugins::AudioTimeMachine::Dates::valid($1, $2, $3)
		&& $d le Plugins::AudioTimeMachine::Dates::today();
	for (qw(charts_dir piper_model)) { my $v = $p->{"pref_$_"} // ''; $v =~ s/^\s+|\s+$//g; $p->{"pref_$_"} = $v }
}

sub handler {
	my ($class, $client, $params) = @_;
	clean($params) if $params->{saveSettings};
	my $prefs = Plugins::AudioTimeMachine::Jobs::prefs();
	my $now = sub { my $k = shift; $params->{saveSettings} ? $params->{"pref_$k"} : $prefs->get($k) };   # as it will be once kept
	my $r = Slim::Control::Request::executeRequest(undef, ['genres', 0, 9999]);
	my %seen;
	my @genres = grep { !$seen{ lc $_ }++ } sort { lc $a cmp lc $b } grep { defined && length } map { $_->{genre} } @{ ($r && $r->getResult('genres_loop')) || [] };
	for my $k (qw(excluded_genres drift_excluded_genres)) {
		my %out = map { (lc($_) => 1) } @{ $now->($k) || [] };
		my @kept = grep { !$seen{$_} } sort keys %out;   # left out, though Lyrion no longer has them
		$params->{$k} = [ map { { name => $_, value => lc $_, on => $out{ lc $_ } ? 1 : 0 } } @genres, @kept ];
	}
	my $tts = Plugins::AudioTimeMachine::Jobs::tts();
	$params->{tts_found} = $tts ? $tts->{engine} . ($tts->{sox} ? ' (with SoX)' : '') : '';
	my $dir = $now->('charts_dir') // '';
	$params->{charts_dir_missing} = length($dir) && !-d $dir ? 1 : 0;
	$params->{services} = { %Plugins::AudioTimeMachine::ServiceApi::NAME };
	$params->{choices} = { map { ($_ => [ map { { value => $_->[0], label => $_->[1] } } @{ $Plugins::AudioTimeMachine::Menu::CHOICES{$_} } ]) } keys %Plugins::AudioTimeMachine::Menu::CHOICES };
	Plugins::AudioTimeMachine::Indexing::start() if $params->{saveSettings} && $params->{reindex};
	$params->{index} = Plugins::AudioTimeMachine::Indexing::status();
	return $class->SUPER::handler($client, $params);
}

1;

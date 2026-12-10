package Stubs;

# STAND-INS FOR LYRION'S OWN MODULES, so the plugin's modules load and run under `prove` without a server. Only what the
# plugin calls is here. Timers run when a test calls Stubs::runTimers (never by themselves); requests answer what a test
# put in %Stubs::ANSWERS; HTTP GETs answer what a test put in %Stubs::HTTP.

use strict;
use warnings;

use FindBin ();

# Plugins::AudioTimeMachine::X is AudioTimeMachine/X.pm of this repository, as Lyrion maps a plugin's folder.
our $ROOT = "$FindBin::Bin/../AudioTimeMachine";
unshift @INC, sub {
	my (undef, $file) = @_;
	return unless $file =~ m{^Plugins/AudioTimeMachine/(.+)$};
	open(my $fh, '<', "$ROOT/$1") or return;
	$INC{$file} = "$ROOT/$1";
	return $fh;
};

our (@TIMERS, %ANSWERS, %HTTP, @ASKED, @FETCHED, %PREFS, @NOTIFIED, @LOG);
our $NOW;   # a fixed clock for Time::HiRes::time when set

sub reset { @TIMERS = (); %ANSWERS = (); %HTTP = (); @ASKED = (); @FETCHED = (); %PREFS = (); @NOTIFIED = (); @LOG = () }

# Every timer due (all of them, in time order), including those the timers themselves set, up to [max] runs.
sub runTimers {
	my $max = shift || 1000;
	my $n = 0;
	while (@TIMERS && $n++ < $max) {
		@TIMERS = sort { $a->{at} <=> $b->{at} } @TIMERS;
		my $t = shift @TIMERS;
		$t->{code}->($t->{obj}, @{ $t->{args} });
	}
	return $n;
}

# The first timer due (in time order) run, or 0 when there is none.
sub runOne { return 0 unless @TIMERS; @TIMERS = sort { $a->{at} <=> $b->{at} } @TIMERS; my $t = shift @TIMERS; $t->{code}->($t->{obj}, @{ $t->{args} }); 1 }

package Slim::Utils::Timers;
sub setTimer { my ($obj, $at, $code, @args) = @_; push @Stubs::TIMERS, { obj => $obj, at => $at, code => $code, args => \@args }; 1 }
sub killTimers { my ($obj, $code) = @_; @Stubs::TIMERS = grep { !(($_->{code} // 0) == $code && (defined $obj ? (defined $_->{obj} && $_->{obj} eq $obj) : !defined $_->{obj})) } @Stubs::TIMERS }
$INC{'Slim/Utils/Timers.pm'} = __FILE__;

package Slim::Utils::Log;
sub addLogCategory { bless {}, 'Slim::Utils::Log::Stub' }
sub logger { bless {}, 'Slim::Utils::Log::Stub' }
sub import { no strict 'refs'; *{ caller() . '::logger' } = \&logger }
package Slim::Utils::Log::Stub;
sub AUTOLOAD { my $s = shift; our $AUTOLOAD; (my $l = $AUTOLOAD) =~ s/.*:://; return if $l eq 'DESTROY'; push @Stubs::LOG, [ $l, @_ ]; 1 }
$INC{'Slim/Utils/Log.pm'} = __FILE__;

package Slim::Utils::Prefs;
sub preferences { my $ns = shift; bless { ns => $ns }, 'Slim::Utils::Prefs::Stub' }
sub dir { $ENV{ATM_TEST_PREFS} || '/tmp' }
sub import { no strict 'refs'; *{ caller() . '::preferences' } = \&preferences }
package Slim::Utils::Prefs::Stub;
sub get { my ($s, $k) = @_; $Stubs::PREFS{"$s->{ns}:$k"} }
sub set { my ($s, $k, $v) = @_; $Stubs::PREFS{"$s->{ns}:$k"} = $v }
sub init { my ($s, $h) = @_; $Stubs::PREFS{"$s->{ns}:$_"} //= $h->{$_} for keys %$h }
sub setChange {}
sub setValidate {}
sub client { $_[0] }
$INC{'Slim/Utils/Prefs.pm'} = __FILE__;

package Slim::Utils::Strings;
sub string { $_[0] }
sub cstring { $_[1] }
sub getString { $_[0] }
sub import { no strict 'refs'; *{ caller() . '::cstring' } = \&cstring; *{ caller() . '::string' } = \&string }
$INC{'Slim/Utils/Strings.pm'} = __FILE__;

package Slim::Utils::OSDetect;
our $PERSIST;
sub getOS { 'Slim::Utils::OSDetect' }
sub sqlHelperClass { 'Slim::Utils::OSDetect' }
sub dbFile { $PERSIST }
$INC{'Slim/Utils/OSDetect.pm'} = __FILE__;

package Slim::Schema;
our $DBH;
sub dbh { $DBH or die "no database\n" }
our %TRACKS;   # id -> { path, title, artist, album, coverid, secs, year, content_type }
sub find { my (undef, $what, $id) = @_; $what eq 'Track' && $TRACKS{$id} ? bless({ id => $id, %{ $TRACKS{$id} } }, 'Stubs::LibTrack') : undef }
$INC{'Slim/Schema.pm'} = __FILE__;

package Stubs::LibTrack;
sub id { $_[0]{id} }
sub url { "file://$_[0]{path}" }
sub path { $_[0]{path} }
sub title { $_[0]{title} }
sub artistName { $_[0]{artist} }
sub album { bless { title => $_[0]{album} }, 'Stubs::Album' }
sub coverid { $_[0]{coverid} }
sub secs { $_[0]{secs} }
sub year { $_[0]{year} }
sub tracknum { $_[0]{tracknum} }
sub disc { $_[0]{disc} }
package Stubs::Album;
sub title { $_[0]{title} }

package Slim::Music::Info;
sub contentType { my $t = shift; ref $t ? $t->{content_type} : undef }
$INC{'Slim/Music/Info.pm'} = __FILE__;

# A song as Lyrion's streaming controller has one (Slim::Player::Song): the playlist's track (_track) and its URL's
# handler (handler), and the track it plays (_currentTrack) and what plays it (_currentTrackHandler), when set.
package Stubs::Song;
sub new { my ($c, $url, $handler) = @_; bless { track => bless({ url => $url }, 'Stubs::UrlTrack'), handler => $handler }, $c }
sub _track { $_[0]{track} }
sub handler { $_[0]{handler} }
sub _currentTrack { my $s = shift; $s->{current} = shift if @_; $s->{current} }
sub _currentTrackHandler { my $s = shift; $s->{currentHandler} = shift if @_; $s->{currentHandler} }
sub currentTrack { $_[0]{current} || $_[0]{track} }
sub currentTrackHandler { $_[0]{currentHandler} || $_[0]{handler} }
package Stubs::UrlTrack;
sub url { $_[0]{url} }

# Lyrion's file handler: what plays a file (Slim::Player::Protocols::File).
package Slim::Player::Protocols::File;
sub isRemote { 0 }
sub canDirectStream { 0 }
sub canSeek { 0 }
$INC{'Slim/Player/Protocols/File.pm'} = __FILE__;

# A URL played as Lyrion plays it (Slim::Player::Song::getNextSong, then StreamingController::_Stream): a handler that
# can getNextTrack is asked for the track first, and only when it says yes is the song streamed, unless what plays it
# (currentTrackHandler) can overridePlayback: that is given the song, whatever it answers, and Lyrion streams nothing.
# 'refused: <why>', 'overridden' or 'streamed as <format>' (Song::open: the track's type, or formatOverride's).
package Stubs;
sub lyrionPlays {
	my ($handler, $client, $url) = @_;
	my $song = Stubs::Song->new($url, $handler);
	my ($ok, @err) = (0);
	if ($handler->can('getNextTrack')) { $handler->getNextTrack($song, sub { $ok = 1 }, sub { @err = @_ }) }
	else { $ok = 1 }
	return 'refused: ' . ($err[0] // 'no answer') unless $ok;
	my $plays = $song->currentTrackHandler;
	if ($plays->can('overridePlayback')) { $plays->overridePlayback($client, $song->currentTrack->url); return 'overridden' }
	my $format = $plays->can('formatOverride') ? $plays->formatOverride($song) : Slim::Music::Info::contentType($song->currentTrack);
	return 'streamed as ' . ($format // '?');
}

package Slim::Music::Import;
our $LAST_SCAN = 0;
sub lastScanTime { $LAST_SCAN }
$INC{'Slim/Music/Import.pm'} = __FILE__;

package main;
sub WEBUI { 1 }

# Lyrion's settings pages: new() remembered; the base handler stores every pref of prefs() from its pref_ value, as Lyrion's does.
package Slim::Web::Settings;
our @PAGES;
sub new { my $class = shift; push @PAGES, $class; bless {}, $class }
sub handler {
	my ($class, $client, $p) = @_;
	my ($prefs, @names) = $class->prefs;
	for (@names) { $prefs->set($_, $p->{"pref_$_"}) if $p->{saveSettings}; $p->{prefs}{"pref_$_"} = $prefs->get($_) }
	return 'BODY';
}
$INC{'Slim/Web/Settings.pm'} = __FILE__;
package Slim::Web::HTTP::CSRF;
sub protectName { $_[1] }
sub protectURI { $_[1] }

package Slim::Plugin::Base;
sub initPlugin {}
$INC{'Slim/Plugin/Base.pm'} = __FILE__;

# OPMLBased: what initPlugin was given, by class (its feed, its tag).
package Slim::Plugin::OPMLBased;
our @ISA = ('Slim::Plugin::Base');
our %INITED;
sub initPlugin { my ($class, %args) = @_; $INITED{$class} = \%args }
$INC{'Slim/Plugin/OPMLBased.pm'} = __FILE__;

# Material's Home extras, as its HomeExtraBase registers them: tag → { feed, extra }. Material's own Plugin package
# (registerHomeExtra, signalHomeExtraUpdate) is left to a test that wants Material there.
package Plugins::MaterialSkin::HomeExtraBase;
our @ISA = ('Slim::Plugin::OPMLBased');
our %EXTRAS;
sub initPlugin { my ($class, %args) = @_; my $extra = delete $args{extra}; $class->SUPER::initPlugin(%args); $EXTRAS{ $args{tag} } = { feed => $args{feed}, extra => $extra } }
$INC{'Plugins/MaterialSkin/HomeExtraBase.pm'} = __FILE__;

package Slim::Utils::PluginManager;
our %ENABLED;
sub isEnabled { $ENABLED{ $_[1] } ? 1 : 0 }
$INC{'Slim/Utils/PluginManager.pm'} = __FILE__;

package Slim::Player::Client;
our @CLIENTS;
sub clients { @CLIENTS }
sub getClient { my $id = shift; my ($c) = grep { $_->id eq ($id // '') } @CLIENTS; $c }
$INC{'Slim/Player/Client.pm'} = __FILE__;

package Stubs::Client;
sub new { my ($c, $id) = @_; bless { id => $id, executed => [] }, $c }
sub id { $_[0]{id} }
sub name { $_[0]{id} }
sub master { $_[0]{master} || $_[0] }
sub isPlaying { $_[0]{playing} ? 1 : 0 }
sub showBriefly { my ($s, $what, $opt) = @_; push @{ $s->{shown} }, $what; 1 }
sub string { $_[1] }
sub execute { my ($s, $w) = @_; push @{ $s->{executed} }, $w; 1 }
sub pluginData { my ($s, $k, $v) = @_; $s->{pd}{$k} = $v if @_ > 2; $s->{pd}{$k} }

package Slim::Control::Request;
our %DISPATCH;
# A request made in full (as the plugin makes its own playlist changes): executing it records its words and source, as
# Stubs::Client::execute records, in the client's {requests}.
sub new { my ($c, $id, $words) = @_; bless { results => {}, words => [@$words], client => Slim::Player::Client::getClient($id), params => {} }, $c }
sub source { my $s = shift; $s->{source} = shift if @_; $s->{source} }
sub execute { my $s = shift; push @{ $s->{client}{requests} }, { words => $s->{words}, source => $s->{source} } if $s->{client}; $s }
sub isStatusDispatchable { 1 }
# A CLI request for a dispatch the plugin added: [words], params from "name:value" words, answered into {results}.
sub cli {
	my ($client, @words) = @_;
	my %p = map { /^([^:]+):(.*)$/ ? ($1 => $2) : () } @words;
	my @plain = grep { !/^[^:]+:/ } @words;
	my ($key) = grep { my @k = split / /; @k <= @plain && !grep { $k[$_] !~ /^_/ && $k[$_] ne $plain[$_] } 0 .. $#k } sort { length $b <=> length $a } keys %DISPATCH;
	die "no dispatch for @words\n" unless $key;
	my @k = split / /, $key;
	for my $i (0 .. $#k) { $p{ $k[$i] } = $plain[$i] if $k[$i] =~ /^_/ }
	my $r = bless { results => {}, words => [@words], client => $client, params => \%p, status => 'new' }, 'Slim::Control::Request';
	$DISPATCH{$key}[3]->($r);
	return $r;
}
sub getParam { $_[0]{params}{ $_[1] } }
sub addResult { $_[0]{results}{ $_[1] } = $_[2] }
sub setStatusDone { $_[0]{status} = 'done' }
sub setStatusBadParams { $_[0]{status} = 'badparams' }
sub setStatusBadDispatch { $_[0]{status} = 'baddispatch' }
sub setStatusProcessing { $_[0]{status} = 'processing' }
sub isStatusDone { ($_[0]{status} // '') eq 'done' }
sub addDispatch { my ($words, $spec) = @_; $DISPATCH{ join ' ', @$words } = $spec }
our @SUBS;
sub subscribe { my ($cb, $filter) = @_; push @SUBS, [ $cb, $filter ] }
# A notification [words] delivered to each subscriber whose filter it matches (as Lyrion matches [[first], [second]]).
# A playlist command's third word is its _item, as Lyrion's playlist play <url> has it.
sub notify {
	my ($client, @words) = @_;
	my %p = ($words[0] // '') eq 'playlist' && @words > 2 ? (_item => $words[2]) : ();
	for my $s (@SUBS) {
		my ($cb, $f) = @$s;
		next if $f && grep { my $i = $_; ref $f->[$i] eq 'ARRAY' && !grep { $_ eq ($words[$i] // '') } @{ $f->[$i] } } 0 .. $#$f;
		$cb->(bless { results => {}, words => [@words], client => $client, params => {%p} }, 'Slim::Control::Request');
	}
}
sub client { $_[0]{client} }
sub getRequest { $_[0]{words}[ $_[1] ] }
sub isCommand { my ($r, $want) = @_; for my $i (0 .. $#$want) { return 0 unless grep { $_ eq ($r->{words}[$i] // '') } @{ $want->[$i] } } 1 }
sub unsubscribe {}
sub notifyFromArray { push @Stubs::NOTIFIED, $_[1] }
# [cb] answered from %Stubs::ANSWERS by the words' first two (or first one): a hash (results), or 'ERROR'.
sub executeRequest {
	my ($client, $words, $cb) = @_;
	push @Stubs::ASKED, [ ($client ? $client->id : undef), @$words ];
	my $k2 = join ' ', grep { defined } @$words[0, 1];
	my $a = exists $Stubs::ANSWERS{$k2} ? $Stubs::ANSWERS{$k2} : $Stubs::ANSWERS{ $words->[0] };
	$a = $a->($client, $words) if ref $a eq 'CODE';
	my $req = bless { results => (ref $a eq 'HASH' ? $a : {}), error => (!defined $a || (!ref $a && $a eq 'ERROR')) ? 1 : 0 }, 'Slim::Control::Request';
	$cb->($req) if $cb && !$req->{error};
	return $req;
}
sub isStatusError { $_[0]{error} }
sub getResults { $_[0]{results} }
sub getResult { $_[0]{results}{ $_[1] } }
$INC{'Slim/Control/Request.pm'} = __FILE__;

package Slim::Player::Playlist;
sub count { scalar @{ $_[0]{playlist} || [] } }
sub song { my ($c, $i) = @_; my $id = ($c->{playlist} || [])->[ $i // $c->{index} // 0 ]; defined $id ? bless({ id => $id }, 'Stubs::Track') : undef }
$INC{'Slim/Player/Playlist.pm'} = __FILE__;
package Slim::Player::Source;
sub playingSongIndex { $_[0]{index} // 0 }
sub streamingSongIndex { $_[0]{index} // 0 }
$INC{'Slim/Player/Source.pm'} = __FILE__;
package Stubs::Track;   # a playlist entry: a library id, or a URL (a remote track, with Lyrion's negative id)
sub id { $_[0]{id} =~ /^\d+$/ ? $_[0]{id} : -1 }
sub url { $_[0]{id} =~ /^\d+$/ ? "file:///music/$_[0]{id}.flac" : $_[0]{id} }
package Slim::Utils::Misc;
our %BIN;
sub findbin { $BIN{ $_[0] } }
sub fileURLFromPath { my $p = shift; $p =~ s{ }{%20}g; "file://$p" }
$INC{'Slim/Utils/Misc.pm'} = __FILE__;

package Slim::Player::ProtocolHandlers;
our %HANDLERS;
sub registerHandler { my (undef, $scheme, $class) = @_; $HANDLERS{$scheme} = $class }
$INC{'Slim/Player/ProtocolHandlers.pm'} = __FILE__;

# Lyrion's favourites, one list for all players: [ { url, title, type, icon } ].
package Slim::Utils::Favorites;
our (@FAVS, $ENABLED);
$ENABLED = 1;
sub enabled { $ENABLED }
sub new { bless {}, 'Slim::Utils::Favorites' }
sub hasUrl { my (undef, $url) = @_; (grep { $_->{url} eq $url } @FAVS) ? 1 : 0 }
sub add { my (undef, $url, $title, $type, $parser, $hotkey, $icon) = @_; push @FAVS, { url => $url, title => $title, type => $type, icon => $icon } unless hasUrl(undef, $url); 1 }
sub deleteUrl { my (undef, $url) = @_; @FAVS = grep { $_->{url} ne $url } @FAVS }
$INC{'Slim/Utils/Favorites.pm'} = __FILE__;

# Jive's menus: the items registered, by id; how often all players were told.
package Slim::Control::Jive;
our (%MENUS, $REFRESHED);
sub registerPluginMenu { my ($items) = @_; $MENUS{ $_->{id} } = $_ for @$items }
sub refreshPluginMenus { $REFRESHED++ }
sub deleteMenuItem { delete $MENUS{ $_[0] } }
$INC{'Slim/Control/Jive.pm'} = __FILE__;

package Slim::Networking::SimpleAsyncHTTP;
sub new { my ($c, $ok, $err, $opt) = @_; bless { ok => $ok, err => $err }, $c }
sub get {
	my ($s, $url) = @_;
	push @Stubs::FETCHED, $url;
	my ($k) = grep { index($url, $_) == 0 } sort { length $b <=> length $a } keys %Stubs::HTTP;
	my $a = defined $k ? $Stubs::HTTP{$k} : undef;
	$a = $a->($url) if ref $a eq 'CODE';
	return $s->{err}->($s, 'HTTP 404') unless defined $a;
	$s->{content} = $a;
	$s->{ok}->($s);
}
sub content { $_[0]{content} }
sub code { 200 }
sub headers { bless {}, 'Stubs::Headers' }
package Stubs::Headers;
sub content_type { 'application/json' }
$INC{'Slim/Networking/SimpleAsyncHTTP.pm'} = __FILE__;

1;

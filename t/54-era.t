use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use File::Temp qw(tempdir);
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::Player;
use Plugins::AudioTimeMachine::PlayerState;
use Plugins::AudioTimeMachine::ProtocolHandler;
use Plugins::AudioTimeMachine::EraHandler;

my $H = 'Plugins::AudioTimeMachine::ProtocolHandler';
my $dir = tempdir(CLEANUP => 1);
$Stubs::PREFS{'server:cachedir'} = $dir;
Plugins::AudioTimeMachine::Jobs::init();

# The era sound's rules, read as Lyrion reads custom-convert.conf (TranscodingHelper::loadConversionTables).
my (%command, %caps);
open(my $fh, '<', "$FindBin::Bin/../AudioTimeMachine/custom-convert.conf") or die;
while (my $line = <$fh>) {
	next if $line =~ /^\s*#/ || $line =~ /^\s*$/;
	$line =~ s/#.*$//; $line =~ s/^\s*//; $line =~ s/\s*$//;
	next unless $line =~ /^(\S+)\s+(\S+)\s+(\S+)\s+(\S+)$/;
	my $profile = "$1-$2-$3-" . lc $4;
	$line = <$fh>;
	if ($line =~ /^\s+#\s+(\S.*)/) { $caps{$profile} = $1; $line = <$fh> }
	($command{$profile} = $line) =~ s/^\s+|\s+$//g;
}
close $fh;
is_deeply([ sort keys %command ], [ map { my $f = $_; map { "$f-$_-*-*" } qw(flc pcm) } qw(tmam tmfm tmvy) ], 'a rule to FLAC and to WAV for each era sound');
is_deeply([ grep { $caps{$_} ne 'FT:{START=trim %s}' } keys %command ], [], 'each reads the named file, from the time asked (a seek: SoX\'s trim)');
is_deeply([ grep { $command{$_} !~ /^\[sox\] -q \$FILE\$ -t (?:flac -C 0|wav -b 16) - \$START\$ / } keys %command ], [], 'each through Lyrion\'s SoX, from the file to standard output, trimmed first');
is_deeply([ sort values %Plugins::AudioTimeMachine::ProtocolHandler::DSP ], [qw(tmam tmfm tmvy)], 'the formats the handler gives are those the rules take');

SKIP: {
	chomp(my $sox = `command -v sox 2>/dev/null` // '');
	skip 'SoX is not installed', 1 unless $sox;
	my @bad;
	for my $p (sort keys %command) {
		for my $start ('', 'trim 0.01') {   # as Lyrion fills START in: nothing, or a seek's (a.flac is 0.05 s)
			(my $cmd = $command{$p}) =~ s/^\[sox\]/$sox/;
			$cmd =~ s/\$FILE\$/"$FindBin::Bin\/data\/a.flac"/;
			$cmd =~ s/\$START\$/$start/;
			my $out = `$cmd 2>&1 > "$dir/out" ; echo \$?`;
			chomp $out;
			my $info = `$sox --i "$dir/out" 2>/dev/null`;
			my ($secs) = $info =~ /Duration\s*:\s*\d+:\d+:([\d.]+)/;
			push @bad, "$p ($start): $out" unless $out =~ /(?:^|\n)0$/ && $info =~ /Channels\s*:\s*2/ && $info =~ /Sample Rate\s*:\s*44100/
				&& defined $secs && abs($secs - ($start ? 0.04 : 0.05)) < 0.002;
		}
	}
	is_deeply(\@bad, [], 'each command runs, to stereo at 44.1 kHz, even from a file at a low rate, and from where a seek asks');
}

# A track's era-sound URL.
my $url = $H->can('trackUrl')->(42, 'am_1960s');
is($url, 'timemachine://track/42?dsp=am_1960s', 'a track\'s URL');
is_deeply([ $H->can('trackOf')->($url) ], [42, 'am_1960s'], '...read back');
is_deeply([ $H->can('trackOf')->('timemachine://track/42?dsp=loud') ], [], 'never a sound that isn\'t one');
my $c = Stubs::Client->new('aa:aa');
@Slim::Player::Client::CLIENTS = ($c);
ok(!$H->overridePlayback($c, $url), 'a track starts no mode');

%Slim::Schema::TRACKS = (42 => { path => "$FindBin::Bin/data/a.flac", title => 'Song A', artist => 'Alpha', album => 'One', coverid => 'abc', secs => 200, year => 1973, content_type => 'flc' },
	43 => { path => "$dir/gone.flac", content_type => 'flc' }, 44 => { path => "$FindBin::Bin/data/d.m4a", content_type => 'alc' });
my ($ok, $err) = (0);
my $song = Stubs::Song->new($url, $H);
$H->getNextTrack($song, sub { $ok++ }, sub { $err = [@_] });
is_deeply([ $ok, $song->currentTrack->path ], [1, "$FindBin::Bin/data/a.flac"], 'Lyrion is given the track\'s file');
is(Stubs::lyrionPlays($H, $c, $url), 'streamed as tmam', '...and streams it, through the era sound (not given to the shortcuts\' handler, which plays nothing)');
my $E = $song->currentTrackHandler;
is($E, 'Plugins::AudioTimeMachine::EraHandler', '...by the era sound\'s handler');
ok($E->isa('Slim::Player::Protocols::File') && !$E->isRemote, '...Lyrion\'s own file handler, but for the format');
ok($E->canSeek($c, $song) && $E->canTranscodeSeek, 'a seek in it: SoX starts where asked');
is(Stubs::lyrionPlays($H, $c, $H->can('trackUrl')->(42, 'vinyl')), 'streamed as tmvy', 'each era sound in its own format');
$song = Stubs::Song->new($H->can('trackUrl')->(43, 'fm_1980s'), $H);
$H->getNextTrack($song, sub { $ok++ }, sub { $err = [@_] });
is($err->[0], 'PROBLEM_OPENING', 'a file that is gone: Lyrion is told it can\'t be opened');
$song = Stubs::Song->new($H->can('trackUrl')->(44, 'vinyl'), $H);
$H->getNextTrack($song, sub {}, sub {});
is($song->currentTrackHandler, 'Slim::Player::Protocols::File', 'a file SoX can\'t read: Lyrion\'s file handler...');
is(Stubs::lyrionPlays($H, $c, $H->can('trackUrl')->(44, 'vinyl')), 'streamed as alc', '...plays it as it is');
my $m = $H->getMetadataFor($c, $url);
is_deeply([ @$m{qw(title artist album duration year cover type)} ], ['Song A', 'Alpha', 'One', 200, 1973, '/music/abc/cover.png', 'Era sound: 1960s AM Radio'], 'Now Playing shows the track');

# Queued in the era sound chosen.
no warnings 'redefine';
my @asked;
*Plugins::AudioTimeMachine::HelperManager::resolve = sub { push @asked, { id => $_[0], job => $_[1], cb => $_[2] }; 1 };
use warnings 'redefine';
my $answer = sub { my $q = $asked[-1]; $q->{cb}->({ status => 'ok', client_id => $q->{id}, epoch_id => $q->{job}{epoch_id}, items => [ map { { type => 'track', track_id => $_ } } @_ ] }) };
my $words = sub { my @r = map { join ' ', @{ $_->{words} } } @{ $c->{requests} || [] }; $c->{requests} = []; \@r };
$Stubs::PREFS{'plugin.audiotimemachine:dsp'} = 'fm_1980s';
Plugins::AudioTimeMachine::Player::start($c, 'on_this_day', {});
$answer->(42, 43);
is_deeply($words->(), ['playlist play timemachine://track/42?dsp=fm_1980s', 'playlist add timemachine://track/43?dsp=fm_1980s'], 'each track through the era sound');
$Stubs::PREFS{'plugin.audiotimemachine:dsp'} = 'stations';
Plugins::AudioTimeMachine::Player::start($c, 'station', { station => 'pirate_60s' });
$answer->(42);
is_deeply($words->(), ['playlist play timemachine://track/42?dsp=am_1960s'], 'era stations only: a station in its own sound');
Plugins::AudioTimeMachine::Player::start($c, 'on_this_day', {});
$answer->(42, 43);
is_deeply($words->(), ['playlistcontrol cmd:load track_id:42,43'], '...and anything else as it is');
ok(!exists $Plugins::AudioTimeMachine::Pick::STATIONS{''}, '...without a blank station added to the list');
$Stubs::PREFS{'plugin.audiotimemachine:dsp'} = 'none';
Plugins::AudioTimeMachine::Player::start($c, 'station', { station => 'pirate_60s' });
$answer->(42);
is_deeply($words->(), ['playlistcontrol cmd:load track_id:42'], 'off: never');
done_testing;

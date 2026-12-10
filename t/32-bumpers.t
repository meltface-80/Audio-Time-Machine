use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use File::Temp qw(tempdir);
use Plugins::AudioTimeMachine::Bumpers;

my $B = 'Plugins::AudioTimeMachine::Bumpers';
is($B->can('dateText')->('1973-12-10'), 'December 10, 1973', 'a whole date');
is($B->can('dateText')->('1965-03-00'), 'March 1965', 'a month');
is($B->can('dateText')->('1973'), '1973', 'a year');

# A stand-in speech program that answers as espeak does: the words and options it was given written to the -w file.
my $dir = tempdir(CLEANUP => 1);
my $fake = "$dir/fake-espeak";
open(my $fh, '>', $fake) or die;
print $fh "#!$^X\n", <<'P';
my %o; while (@ARGV > 1) { my $k = shift; $o{$k} = shift }
open(my $c, '>>', "$0.calls"); print $c "@{[ join ' ', map { \"$_ $o{$_}\" } sort keys %o ]} | $ARGV[0]\n"; close $c;
if ($ARGV[0] eq 'fail') { open(my $w, '>', $o{'-w'}); print $w 'RI'; close $w; exit 3 }   # half a file, then an error
open(my $w, '>', $o{'-w'}) or exit 1; print $w "RIFF $ARGV[0]"; close $w;
P
close $fh;
chmod 0755, $fake;
my $calls = sub { open(my $c, '<', "$fake.calls") or return (); my @l = <$c>; chomp @l; @l };

my $tts = { engine => 'espeak-ng', path => $fake };
my $wav = $B->can('say')->('December 10, 1973', $tts, "$dir/tts");
ok($wav && -s $wav, 'a bumper spoken');
like(($calls->())[0], qr/^-s 150 -v en-gb -w \S+ \| December 10, 1973$/, 'in English at an even pace');
is($B->can('say')->('December 10, 1973', $tts, "$dir/tts"), $wav, 'the same words kept, not spoken again');
is(scalar $calls->(), 1, '...the speech program not run again');
isnt($B->can('say')->('December 10, 1973', { %$tts, voice => 'en-us' }, "$dir/tts"), $wav, 'another voice, another bumper');
is($B->can('say')->('fail', $tts, "$dir/tts"), undef, 'a failing speech program: no bumper');
opendir(my $d, "$dir/tts"); my @left = grep { !/^\./ && !/^[0-9a-f]{32}\.(?:wav|flac)$/ } readdir $d;
is_deeply(\@left, [], 'nothing half-made left behind');
is($B->can('say')->('Hello', { engine => 'espeak-ng', path => "$dir/none" }, "$dir/tts"), undef, 'no speech program: no bumper');
is($B->can('say')->('Hello', { engine => 'piper', path => $fake }, "$dir/tts"), undef, 'piper without a voice model: no bumper');

SKIP: {
	chomp(my $sox = `command -v sox 2>/dev/null` // '');
	skip 'SoX is not installed', 4 unless $sox;
	my $tone = "$dir/tone";
	open($fh, '>', $tone) or die;
	print $fh "#!/bin/sh\nwhile [ \$# -gt 1 ]; do [ \"\$1\" = -w ] && out=\$2; shift; done\nexec $sox -q -n -r 22050 -c 1 \"\$out\" synth 0.5 sine 440\n";
	close $fh;
	chmod 0755, $tone;
	my $w = $B->can('say')->('March 1965', { engine => 'espeak-ng', path => $tone, sox => $sox }, "$dir/tts");
	like($w // '', qr/\.flac$/, 'evened out by SoX, as FLAC');
	my $info = `$sox --i "$w" 2>/dev/null`;
	like($info, qr/Channels\s*:\s*2.*Sample Rate\s*:\s*44100/s, 'at the rate and channels music plays at');
	my $tags = eval { require Audio::Scan; Audio::Scan->scan_tags($w)->{tags} } || {};
	is_deeply([ @$tags{qw(TITLE ARTIST)} ], ['March 1965', 'Audio Time-Machine'], 'titled with its words, as Lyrion will list it');
	is($B->can('say')->('March 1965', { engine => 'espeak-ng', path => $tone, sox => $sox }, "$dir/tts"), $w, '...and kept');
}
done_testing;

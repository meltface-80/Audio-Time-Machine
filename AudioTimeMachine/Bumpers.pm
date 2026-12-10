package Plugins::AudioTimeMachine::Bumpers;

# SPOKEN BUMPERS BETWEEN YEARS ("December 10, 1973...", spec v2 §1.1). Runs only in the helper programs, off Lyrion's
# thread. A bumper is spoken by a text-to-speech program on the server, if one is there (espeak-ng or espeak, or piper
# with a voice model), and kept in the cache folder so the same words are made once. With SoX (Lyrion has its own) its
# loudness is evened out and it is written as FLAC tagged with its words, so Lyrion lists it by them; without, it stays
# the speech program's WAV. With no speech program, a bumper is only its words, which the plugin shows on screen.
#   say($text, $tts, $dir)   the path of a FLAC or WAV of [text], or undef (no speech program, or it failed)
#                            [tts] is { engine => 'espeak-ng'|'espeak'|'piper', path, voice, model, sox }
#   dateText($ymd)           "December 10, 1973" (a year alone: "1973"; a month: "March 1965")
#   insert($items, $job, $groupOf, $textOf)   [items] with { type => 'interstitial', text } put before an item whose
#                            group differs from the one before, never closer than interstitial_freq tracks apart (the
#                            first item always has one); interstitial_freq 0 puts none

use strict;
use warnings;
use Digest::MD5 ();
use File::Spec::Functions qw(catfile);

my @MONTHS = qw(January February March April May June July August September October November December);

sub dateText {
	my $ymd = shift // return '';
	my ($y, $m, $d) = split /-/, $ymd;
	return "$y" unless $m && $m > 0;
	return "$MONTHS[$m - 1] $y" unless $d && $d > 0;
	return sprintf('%s %d, %s', $MONTHS[$m - 1], $d, $y);
}

sub insert {
	my ($items, $job, $groupOf, $textOf) = @_;
	my $freq = $job->{interstitial_freq} // 0;
	return $items unless $freq > 0 && @$items;
	my (@out, $last, $since);
	for my $it (@$items) {
		my $g = $groupOf->($it);
		if (!defined $last || ($g ne $last && $since >= $freq)) {
			push @out, { type => 'interstitial', text => $textOf->($it) };
			$since = 0;
		}
		$last = $g;
		$since++;
		push @out, $it;
	}
	return \@out;
}

# A program run to its end, its output thrown away (the helper's own STDOUT carries its answer), [in] as its input.
sub _run {
	my ($in, @cmd) = @_;
	require File::Spec;
	open(my $oldOut, '>&', \*STDOUT) or return 0;
	open(my $oldErr, '>&', \*STDERR) or return 0;
	open(my $oldIn, '<&', \*STDIN) or return 0;
	open(STDOUT, '>', File::Spec->devnull);
	open(STDERR, '>', File::Spec->devnull);
	open(STDIN, '<', defined $in ? $in : File::Spec->devnull);
	my $rc = system { $cmd[0] } @cmd;
	open(STDOUT, '>&', $oldOut); open(STDERR, '>&', $oldErr); open(STDIN, '<&', $oldIn);
	return $rc == 0;
}

sub say {
	my ($text, $tts, $dir) = @_;
	return undef unless defined $text && length $text && $tts && $tts->{path} && -x $tts->{path};
	mkdir $dir unless -d $dir;
	my $key = Digest::MD5::md5_hex(join "\t", $tts->{engine} // '', $tts->{voice} // '', $tts->{model} // '', $text);
	for my $ext ('flac', 'wav') { my $f = catfile($dir, "$key.$ext"); return $f if -s $f }
	my $raw = catfile($dir, "$key.raw.$$.wav");
	my $ok;
	if (($tts->{engine} // '') eq 'piper') {
		my $words = catfile($dir, "$key.$$.txt");
		if ($tts->{model} && open(my $fh, '>:utf8', $words)) { print $fh $text; close $fh;
			$ok = _run($words, $tts->{path}, '--model', $tts->{model}, '--output_file', $raw) }
		unlink $words;
	}
	else {
		$ok = _run(undef, $tts->{path}, '-v', $tts->{voice} || 'en-gb', '-s', 150, '-w', $raw, $text);
	}
	unless ($ok && -s $raw) { unlink $raw; return undef }
	# even loudness, the rate and channels music plays at, a breath either side; its words as its title
	my $ext = 'wav';
	if ($tts->{sox} && -x $tts->{sox}) {
		my $tmp = catfile($dir, "$key.$$.flac");
		my $title = "TITLE=$text";
		utf8::encode($title) if utf8::is_utf8($title);
		if (_run(undef, $tts->{sox}, $raw, '-r', 44100, '-c', 2, '-b', 16, '--comment', '', '--add-comment', $title,
				'--add-comment', 'ARTIST=Audio Time-Machine', $tmp, 'norm', -3, 'pad', 0.3, 0.6) && -s $tmp) { unlink $raw; $raw = $tmp; $ext = 'flac' }
		else { unlink $tmp }
	}
	my $out = catfile($dir, "$key.$ext");
	rename $raw, $out or return undef;
	return $out;
}

1;

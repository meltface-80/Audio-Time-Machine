package Plugins::AudioTimeMachine::Normalizer;

# TEXT AS THE INDEX AND THE CHARTS COMPARE IT (spec §4.2). The indexer keys every track of the library with these, and
# the resolver keys every chart entry with the same, so "The Beatles – Hey Jude (2015 Remaster)" and "Beatles - Hey
# Jude" meet. Pure Perl: Unicode::Normalize is core; nothing here touches Lyrion.
#   title($s)            (UTF-8 bytes) lowercase, accents folded, edition tags "(Remastered 2009)" and "feat. X" dropped, & and +
#                        as "and", punctuation gone, spaces collapsed
#   artist($s)           title() and a leading "the ", "a " or "an " dropped
#   levenshtein($a, $b)  edits between two strings
#   similarity($a, $b)   1 - edits / longer length (1 = the same, 0 = nothing alike)

use strict;
use warnings;
use Unicode::Normalize ();

my $EDITION = qr/remaster(?:ed)?|mono|stereo|single version|radio edit|live|deluxe|anniversary|\d{4}/i;

sub _fold {
	my $s = shift;
	return '' unless defined $s;
	utf8::decode($s) unless utf8::is_utf8($s);
	$s = Unicode::Normalize::NFD($s);
	$s =~ s/\pM//g;
	my %FOLD = ("\x{00DF}" => 'ss', "\x{00E6}" => 'ae', "\x{00C6}" => 'ae', "\x{0153}" => 'oe', "\x{0152}" => 'oe',
		"\x{00F8}" => 'o', "\x{00D8}" => 'o', "\x{0142}" => 'l', "\x{0141}" => 'l', "\x{0111}" => 'd', "\x{0110}" => 'd');
	$s =~ s/([\x{00DF}\x{00E6}\x{00C6}\x{0153}\x{0152}\x{00F8}\x{00D8}\x{0142}\x{0141}\x{0111}\x{0110}])/$FOLD{$1}/g;
	return lc $s;
}

my %ROMAN = (i => 1, ii => 2, iii => 3, iv => 4, v => 5, vi => 6, vii => 7, viii => 8, ix => 9, x => 10);

sub title {
	my $s = _fold(shift);
	$s =~ s/[\x{2018}\x{2019}\x{201B}`]/'/g;
	$s =~ s/[\x{2010}-\x{2015}]/-/g;
	$s =~ s/\s*[\(\[](?:[^\)\]]*?\b(?:$EDITION)\b)[^\)\]]*[\)\]]//g;   # "(Remastered 2009)", "[Live]", "(1997 Mix)"
	$s =~ s/\s+-\s+(?:[^-]*\b(?:$EDITION)\b[^-]*)$//;                   # "Song - 2011 Remaster"
	$s =~ s/\s*[\(\[]?\s*\b(?:feat\.?|ft\.?|featuring)\s+.*$//;        # "feat. X", "(featuring X)"
	$s =~ s/\s*[\(\[]\s*with\s+.*$//;                                    # "(with X)", never "Dancing with Myself"
	$s =~ s/\s*(?:&|\+)\s*/ and /g;
	$s =~ s/'//g;
	$s =~ s/[^\p{L}\p{N}]+/ /g;
	$s =~ s/^\s+|\s+$//g;
	$s =~ s/\s+/ /g;
	$s =~ s/\b(?:part|pt) (viii|vii|vi|iv|ix|iii|ii|i|v|x|\d+)\b/'part ' . ($ROMAN{$1} || $1)/ge;   # "Pt. II" is "part 2"
	utf8::encode($s);   # bytes, as the index stores them and the charts look them up
	return $s;
}

sub artist {
	my $s = title(shift);   # UTF-8 bytes
	$s =~ s/^(?:the|a|an) //;
	return $s;
}

sub levenshtein {
	my ($s, $t) = @_;
	$s //= ''; $t //= '';
	my ($m, $n) = (length $s, length $t);
	return $n unless $m;
	return $m unless $n;
	my @prev = (0 .. $n);
	for my $i (1 .. $m) {
		my @cur = ($i);
		my $c = substr($s, $i - 1, 1);
		for my $j (1 .. $n) {
			my $cost = $c eq substr($t, $j - 1, 1) ? 0 : 1;
			my $v = $prev[$j] + 1;
			$v = $cur[$j - 1] + 1 if $cur[$j - 1] + 1 < $v;
			$v = $prev[$j - 1] + $cost if $prev[$j - 1] + $cost < $v;
			push @cur, $v;
		}
		@prev = @cur;
	}
	return $prev[$n];
}

sub similarity {
	my ($s, $t) = @_;
	$s //= ''; $t //= '';
	my $len = length $s > length $t ? length $s : length $t;
	return 1 unless $len;
	return 1 - levenshtein($s, $t) / $len;
}

1;

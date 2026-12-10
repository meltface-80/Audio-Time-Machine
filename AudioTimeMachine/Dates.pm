package Plugins::AudioTimeMachine::Dates;

# DATES AS THE PLUGIN READS AND MOVES THEM. Lyrion keeps only a year for each track; the files' own tags often hold the
# whole date, in several spellings and under several names (spec v2 §2, tier 1). Pure Perl, no Lyrion.
#   parse($s)               (year, month, day) from "1973-12-10", "1973-12-10T00:00", "1973/12/10", "19731210",
#                           "10.12.1973", "1973-12", "1973"; month and day undef where the text has none or is no date
#   fromTags(\%tags)        { year, month, day, from } for a file's tags as Audio::Scan reads them: the original
#                           release first (ORIGINALDATE, TDOR, ...), then the release (DATE, TDRC, ©day, ...); a release
#                           date fills in the original's month and day only when both name the same year
#   valid($y, $m, $d)       1 when it is a day of the calendar
#   addDays($ymd, $n)       "YYYY-MM-DD" moved by n days (n may be negative)
#   addMonths($ymd, $n)     moved by n months, the day kept where the month has it (else its last day)
#   today()                 the server's local "YYYY-MM-DD"

use strict;
use warnings;
use Time::Local ();

my @ORIGINAL = qw(ORIGINALDATE ORIGINAL_DATE ORIGINALRELEASEDATE ORIGINAL_RELEASE_DATE TDOR ORIGINALYEAR ORIGYEAR TORY);
my @RELEASE  = qw(DATE TDRC TDRL RELEASEDATE RELEASE_DATE DAY YEAR TYER);

sub _leap { my $y = shift; ($y % 4 == 0 && $y % 100 != 0) || $y % 400 == 0 }
sub daysIn { my ($y, $m) = @_; return (31, _leap($y) ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)[$m - 1] }

sub valid {
	my ($y, $m, $d) = @_;
	return 0 unless defined $y && $y =~ /^\d{4}$/ && $y >= 1000;
	return 1 unless defined $m;
	return 0 unless $m =~ /^\d+$/ && $m >= 1 && $m <= 12;
	return 1 unless defined $d;
	return $d =~ /^\d+$/ && $d >= 1 && $d <= daysIn($y, $m) ? 1 : 0;
}

sub parse {
	my $s = shift;
	return () unless defined $s;
	$s = $s->[0] if ref $s eq 'ARRAY';
	return () unless defined $s && !ref $s;
	$s =~ s/^\s+|\s+$//g;
	my ($y, $m, $d);
	if    ($s =~ /^(\d{4})[-\/.](\d{1,2})[-\/.](\d{1,2})(?:$|[T\s])/) { ($y, $m, $d) = ($1, $2, $3) }
	elsif ($s =~ /^(\d{4})(\d{2})(\d{2})$/)                          { ($y, $m, $d) = ($1, $2, $3) }
	elsif ($s =~ /^(\d{1,2})[.\/](\d{1,2})[.\/](\d{4})$/)            { ($y, $m, $d) = ($3, $2, $1) }   # 10.12.1973: day first
	elsif ($s =~ /^(\d{4})[-\/.](\d{1,2})$/)                         { ($y, $m) = ($1, $2) }
	elsif ($s =~ /^(\d{4})(?:$|\D)/)                                 { ($y) = ($1) }
	else { return () }
	return () unless valid($y);
	($m, $d) = (undef, undef) unless defined $m && valid($y, $m);
	$d = undef unless defined $d && valid($y, $m, $d);
	return ($y + 0, defined $m ? $m + 0 : undef, defined $d ? $d + 0 : undef);
}

sub _first {
	my ($tags, $names) = @_;
	my %uc = map { (uc($_) => $tags->{$_}) } keys %$tags;
	for my $n (@$names) {
		my @p = parse($uc{$n});
		return { year => $p[0], month => $p[1], day => $p[2], from => $n } if @p;
	}
	return undef;
}

sub fromTags {
	my $tags = shift;
	return undef unless ref $tags eq 'HASH';
	my $orig = _first($tags, \@ORIGINAL);
	my $rel  = _first($tags, \@RELEASE);
	return $rel unless $orig;
	return $orig if defined $orig->{day} || !$rel || $rel->{year} != $orig->{year};
	return $orig if defined $orig->{month} && (!defined $rel->{month} || $rel->{month} != $orig->{month});
	return defined $rel->{month} ? { %$rel, from => "$orig->{from}+$rel->{from}" } : $orig;
}

sub _epoch { my ($y, $m, $d) = split /-/, shift; Time::Local::timegm(0, 0, 12, $d, $m - 1, $y) }
sub _ymd { my @t = gmtime(shift); sprintf('%04d-%02d-%02d', $t[5] + 1900, $t[4] + 1, $t[3]) }

sub addDays { my ($ymd, $n) = @_; _ymd(_epoch($ymd) + 86400 * $n) }

sub addMonths {
	my ($ymd, $n) = @_;
	my ($y, $m, $d) = split /-/, $ymd;
	my $i = $y * 12 + ($m - 1) + $n;
	($y, $m) = (int($i / 12), $i % 12 + 1);
	$d = daysIn($y, $m) if $d > daysIn($y, $m);
	return sprintf('%04d-%02d-%02d', $y, $m, $d);
}

sub today { my @t = localtime(); sprintf('%04d-%02d-%02d', $t[5] + 1900, $t[4] + 1, $t[3]) }

1;

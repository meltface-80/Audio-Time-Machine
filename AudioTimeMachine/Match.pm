package Plugins::AudioTimeMachine::Match;

# A CHART ENTRY FOUND IN THE LIBRARY (spec §4.4, two-pass matching). find runs only in tm_resolver.pl.
#   find($dbh, $artist, $title, $year, $filterSql, @bind)   the library's best track for it: { track_id, ... } or undef
#   same($artist, $title, $theirArtist, $theirTitle)       whether another's song is the chart's, by the same passes
#                                                          (Services.pm: a streaming service's search results)
# Pass 1: the same normalized artist and title. Pass 2: the same title by an artist that is part of the chart's credit
# ("Paul McCartney and Michael Jackson" holds "Paul McCartney") or 0.86 alike, or a 0.86-alike title by the same artist
# with the same numbers in it.
# Of several, the one released nearest the chart's year, then lossless, then the highest bitrate. [filterSql] (with its
# values) leaves out excluded genres and avoided tracks, as Pick.pm makes it.

use strict;
use warnings;
use Plugins::AudioTimeMachine::Normalizer;

use constant ALIKE => 0.86;

my $COLS = 't.track_id, t.album_id, t.release_year, t.release_month, t.release_day, t.secs, t.lossless, t.bitrate, t.norm_artist, t.norm_title';

sub _rows {
	my ($dbh, $sql, @bind) = @_;
	return [ map { { track_id => $_->[0], album_id => $_->[1], year => $_->[2], month => $_->[3], day => $_->[4], secs => $_->[5],
		lossless => $_->[6], bitrate => $_->[7], norm_artist => $_->[8], norm_title => $_->[9] } } @{ $dbh->selectall_arrayref($sql, undef, @bind) } ];
}

sub _within {
	my ($part, $whole) = @_;
	return 0 unless length($part) >= 3;
	return index(" $whole ", " $part ") >= 0 ? 1 : 0;
}

sub _best {
	my ($year, @c) = @_;
	return undef unless @c;
	my ($best) = sort {
		abs(($a->{year} || 9999) - ($year || 0)) <=> abs(($b->{year} || 9999) - ($year || 0))
		|| ($b->{lossless} || 0) <=> ($a->{lossless} || 0)
		|| ($b->{bitrate} || 0) <=> ($a->{bitrate} || 0)
		|| $a->{track_id} <=> $b->{track_id}
	} @c;
	return $best;
}

# Alike titles with different numbers are different songs: "Part 1" is not "Part 2", "1999" is not "2000".
sub _alike {
	my ($x, $y) = @_;
	return 0 unless join(' ', $x =~ /\d+/g) eq join(' ', $y =~ /\d+/g);
	return Plugins::AudioTimeMachine::Normalizer::similarity($x, $y) >= ALIKE;
}

sub same {
	my ($artist, $title, $a2, $t2) = @_;
	my ($na, $nt) = (Plugins::AudioTimeMachine::Normalizer::artist($artist), Plugins::AudioTimeMachine::Normalizer::title($title));
	my ($ca, $ct) = (Plugins::AudioTimeMachine::Normalizer::artist($a2), Plugins::AudioTimeMachine::Normalizer::title($t2));
	return 0 unless length $nt && length $ct;
	return 1 if $ct eq $nt && ($ca eq $na || _within($ca, $na) || _within($na, $ca)
		|| Plugins::AudioTimeMachine::Normalizer::similarity($ca, $na) >= ALIKE);
	return length $na && $ca eq $na && _alike($ct, $nt) ? 1 : 0;
}

sub find {
	my ($dbh, $artist, $title, $year, $filter, @bind) = @_;
	$filter //= '';
	my $na = Plugins::AudioTimeMachine::Normalizer::artist($artist);
	my $nt = Plugins::AudioTimeMachine::Normalizer::title($title);
	return undef unless length $nt;
	my $exact = _rows($dbh, "SELECT $COLS FROM indexed_tracks t WHERE t.norm_artist = ? AND t.norm_title = ?$filter", $na, $nt, @bind);
	return _best($year, @$exact) if @$exact;
	my $sameTitle = _rows($dbh, "SELECT $COLS FROM indexed_tracks t WHERE t.norm_title = ?$filter", $nt, @bind);
	my @c = grep { _within($_->{norm_artist}, $na) || _within($na, $_->{norm_artist})
		|| Plugins::AudioTimeMachine::Normalizer::similarity($_->{norm_artist}, $na) >= ALIKE } @$sameTitle;
	return _best($year, @c) if @c;
	return undef unless length $na;
	my $sameArtist = _rows($dbh, "SELECT $COLS FROM indexed_tracks t WHERE t.norm_artist = ?$filter", $na, @bind);
	@c = grep { _alike($_->{norm_title}, $nt) } @$sameArtist;
	return _best($year, @c);
}

1;

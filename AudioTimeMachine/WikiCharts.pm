package Plugins::AudioTimeMachine::WikiCharts;

# WIKIPEDIA'S NUMBER ONES, read from a list page's wikitext (CC BY-SA; the plugin credits Wikipedia wherever it shows
# them). Runs only in the helper program tm_resolver.pl. Nothing of Wikipedia's is shipped with the plugin: the server
# fetches a decade's page when it is first needed and keeps what it read in Lyrion's cache folder.
#   pages($region, $year)     the page titles that hold that year's number ones ('UK' or 'US'), newest decade first
#   parse($wikitext, $year, $decade)   [{ date => 'YYYY-MM-DD', artist, title }] in date order: each number one and
#                             the date it reached number one (US) or the first week it ended at number one (UK).
#                             [year] is the year of a page that writes dates without one; [decade] that of a decade's
#                             page (its dates are kept from the year before it to its end).
#   fetch($http, $title)      the page's wikitext (index.php?action=raw), or undef and why

use strict;
use warnings;
use Plugins::AudioTimeMachine::Dates;

my %MONTH = (january => 1, february => 2, march => 3, april => 4, may => 5, june => 6, july => 7, august => 8,
	september => 9, october => 10, november => 11, december => 12);

sub pages {
	my ($region, $year) = @_;
	my $decade = int($year / 10) * 10;
	if (uc $region eq 'UK') {
		return () if $year < 1952;
		return ("List of UK singles chart number ones of the ${decade}s");
	}
	return () if $year < 1958;                                                   # the Hot 100 began in August 1958
	return ('List of Billboard Hot 100 number-one singles from 1958 to 1969') if $year < 1970;
	return ("List of Billboard Hot 100 number-one singles of the ${decade}s");
}

sub fetch {
	my ($http, $title) = @_;
	(my $t = $title) =~ s/ /_/g;
	$t =~ s/([^A-Za-z0-9_\-.~()])/sprintf('%%%02X', ord $1)/ge;
	my $res = $http->get("https://en.wikipedia.org/w/index.php?title=$t&action=raw");
	return (undef, "Wikipedia answered $res->{status}") unless $res->{success};
	my $text = $res->{content};
	if ($text =~ /^#REDIRECT\s*\[\[([^\]|#]+)/i) {
		my $to = $1;
		$to =~ s/ /_/g;
		$to =~ s/([^A-Za-z0-9_\-.~()])/sprintf('%%%02X', ord $1)/ge;
		$res = $http->get("https://en.wikipedia.org/w/index.php?title=$to&action=raw");
		return (undef, "Wikipedia answered $res->{status}") unless $res->{success};
		$text = $res->{content};
	}
	utf8::decode($text);
	return ($text);
}

# Splits [s] on [sep] where it is not inside [[ ]] or {{ }}.
sub _split {
	my ($s, $sep) = @_;
	my @out;
	my ($cur, $depth) = ('', 0);
	my $i = 0;
	while ($i < length $s) {
		my $two = substr($s, $i, 2);
		if ($two eq '[[' || $two eq '{{') { $depth++; $cur .= $two; $i += 2; next }
		if (($two eq ']]' || $two eq '}}') && $depth) { $depth--; $cur .= $two; $i += 2; next }
		if (!$depth && substr($s, $i, length $sep) eq $sep) { push @out, $cur; $cur = ''; $i += length $sep; next }
		$cur .= substr($s, $i, 1);
		$i++;
	}
	push @out, $cur;
	return @out;
}

# A cell: (attributes, content).
sub _cell {
	my $c = shift;
	my @p = _split($c, '|');
	return ('', $c) if @p < 2;
	my $attr = shift @p;
	return ('', $c) unless $attr =~ /^\s*(?:[\w-]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'|]+)\s*)+$/;   # only attributes
	return ($attr, join '|', @p);
}

sub _span { my ($attr, $what) = @_; $attr =~ /\b$what\s*=\s*"?(\d+)/i ? $1 : 1 }

# Wikitext as plain text.
sub text {
	my $s = shift // '';
	$s =~ s/<br\s*\/?>/ /gi;
	1 while $s =~ s/\{\{\s*(?:sortname)\s*\|([^{}|]*)\|([^{}|]*)(?:\|[^{}]*)?\}\}/$1 $2/gi;
	1 while $s =~ s/\{\{\s*(?:sort|sortname)\s*\|[^{}|]*\|([^{}]*)\}\}/$1/gi;
	1 while $s =~ s/\{\{\s*(?:nowrap|nobr|small|lang\|[^{}|]*)\s*\|([^{}]*)\}\}/$1/gi;
	1 while $s =~ s/\{\{[^{}]*\}\}//g;
	$s =~ s/\[\[(?:[^\]|]*\|)?([^\]]*)\]\]/$1/g;
	$s =~ s/\[https?:\S+\s+([^\]]*)\]/$1/g;
	$s =~ s/<[^>]+>//g;
	$s =~ s/'''?//g;
	$s =~ s/&nbsp;|&#160;/ /g;
	$s =~ s/&amp;/&/g;
	$s =~ s/[\x{266A}\x{2020}\x{2021}\x{00A7}\x{2665}*#^]//g;
	$s =~ s/\s+/ /g;
	$s =~ s/^\s+|\s+$//g;
	return $s;
}

# The titles in a single cell: each "quoted" title (a double A-side is two), else the whole text.
sub _titles {
	my $raw = shift;
	my $t = text($raw);
	my @q = $t =~ /"([^"]+)"/g;
	@q = $t =~ /\x{201C}([^\x{201D}]+)\x{201D}/g unless @q;
	return @q ? @q : (length $t ? ($t =~ s/\s*\((?:EP|AA)\)$//r) : ());
}

sub _date {
	my ($raw, $year) = @_;
	my ($y, $m, $d);
	if ($raw =~ /\{\{\s*dts\s*\|([^{}]*)\}\}/i) {
		my @a = grep { !/=/ } map { s/^\s+|\s+$//gr } split /\|/, $1;
		if (@a >= 3 && $a[0] =~ /^\d{4}$/) { ($y, $m, $d) = @a[0 .. 2]; $m = $MONTH{ lc $m } // $m }
		else { $raw = join ' ', @a }
	}
	unless ($y) {
		my $t = text($raw);
		if    ($t =~ /\b([A-Za-z]+)\s+(\d{1,2}),?\s+(\d{4})\b/ && $MONTH{ lc $1 }) { ($y, $m, $d) = ($3, $MONTH{ lc $1 }, $2) }
		elsif ($t =~ /\b(\d{1,2})\s+([A-Za-z]+)\s+(\d{4})\b/ && $MONTH{ lc $2 }) { ($y, $m, $d) = ($3, $MONTH{ lc $2 }, $1) }
		elsif ($t =~ /\b(\d{4})-(\d\d)-(\d\d)\b/)                                 { ($y, $m, $d) = ($1, $2, $3) }
		elsif ($t =~ /\b([A-Za-z]+)\s+(\d{1,2})\b/ && $MONTH{ lc $1 } && $year)   { ($y, $m, $d) = ($year, $MONTH{ lc $1 }, $2) }
		elsif ($t =~ /\b(\d{1,2})\s+([A-Za-z]+)\b/ && $MONTH{ lc $2 } && $year)   { ($y, $m, $d) = ($year, $MONTH{ lc $2 }, $1) }
	}
	return undef unless $y && $m && $d && $m =~ /^\d+$/ && Plugins::AudioTimeMachine::Dates::valid($y, $m, $d);
	return sprintf('%04d-%02d-%02d', $y, $m, $d);
}

sub _rows {
	my $table = shift;
	my @rows = ([]);
	for my $line (split /\n/, $table) {
		if ($line =~ /^\s*\|-/) { push @rows, []; next }
		next if $line =~ /^\s*\{\||^\s*\|\}|^\s*\|\+/;
		if ($line =~ /^\s*([!|])(.*)$/) {
			my ($kind, $rest) = ($1, $2);
			my @cells = _split($rest, $kind eq '!' ? '!!' : '||');
			@cells = map { _split($_, '!!') } @cells if $kind eq '|';
			push @{ $rows[-1] }, map { { th => $kind eq '!', raw => $_ } } @cells;
		}
		elsif (@{ $rows[-1] }) { $rows[-1][-1]{raw} .= "\n$line" }
	}
	return grep { @$_ } @rows;
}

sub parse {
	my ($wiki, $pageYear, $decade) = @_;
	$wiki =~ s/<!--.*?-->//gs;
	$wiki =~ s/<ref[^>\/]*\/>//gis;
	$wiki =~ s/<ref[^>]*>.*?<\/ref>//gis;
	my @tables;
	while ($wiki =~ /^\{\|(.*?)^\|\}/gms) {
		my $table = $1;
		my @out;
		my @rows = _rows($table);
		my (%col, @carry, $year);
		$year = $pageYear;
		for my $row (@rows) {
			my @cells;
			my $i = 0;
			my @queue = @$row;
			while (@queue || ($carry[$i] && $carry[$i]{left})) {
				if ($carry[$i] && $carry[$i]{left}) { $carry[$i]{left}--; push @cells, $carry[$i]{cell}; $i++; next }
				my $c = shift @queue;
				my ($attr, $content) = _cell($c->{raw});
				my $cell = { th => $c->{th}, raw => $content };
				my ($rs, $cs) = (_span($attr, 'rowspan'), _span($attr, 'colspan'));
				for (1 .. $cs) { $carry[$i] = { left => $rs - 1, cell => $cell } if $rs > 1; push @cells, $cell; $i++ }
			}
			# a header row names the columns
			if (!%col && (grep { $_->{th} } @cells) >= 3) {
				for my $j (0 .. $#cells) {
					my $h = lc text($cells[$j]{raw});
					$col{date}   //= $j if $h =~ /date|reached|week|issue/;
					$col{artist} //= $j if $h =~ /artist/;
					$col{title}  //= $j if $h =~ /single|title|song/;
				}
				%col = () unless defined $col{date} && defined $col{artist} && defined $col{title};
				next;
			}
			next unless %col;
			# a row across the table naming a year ("1984") sets the year for dates written without one
			if (@$row == 1) { my $t = text($row->[0]{raw}); $year = $1 if $t =~ /\b(19[5-9]\d|20\d\d)\b/; next }
			next if @cells <= $col{title} || @cells <= $col{artist} || @cells <= $col{date};
			my $date = _date($cells[ $col{date} ]{raw}, $year) or next;
			my $artist = text($cells[ $col{artist} ]{raw});
			next unless length $artist;
			push @out, map { { date => $date, artist => $artist, title => $_ } } _titles($cells[ $col{title} ]{raw});
		}
		push @tables, \@out if @out;
	}
	# the page's list itself, its biggest table; never the tables beside it (by artist, Christmas number ones),
	# whose dates mean something else
	my ($main) = sort { @$b <=> @$a } @tables;
	my @all = @{ $main || [] };
	# a decade's page opens with the last number one of the decade before: nothing earlier than that is kept
	@all = grep { substr($_->{date}, 0, 4) >= $decade - 1 && substr($_->{date}, 0, 4) < $decade + 10 } @all if $decade;
	@all = sort { $a->{date} cmp $b->{date} } @all;
	# one entry for each run at number one: the week it got there (a per-year page has a row for every week). A song
	# that was number one at the date before (both sides of a double A-side too) is still on its run.
	my (@out, %before, %now, $at);
	for my $e (@all) {
		if (!defined $at || $e->{date} ne $at) { %before = %now; %now = (); $at = $e->{date} }
		my $k = lc "$e->{artist}\t$e->{title}";
		$now{$k} = 1;
		push @out, $e unless $before{$k};
	}
	return \@out;
}

1;

package Plugins::AudioTimeMachine::Charts;

# THE CHARTS A DATE IS PLAYED FROM. Runs only in tm_resolver.pl. Two sources:
#  - chart files the owner adds (CSV: date,region,position,artist,title, a header line first) in the charts folder:
#    the whole chart of the week; read into charts_csv.db in the cache folder whenever a file is added or changed;
#  - Wikipedia's lists of UK and US number ones (WikiCharts.pm), fetched when first needed and kept in the cache
#    folder: for good, or a week for the decade still going on. If Wikipedia can't be reached, what was kept is used.
#   chart($job, $http)   { source => 'csv'|'wikipedia', label, entries => [{ date, artist, title, position }], note }
#                        for the job's region and date: the latest chart file chart on or before the date, as a
#                        countdown (last position first); else the run of number ones up to the date, oldest first,
#                        at most chart_count of them.

use strict;
use warnings;
use File::Spec::Functions qw(catfile);
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::WikiCharts;

use constant FRESH => 7 * 86400;   # a page of the decade still going on is read again after a week

sub _json { require JSON::XS; JSON::XS->new->utf8->canonical }

sub _readJson {
	my $f = shift;
	open(my $fh, '<:raw', $f) or return undef;
	my $d = eval { local $/; _json()->decode(<$fh>) };
	close $fh;
	return $d;
}

sub _writeJson {
	my ($f, $d) = @_;
	my $tmp = "$f.tmp.$$";
	open(my $fh, '>:raw', $tmp) or return 0;
	print $fh _json()->encode($d);
	close $fh or return 0;
	return rename $tmp, $f;
}

# A Wikipedia page's number ones: from the cache, fetched again when it is missing or stale.
sub wikiPage {
	my ($title, $year, $decade, $dir, $http) = @_;
	(my $slug = lc $title) =~ s/[^a-z0-9]+/-/g;
	my $file = catfile($dir, "wiki-$slug.json");
	my $kept = -f $file ? _readJson($file) : undef;
	my $current = (localtime)[5] + 1900;
	my $stale = !$kept || ($decade && $current < $decade + 10 && time() - ($kept->{fetched} || 0) > FRESH);
	return ($kept->{entries}, undef) if $kept && !$stale;
	return ($kept ? $kept->{entries} : undef, 'fetching from Wikipedia is off') unless $http;
	my ($text, $why) = Plugins::AudioTimeMachine::WikiCharts::fetch($http, $title);
	if (defined $text) {
		my $entries = Plugins::AudioTimeMachine::WikiCharts::parse($text, $year, $decade);
		if (@$entries) { _writeJson($file, { title => $title, fetched => time(), entries => $entries }); return ($entries, undef) }
		$why = "Wikipedia's page \"$title\" had no chart this plugin can read";
	}
	return ($kept ? $kept->{entries} : undef, $why);
}

sub wiki {
	my ($region, $date, $dir, $http) = @_;
	my ($y) = $date =~ /^(\d{4})/;
	my (@e, @why);
	my %done;
	for my $yy ($y - 10, $y) {   # this decade's page, and the one before for the run leading into it
		for my $title (Plugins::AudioTimeMachine::WikiCharts::pages($region, $yy)) {
			next if $done{$title}++;
			my $decade = $title =~ /of the (\d{4})s$/ ? $1 : undef;
			my ($entries, $why) = wikiPage($title, $yy, $decade, $dir, $http);
			push @e, @$entries if $entries;
			push @why, $why if $why && $yy == $y;
		}
	}
	my %seen;
	@e = grep { !$seen{"$_->{date}\t$_->{title}"}++ } sort { $a->{date} cmp $b->{date} } @e;
	return (\@e, join('; ', @why));
}

# The chart files, read into charts_csv.db when they changed.
sub csvDb {
	my ($chartsDir, $cacheDir) = @_;
	return undef unless $chartsDir && -d $chartsDir;
	opendir(my $dh, $chartsDir) or return undef;
	my @files = sort grep { /\.csv$/i && -f catfile($chartsDir, $_) } readdir $dh;
	closedir $dh;
	return undef unless @files;
	my $sig = join '|', map { my @s = stat catfile($chartsDir, $_); "$_:$s[7]:$s[9]" } @files;
	my $db = catfile($cacheDir, 'charts_csv.db');
	my $dbh = -f $db ? eval { Plugins::AudioTimeMachine::IndexDB::connect($db) } : undef;
	my $have = $dbh ? eval { $dbh->selectrow_array("SELECT value FROM meta WHERE key = 'files'") } : undef;
	return $dbh if defined $have && $have eq $sig;
	$dbh->disconnect if $dbh;
	my $tmp = "$db.tmp.$$";
	unlink $tmp;
	$dbh = Plugins::AudioTimeMachine::IndexDB::connect($tmp);
	$dbh->do('CREATE TABLE chart (date TEXT, region TEXT, position INTEGER, artist TEXT, title TEXT)');
	$dbh->do('CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)');
	my $ins = $dbh->prepare('INSERT INTO chart VALUES (?, ?, ?, ?, ?)');
	$dbh->begin_work;
	for my $f (@files) {
		open(my $fh, '<:raw', catfile($chartsDir, $f)) or next;
		my $head = <$fh> // '';
		$head =~ s/^\x{EF}\x{BB}\x{BF}//;
		my @h = map { lc s/^\s+|\s+$//gr } _csv($head);
		my %c = map { ($h[$_] => $_) } 0 .. $#h;
		next unless defined $c{date} && defined $c{artist} && defined $c{title};
		while (my $l = <$fh>) {
			my @v = _csv($l);
			my $d = $v[ $c{date} ] // next;
			my @p = Plugins::AudioTimeMachine::Dates::parse($d);
			next unless @p && defined $p[2];
			$ins->execute(sprintf('%04d-%02d-%02d', @p), uc($v[ $c{region} // 99 ] // 'UK'), $v[ $c{position} // 99 ] || undef, $v[ $c{artist} ], $v[ $c{title} ]);
		}
		close $fh;
	}
	$dbh->do('CREATE INDEX idx ON chart (region, date)');
	$dbh->do("INSERT INTO meta VALUES ('files', ?)", undef, $sig);
	$dbh->commit;
	$dbh->disconnect;
	rename $tmp, $db or return undef;
	return Plugins::AudioTimeMachine::IndexDB::connect($db);
}

# One line of CSV: fields, quotes ("a ""b""") understood.
sub _csv {
	my $l = shift;
	$l =~ s/[\r\n]+$//;
	my @f;
	while (length $l) {
		if ($l =~ s/^"((?:[^"]|"")*)"(?:,|$)//) { (my $v = $1) =~ s/""/"/g; push @f, $v }
		elsif ($l =~ s/^([^,]*)(?:,|$)//) { push @f, $1 }
		else { last }
	}
	return map { s/^\s+|\s+$//gr } @f;
}

sub chart {
	my ($job, $http) = @_;
	my $region = uc($job->{region} || 'UK');
	my $date = $job->{target_date};
	my $dir = catfile($job->{cache_dir}, 'charts');
	mkdir $dir unless -d $dir;
	if (my $csv = eval { csvDb($job->{charts_dir}, $dir) }) {
		my ($week) = $csv->selectrow_array('SELECT MAX(date) FROM chart WHERE region = ? AND date <= ?', undef, $region, $date);
		if ($week && $week ge Plugins::AudioTimeMachine::Dates::addDays($date, -14)) {
			my $rows = $csv->selectall_arrayref('SELECT date, artist, title, position FROM chart WHERE region = ? AND date = ?
				ORDER BY position DESC', { Slice => {} }, $region, $week);
			$csv->disconnect;
			return { source => 'csv', week => $week, entries => $rows } if @$rows;
		}
		$csv->disconnect;
	}
	my ($all, $why) = wiki($region, $date, $dir, $job->{wiki} ? $http : undef);
	my @up = grep { $_->{date} le $date } @$all;
	my $n = $job->{chart_count} || 20;
	@up = @up[-$n .. -1] if @up > $n;
	return { source => 'wikipedia', week => @up ? $up[-1]{date} : undef, entries => \@up, note => $why || undef };
}

1;

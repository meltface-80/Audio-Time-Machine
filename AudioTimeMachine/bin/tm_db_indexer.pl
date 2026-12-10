#!/usr/bin/perl
# AUDIO TIME-MACHINE'S INDEXER, a helper program (spec v2 §2 and §3). Lyrion runs on one thread; reading every track's
# tags and asking MusicBrainz would hold it for minutes, so HelperManager.pm starts this program with Lyrion's own perl
# instead. It reads Lyrion's library.db READ-ONLY and builds timemachine_index.db: each track's release date from its
# file's tags (IndexBuild.pm), shared across its album, then from MusicBrainz when asked (IndexEnrich.pm). The new index
# is written beside the old one and renamed over it. While it runs, and when it ends, it writes the status file
# (a temporary file, renamed), and at the end prints the same JSON on STDOUT.
#   perl tm_db_indexer.pl [--inc-file F] --lms-db library.db --index-db timemachine_index.db --status-file status.json [--quiet 1]
#                         [--musicbrainz 0|1] [--mb-max N] [--mb-secs N] [--ua "Agent/1 (url)"]
#                         [--found-file found-days.json --ask-file ask-days.json]
# (--found-file: the release days the plugin found on Lyrion's thread, applied (IndexDays.pm); --ask-file: written,
#  the albums still without a day for it to ask about)
# (--quiet 1: nothing on STDOUT, as when Lyrion starts it: its STDOUT may be Lyrion's log)
# --inc-file names a file of paths, one a line (Lyrion's @INC, for its bundled DBI, DBD::SQLite, JSON::XS, Audio::Scan).

use strict;
use warnings;

BEGIN {
	my %a = @ARGV;
	if (my $f = $a{'--inc-file'}) {
		if (open(my $fh, '<', $f)) { my @i = grep { length } map { s/[\r\n]+$//r } <$fh>; close $fh; unshift @INC, @i }
	}
	# this plugin's own modules, beside this program (Plugins/AudioTimeMachine/bin/..), installed or not
	require File::Basename; require File::Spec;
	my $root = File::Spec->catdir(File::Basename::dirname(File::Spec->rel2abs(__FILE__)), File::Spec->updir);
	unshift @INC, sub {
		my (undef, $file) = @_;
		return unless $file =~ m{^Plugins/AudioTimeMachine/(.+)$};
		open(my $fh, '<', File::Spec->catfile($root, $1)) or return;
		$INC{$file} = File::Spec->catfile($root, $1);
		return $fh;
	};
}

use JSON::XS ();
use Time::HiRes ();
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::IndexBuild;
use Plugins::AudioTimeMachine::IndexDays;
use Plugins::AudioTimeMachine::IndexEnrich;
use Plugins::AudioTimeMachine::MusicBrainz;

my %o = (@ARGV % 2 ? () : @ARGV);
open(STDOUT, '>', File::Spec->devnull) if $o{'--quiet'};
my ($lmsDb, $index, $statusFile) = @o{qw(--lms-db --index-db --status-file)};
unless ($lmsDb && $index) { print STDERR "usage: tm_db_indexer.pl --lms-db F --index-db F [--status-file F]\n"; exit 2 }
my $started = Time::HiRes::time();

sub status {
	my $s = shift;
	$s->{elapsed_ms} = int((Time::HiRes::time() - $started) * 1000);
	return $s unless $statusFile;
	my $tmp = "$statusFile.tmp.$$";
	if (open(my $fh, '>', $tmp)) { binmode $fh; print $fh JSON::XS->new->utf8->canonical->encode($s); close $fh; rename $tmp, $statusFile }
	return $s;
}

sub readJson {
	my $f = shift;
	open(my $fh, '<:raw', $f) or return undef;
	my $d = eval { JSON::XS->new->utf8->decode(do { local $/; <$fh> }) };
	close $fh;
	return $d;
}

# [data] as JSON in [file]: a temporary file renamed over it, so a reader never sees half of one.
sub writeJson {
	my ($f, $data) = @_;
	my $tmp = "$f.tmp.$$";
	open(my $fh, '>:raw', $tmp) or die "can't write $tmp: $!\n";
	print $fh JSON::XS->new->utf8->canonical->encode($data);
	close $fh or die "can't write $tmp: $!\n";
	rename $tmp, $f or die "can't rename $tmp: $!\n";
}

sub stats {
	my $dbh = shift;
	my ($n, $day, $month) = $dbh->selectrow_array(q{SELECT COUNT(*), COUNT(release_day), COUNT(release_month) FROM indexed_tracks});
	my %by = map { (($_->[0] // 'none') => $_->[1]) } @{ $dbh->selectall_arrayref(
		q{SELECT date_source, COUNT(*) FROM indexed_tracks WHERE release_day IS NOT NULL GROUP BY date_source}) };
	return (indexed_tracks => $n + 0, exact_dates => $day + 0, month_dates => $month + 0, by_source => \%by,
		exact_pct => $n ? int(1000 * $day / $n) / 10 : 0);
}

my $tmp = "$index.tmp.$$";
my $ok = eval {
	status({ status => 'running', phase => 'tags' });
	my $last = 0;
	my $built = Plugins::AudioTimeMachine::IndexBuild::build(lms => $lmsDb, old => $index, out => $tmp, progress => sub {
		my ($n, $total) = @_;
		return if time() - $last < 2;
		$last = time();
		status({ status => 'running', phase => 'tags', done => $n->{tracks}, total => $total });
	});
	my $dbh = Plugins::AudioTimeMachine::IndexDB::connect($tmp);
	Plugins::AudioTimeMachine::IndexEnrich::carryCache($dbh, $index);
	my $shared = Plugins::AudioTimeMachine::IndexEnrich::shareAlbum($dbh);
	my $cached = Plugins::AudioTimeMachine::IndexEnrich::applyCached($dbh);
	$dbh->do('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', undef, 'built_at', time());
	$dbh->disconnect;
	rename $tmp, $index or die "can't rename the new index into place: $!\n";
	my %mb = (musicbrainz => 'off');
	if ($o{'--musicbrainz'}) {
		my $mb = Plugins::AudioTimeMachine::MusicBrainz->new(ua => $o{'--ua'});
		if (my $why = $mb->available) { %mb = (musicbrainz => 'unavailable', musicbrainz_why => $why) }
		else {
			$dbh = Plugins::AudioTimeMachine::IndexDB::connect($index);
			my $r = Plugins::AudioTimeMachine::IndexEnrich::lookup($dbh, $mb, max => $o{'--mb-max'} // 250,
				until => time() + ($o{'--mb-secs'} // 600),
				progress => sub { status({ status => 'running', phase => 'musicbrainz', asked => $_[0]{asked}, found => $_[0]{found}, stats($dbh) }) });
			%mb = (musicbrainz => 'on', mb_asked => $r->{asked}, mb_found => $r->{found},
				mb_pending => scalar(grep { !$dbh->selectrow_array('SELECT 1 FROM mb_cache WHERE album_key = ?', undef, $_->{key}) }
					@{ Plugins::AudioTimeMachine::IndexEnrich::pending($dbh) }));
			$dbh->disconnect;
		}
	}
	my %days;
	if ($o{'--found-file'}) {
		my $found = readJson($o{'--found-file'}) || {};
		$dbh = Plugins::AudioTimeMachine::IndexDB::connect($index);
		$days{days_applied} = Plugins::AudioTimeMachine::IndexDays::apply($dbh, $found);
		my $ask = Plugins::AudioTimeMachine::IndexDays::toAsk($dbh, $found);
		$dbh->disconnect;
		$days{days_to_ask} = scalar @$ask;
		writeJson($o{'--ask-file'}, $ask) if $o{'--ask-file'};
	}
	$dbh = Plugins::AudioTimeMachine::IndexDB::connect($index, 1);
	my $s = status({ status => 'ok', files_read => $built->{tagged}, album_shared => $shared, mb_cached_applied => $cached, %mb, %days, stats($dbh), built_at => time() });
	$dbh->disconnect;
	print JSON::XS->new->utf8->canonical->encode($s), "\n";
	1;
};
unless ($ok) {
	my $err = $@ || 'unknown error';
	$err =~ s/\s+$//;
	unlink $tmp;
	print JSON::XS->new->utf8->canonical->encode(status({ status => 'error', error => $err })), "\n";
	exit 1;
}
exit 0;

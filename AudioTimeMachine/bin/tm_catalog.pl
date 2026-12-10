#!/usr/bin/perl
# AUDIO TIME-MACHINE'S CATALOG BUILDER, a helper program: what the library hasn't, with release dates (Catalog.pm), for
# the modes to play from streaming services. Lyrion's thread only starts it (HelperManager.pm). It reads Lyrion's
# library.db READ-ONLY for its artists and writes catalog.db. Two steps:
#   --mode plan   the library's artists made the catalog's own; the artists whose albums are to be asked for written
#                 to --ask-file, for the plugin to ask the Music & Artist Information plugin about first
#   --mode build  what that plugin found (--mai-file) saved; similar artists asked of ListenBrainz (--similar 1);
#                 the albums of the artists still to ask about asked of MusicBrainz, until --secs is up
# The status is written to --status-file (a temporary file, renamed) and printed as JSON on STDOUT at the end.
#   perl tm_catalog.pl [--inc-file F] --lms-db library.db --catalog-db catalog.db --status-file F --mode plan|build
#                      [--ask-file F] [--mai-file F] [--own 0|1] [--similar 0|1] [--secs N] [--ua "Agent/1 (url)"] [--quiet 1]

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
use Plugins::AudioTimeMachine::Catalog;
use Plugins::AudioTimeMachine::IndexDB;
use Plugins::AudioTimeMachine::ListenBrainz;
use Plugins::AudioTimeMachine::MusicBrainz;

use constant MAI_MAX => 200;   # artists listed for the Music & Artist Information plugin at a time

my %o = (@ARGV % 2 ? () : @ARGV);
open(STDOUT, '>', File::Spec->devnull) if $o{'--quiet'};
my ($lmsDb, $catDb, $statusFile, $mode) = @o{qw(--lms-db --catalog-db --status-file --mode)};
unless ($lmsDb && $catDb && ($mode // '') =~ /^(?:plan|build)$/) { print STDERR "usage: tm_catalog.pl --lms-db F --catalog-db F --mode plan|build\n"; exit 2 }
my $json = JSON::XS->new->utf8->canonical;
my %on = (own => $o{'--own'} // 1, similar => $o{'--similar'} // 1);

sub writeJson {
	my ($f, $data) = @_;
	return $data unless $f;
	my $tmp = "$f.tmp.$$";
	open(my $fh, '>:raw', $tmp) or die "can't write $tmp: $!\n";
	print $fh $json->encode($data);
	close $fh or die "can't write $tmp: $!\n";
	rename $tmp, $f or die "can't rename $tmp: $!\n";
	return $data;
}

sub readJson {
	my $f = shift or return undef;
	open(my $fh, '<:raw', $f) or return undef;
	my $d = eval { $json->decode(do { local $/; <$fh> }) };
	close $fh;
	return $d;
}

sub counts {
	my $dbh = shift;
	my %c;
	@c{qw(artists_own artists_similar)} = map { $dbh->selectrow_array(q{SELECT COUNT(*) FROM artists WHERE source = ?}, undef, $_) + 0 } qw(own similar);
	$c{albums} = $dbh->selectrow_array('SELECT COUNT(*) FROM albums') + 0;
	$c{albums_with_day} = $dbh->selectrow_array('SELECT COUNT(*) FROM albums WHERE day IS NOT NULL') + 0;
	$c{pending} = scalar @{ Plugins::AudioTimeMachine::Catalog::toAsk($dbh, %on, max => 100000) };
	return %c;
}

my $ok = eval {
	my $cat = Plugins::AudioTimeMachine::Catalog::connect($catDb);
	my %r;
	if ($mode eq 'plan') {
		my $lms = Plugins::AudioTimeMachine::IndexDB::connect($lmsDb, 1);
		Plugins::AudioTimeMachine::Catalog::sync($cat, Plugins::AudioTimeMachine::Catalog::libraryArtists($lms));
		$lms->disconnect;
		my $ask = Plugins::AudioTimeMachine::Catalog::toAsk($cat, %on, max => MAI_MAX);
		writeJson($o{'--ask-file'}, [ map { { norm => $_->{norm}, name => $_->{name} } } @$ask ]);
		$r{to_ask} = scalar @$ask;
	}
	else {
		my $until = time() + ($o{'--secs'} // 1200);
		$r{mai_saved} = Plugins::AudioTimeMachine::Catalog::importMai($cat, readJson($o{'--mai-file'}));
		my $mb = Plugins::AudioTimeMachine::MusicBrainz->new(ua => $o{'--ua'});
		if (my $why = $mb->available) { $r{musicbrainz} = 'unavailable'; $r{musicbrainz_why} = $why }
		else {
			if ($on{similar}) {
				$r{seeds_asked} = Plugins::AudioTimeMachine::Catalog::similar($cat, Plugins::AudioTimeMachine::ListenBrainz->new(ua => $o{'--ua'}), $mb, until => $until);
			}
			my $a = Plugins::AudioTimeMachine::Catalog::albumsFor($cat, $mb, %on, until => $until,
				progress => sub { writeJson($statusFile, { status => 'running', mode => $mode, %{ $_[0] } }) });
			@r{qw(mb_asked artists_done)} = @$a{qw(asked done)};
		}
		$cat->do('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', undef, 'built_at', time());
	}
	my $s = writeJson($statusFile, { status => 'ok', mode => $mode, %r, counts($cat), at => time() });
	$cat->disconnect;
	print $json->encode($s), "\n";
	1;
};
unless ($ok) {
	my $err = $@ || 'unknown error';
	$err =~ s/\s+$//;
	my $s = eval { writeJson($statusFile, { status => 'error', mode => $mode, error => $err, at => time() }) } || { status => 'error', error => $err };
	print $json->encode($s), "\n";
	exit 1;
}
exit 0;

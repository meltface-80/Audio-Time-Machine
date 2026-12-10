#!/usr/bin/perl
# AUDIO TIME-MACHINE'S RESOLVER, a helper program (spec v2 §3, §5). Started by HelperManager.pm with Lyrion's own perl
# whenever a player starts On This Day, Time-Travel Drift, a station or a chart, or Drift needs its next tracks. It reads
# the job (JSON), chooses what to play from timemachine_index.db (Resolver.pm), fetches Wikipedia's number ones when a
# chart needs them and they are not kept yet, and writes the manifest (JSON) to --out-file: a temporary file, then
# renamed. It prints the same JSON on STDOUT.
#   perl tm_resolver.pl [--inc-file F] --job-file job.json --out-file manifest.json [--quiet 1]
# (--quiet 1: nothing on STDOUT, as when Lyrion starts it: its STDOUT may be Lyrion's log)

use strict;
use warnings;

BEGIN {
	my %a = @ARGV;
	if (my $f = $a{'--inc-file'}) {
		if (open(my $fh, '<', $f)) { my @i = grep { length } map { s/[\r\n]+$//r } <$fh>; close $fh; unshift @INC, @i }
	}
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
use Plugins::AudioTimeMachine::Resolver;

my %o = (@ARGV % 2 ? () : @ARGV);
open(STDOUT, '>', File::Spec->devnull) if $o{'--quiet'};
my ($jobFile, $outFile) = @o{qw(--job-file --out-file)};
unless ($jobFile && $outFile) { print STDERR "usage: tm_resolver.pl --job-file F --out-file F\n"; exit 2 }
my $json = JSON::XS->new->utf8->canonical;

my $m = eval {
	open(my $fh, '<:raw', $jobFile) or die "can't read the job: $!\n";
	my $job = $json->decode(do { local $/; <$fh> });
	close $fh;
	my $http;
	if ($job->{wiki}) {
		require HTTP::Tiny;
		$http = HTTP::Tiny->new(agent => $job->{ua} || 'AudioTimeMachineForLMS/0 (https://github.com/meltface-80/Audio-Time-Machine)', timeout => 8, verify_SSL => 1);
		$http = undef unless HTTP::Tiny->can_ssl;
	}
	Plugins::AudioTimeMachine::Resolver::run($job, $http);
} || { status => 'error', error => ($@ || 'unknown error') =~ s/\s+$//r };

my $bytes = $json->encode($m);
my $tmp = "$outFile.tmp.$$";
if (open(my $fh, '>:raw', $tmp)) { print $fh $bytes; close $fh; rename $tmp, $outFile }
print $bytes, "\n";
exit($m->{status} eq 'ok' ? 0 : 1);

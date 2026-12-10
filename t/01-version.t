use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;

# The version is the same everywhere it is shown: install.xml, Plugin.pm, and CHANGELOG.md's newest released heading
# (or Unreleased above it). repo.xml, when it names a version, names a released one (the newest, once its zip is out).
sub slurp { my $f = shift; open(my $fh, '<:utf8', $f) or die "$f: $!"; local $/; <$fh> }
my $base = "$FindBin::Bin/..";
my ($xml) = slurp("$base/AudioTimeMachine/install.xml") =~ m{<version>([^<]+)</version>};
require Plugins::AudioTimeMachine::Plugin;
is(Plugins::AudioTimeMachine::Plugin::VERSION(), $xml, 'Plugin.pm VERSION is install.xml\'s');
like($xml, qr/^\d+\.\d+\.\d+$/, 'a semantic version');
my $log = slurp("$base/CHANGELOG.md");
my ($first) = $log =~ /^## (?!Unreleased)v?(\d+\.\d+\.\d+)/m;
ok(!defined $first || $first eq $xml, 'CHANGELOG.md\'s newest release is install.xml\'s version') or diag "changelog $first, install.xml $xml";
if (-f "$base/repo.xml") {
	my $repo = slurp("$base/repo.xml");
	my ($rv) = $repo =~ /<plugin [^>]*version="([^"]+)"/;
	my ($url) = $repo =~ m{<url>([^<]+)</url>};
	like($url, qr{/releases/download/v\Q$rv\E/AudioTimeMachine\.zip$}, 'repo.xml points at its own version\'s zip');
	like($repo, qr{<sha>[0-9a-f]{40}</sha>}, 'repo.xml carries a sha1');
	# a release PR names the new version first; repo.xml moves to it on its own branch once that release is out
	my %released = map { ($_ => 1) } $log =~ /^## v?(\d+\.\d+\.\d+)\s*$/mg;
	ok($released{$rv}, 'repo.xml names a version CHANGELOG.md has released') or diag "repo $rv";
}
done_testing;

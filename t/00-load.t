use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use File::Find;

# Every module of the plugin loads (Lyrion's own modules stood in for by Stubs), as Plugins::AudioTimeMachine::*.
my @mods;
find(sub { push @mods, $File::Find::name if /\.pm$/ }, $Stubs::ROOT);
ok(@mods, 'modules found');
for my $f (sort @mods) {
	(my $m = $f) =~ s{^\Q$Stubs::ROOT\E/}{}; $m =~ s{\.pm$}{}; $m =~ s{/}{::}g;
	require_ok("Plugins::AudioTimeMachine::$m");
}
done_testing;

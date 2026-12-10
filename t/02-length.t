use strict;
use warnings;
use Test::More;
use FindBin;
use File::Find;

# No module of the plugin, no helper program and no test grows past 400 lines (CLAUDE.md §5): split it first.
my $base = "$FindBin::Bin/..";
my @files;
find(sub { push @files, $File::Find::name if /\.(?:pm|pl|t|html)$/ }, "$base/AudioTimeMachine", "$base/t", "$base/xt", "$base/tools");
for my $f (sort @files) {
	open(my $fh, '<', $f) or die "$f: $!";
	my $n = 0; $n++ while <$fh>;
	(my $short = $f) =~ s{^\Q$base\E/}{};
	ok($n <= 400, "$short: $n lines");
}
done_testing;

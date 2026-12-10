# The index's FORMAT reconsidered whenever the indexer's code changes: an update rebuilds the index only when FORMAT is
# raised (Indexing.pm), so a change that makes the index hold something else must raise it. When this fails: raise
# Indexing::FORMAT if the index would now hold something else for the same library (what is read, how dates are found
# or matched); either way, record the checksum it gives below, with the FORMAT.
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use Digest::MD5;
use Plugins::AudioTimeMachine::Indexing;

my @CODE = qw(bin/tm_db_indexer.pl IndexBuild.pm IndexEnrich.pm IndexDays.pm IndexDB.pm MusicBrainz.pm Dates.pm Normalizer.pm);
my $md5 = Digest::MD5->new;
for my $f (@CODE) {
	open(my $fh, '<:raw', "$FindBin::Bin/../AudioTimeMachine/$f") or die "$f: $!";
	$md5->addfile($fh);
	close $fh;
}
is_deeply([ Plugins::AudioTimeMachine::Indexing::FORMAT(), $md5->hexdigest ], [1, '1e065877846f56aa3b07f030f091989a'],
	'the indexer as it was when FORMAT was last considered');
done_testing;

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use LmsDb;
use DBI;
use File::Temp qw(tempdir);
use JSON::XS ();
use Plugins::AudioTimeMachine::Resolver;

# A library of Qobuz albums only, as Lyrion imports them: no files, and each album's year the one it came to Qobuz
# (release_date_stream), not its own. Its days come from Qobuz's original release date; then every mode plays it.
my $json = JSON::XS->new->utf8->canonical;
my $dir = tempdir(CLEANUP => 1);
sub put { my ($f, $d) = @_; open(my $fh, '>:raw', $f) or die; print $fh $json->encode($d); close $fh }
sub got { my $f = shift; open(my $fh, '<:raw', $f) or return undef; my $d = $json->decode(do { local $/; <$fh> }); close $fh; $d }

my ($lms, $id) = LmsDb::make($dir);
my $l = DBI->connect("dbi:SQLite:dbname=$lms", '', '', { RaiseError => 1 });
$l->do('DELETE FROM tracks WHERE id <> ?', undef, $id->{q});   # Qobuz's track alone: a 1965 album, on Qobuz since 2010
$l->do('DELETE FROM albums WHERE id <> 7');
$l->disconnect;

my ($index, $status, $found, $ask) = map { "$dir/$_" } qw(timemachine_index.db status.json found.json ask.json);
open(my $inc, '>', "$dir/inc") or die; print $inc "$_\n" for grep { !ref } @INC; close $inc;
my $script = "$FindBin::Bin/../AudioTimeMachine/bin/tm_db_indexer.pl";
sub build {
	my $out = `"$^X" "$script" --inc-file "$dir/inc" --lms-db "$lms" --index-db "$index" --status-file "$status" --found-file "$found" --ask-file "$ask" 2>&1`;
	return eval { $json->decode((split /\n/, $out)[-1]) } || { raw => $out };
}
my %job = (index_db => $index, cache_dir => $dir, seed => 1, epoch_id => 1, client_id => 'aa:bb');
sub played { my $m = Plugins::AudioTimeMachine::Resolver::run({ %job, @_ }); [ map { $_->{track_id} } grep { $_->{type} eq 'track' } @{ $m->{items} || [] } ] }

put($found, {});
my $r = build();
is_deeply([ @$r{qw(status indexed_tracks exact_dates)} ], ['ok', 1, 0], 'indexed: no files to read, no day') or diag explain $r;
is_deeply([ map { @$_{qw(key extid)} } @{ got($ask) } ], ['qobuz:album:onl1', 'qobuz:album:onl1'], '...so Qobuz is to be asked about it, by its id');
is_deeply(played(mode => 'drift', target_date => '1965-03-20', limit => 4), [], 'before: Drift in 1965 has nothing (Lyrion\'s year is 2010)');

put($found, { 'qobuz:album:onl1' => { date => '1965-03-22', source => 'qobuz', at => time() } });   # as DayFinder keeps it
$r = build();
is_deeply([ @$r{qw(status exact_dates days_applied)} ], ['ok', 1, 1], 'Qobuz\'s original release applied') or diag explain $r;
is_deeply(played(mode => 'drift', target_date => '1965-03-20', limit => 4), [ $id->{q} ], 'Drift in 1965 plays it');
is_deeply(played(mode => 'on_this_day', target_date => '2026-03-22', otd_unit => 'tracks'), [ $id->{q} ], 'On This Day, 22 March, plays it');
is_deeply(played(mode => 'station', station => 'pirate_60s', limit => 5), [ $id->{q} ], 'the 60s station plays it');
is_deeply(played(mode => 'station', station => 'radio_00s', limit => 5), [], '...and the 2000s station no longer does');

done_testing;

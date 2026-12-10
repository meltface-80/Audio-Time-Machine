use strict;
use warnings;
use Test::More;
use FindBin;
use File::Temp qw(tempdir);
use Cwd qw(getcwd);

# AudioTimeMachine.zip as the Release workflow builds it (tools/build-zip.sh with a relative out-dir): the plugin folder and
# its licence inside, its sha1 printed.
my $script = "$FindBin::Bin/../tools/build-zip.sh";
my $dir = tempdir(CLEANUP => 1);
my $was = getcwd();
chdir $dir or die;
my $sha = `sh '$script' dist 2>&1`;
my $ok = $? == 0;
chdir $was;
ok($ok, 'built with a relative out-dir') or diag $sha;
like($sha, qr/^[0-9a-f]{40}\n?\z/, 'its sha1 printed, alone');
my @list = `unzip -Z1 '$dir/dist/AudioTimeMachine.zip'`;
chomp @list;
my %in = map { ($_ => 1) } @list;
ok($in{$_}, "it holds $_") for qw(AudioTimeMachine/install.xml AudioTimeMachine/Plugin.pm AudioTimeMachine/Nested.pm AudioTimeMachine/strings.txt AudioTimeMachine/LICENSE);
ok(!(grep { !m{^AudioTimeMachine/} } @list), 'everything inside AudioTimeMachine/');
require File::Find;
my @files;
File::Find::find({ no_chdir => 1, wanted => sub { push @files, $File::Find::name =~ s{^\Q$FindBin::Bin/../\E}{}r if -f } }, "$FindBin::Bin/../AudioTimeMachine");
is_deeply([ grep { !$in{$_} } sort @files ], [], 'every file of the plugin folder (its helpers, its settings page)');
done_testing;

use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use Stubs;
use Plugins::AudioTimeMachine::Dates;

my $P = sub { [ Plugins::AudioTimeMachine::Dates::parse(@_) ] };
is_deeply($P->('1973-12-10'), [1973, 12, 10], 'ISO date');
is_deeply($P->('1973-12-10T00:00:00Z'), [1973, 12, 10], 'ISO date and time');
is_deeply($P->('1973/12/10'), [1973, 12, 10], 'slashes');
is_deeply($P->('19731210'), [1973, 12, 10], 'compact');
is_deeply($P->('10.12.1973'), [1973, 12, 10], 'day first');
is_deeply($P->('1973-12'), [1973, 12, undef], 'year and month');
is_deeply($P->('1973'), [1973, undef, undef], 'year');
is_deeply($P->('1973-02-30'), [1973, 2, undef], 'no 30 February');
is_deeply($P->('1973-13-01'), [1973, undef, undef], 'no 13th month');
is_deeply($P->(['1984-10-14', '1985']), [1984, 10, 14], 'the first of several values');
is_deeply($P->('soon'), [], 'not a date');
is_deeply($P->(undef), [], 'nothing');

my $F = \&Plugins::AudioTimeMachine::Dates::fromTags;
is_deeply($F->({ DATE => '1973-12-10', ORIGINALDATE => '1973-12-07' }), { year => 1973, month => 12, day => 7, from => 'ORIGINALDATE' }, 'the original release first');
is_deeply($F->({ TDOR => '1969', TDRC => '1969-07-22' }), { year => 1969, month => 7, day => 22, from => 'TDOR+TDRC' }, 'the release fills in an original year');
is_deeply($F->({ ORIGINALDATE => '1977', DATE => '2004-05-01' }), { year => 1977, month => undef, day => undef, from => 'ORIGINALDATE' }, 'a reissue\'s date never given to the original');
is_deeply($F->({ ORIGINALDATE => '1977-02', DATE => '1977-03-01' }), { year => 1977, month => 2, day => undef, from => 'ORIGINALDATE' }, 'a release in another month never fills in the original');
is_deeply($F->({ day => '2001-03-05' }), { year => 2001, month => 3, day => 5, from => 'DAY' }, 'MP4 ©day, any case');
is($F->({ TITLE => 'x' }), undef, 'no date at all');

is(Plugins::AudioTimeMachine::Dates::addDays('1999-12-31', 1), '2000-01-01', 'a day on, into a new year');
is(Plugins::AudioTimeMachine::Dates::addDays('2000-03-01', -1), '2000-02-29', 'a day back, into a leap February');
is(Plugins::AudioTimeMachine::Dates::addMonths('1965-01-31', 1), '1965-02-28', 'a month on keeps the day where it can');
is(Plugins::AudioTimeMachine::Dates::addMonths('1965-11-15', 3), '1966-02-15', 'months on, into the next year');
ok(Plugins::AudioTimeMachine::Dates::valid(2000, 2, 29) && !Plugins::AudioTimeMachine::Dates::valid(1900, 2, 29), 'leap years');
like(Plugins::AudioTimeMachine::Dates::today(), qr/^\d{4}-\d\d-\d\d$/, 'today');
done_testing;

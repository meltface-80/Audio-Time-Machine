package Plugins::AudioTimeMachine::MenuRadio;

# HISTORICAL RADIO & CHARTS, AND THE DATE INDEX, as Lyrion menus (spec v2 §1.3, §4.1). The era stations and the charts
# are timemachine:// shortcuts (playable, favourites, pinnable); a chart for any date is typed. The date index menu says
# how much of the library has a release day, and builds the index again when asked.
#   menu($client, $cb)    Historical Radio & Charts
#   index($client, $cb)   Library Date Index

use strict;
use warnings;
use utf8;
use POSIX ();
use Plugins::AudioTimeMachine::Dates;
use Plugins::AudioTimeMachine::HelperManager;
use Plugins::AudioTimeMachine::Indexing;
use Plugins::AudioTimeMachine::Jobs;
use Plugins::AudioTimeMachine::ProtocolHandler;

sub _said { Plugins::AudioTimeMachine::Menu::said(@_) }
sub _play { my ($name, $url) = @_; { name => $name, type => 'audio', url => $url, on_select => 'play', image => Plugins::AudioTimeMachine::ProtocolHandler->getIcon } }

sub menu {
	my ($client, $cb) = @_;
	my $region = Plugins::AudioTimeMachine::Jobs::prefs()->get('chart_region') || 'UK';
	my %st = %Plugins::AudioTimeMachine::ProtocolHandler::STATION_NAME;
	$cb->({ items => [
		{ name => 'Era Stations', type => 'link', items => [ map { _play($st{$_}, "timemachine://station/$_") } qw(pirate_60s radio_70s fm_80s radio_90s radio_00s) ] },
		_play("UK Number Ones on This Day", 'timemachine://chart/uk'),
		_play("US Number Ones on This Day", 'timemachine://chart/us'),
		{ name => 'A Random Day in…', type => 'link', items => [ map { _play("The ${_}s", "timemachine://random/${_}s") } (1960, 1970, 1980, 1990, 2000, 2010) ] },
		{ name => 'The Chart for a Date (YYYY-MM-DD)', type => 'search', url => \&chartFor },
		Plugins::AudioTimeMachine::Menu::setting('Chart', 'chart_region'),
		Plugins::AudioTimeMachine::Menu::setting('Era Sound (experimental)', 'dsp'),
		Plugins::AudioTimeMachine::Menu::setting('Streaming Services', 'svc_share'),
		Plugins::AudioTimeMachine::Menu::setting("Albums You Haven\x{2019}t: Your Artists\x{2019}", 'src_own'),
		Plugins::AudioTimeMachine::Menu::setting("Albums You Haven\x{2019}t: Similar Artists\x{2019}", 'src_similar'),
		{ name => "Number ones from Wikipedia\x{2019}s lists (CC BY-SA); your own charts from the folder set in Settings", type => 'text' },
	] });
}

sub chartFor {
	my ($client, $cb, $args) = @_;
	my $d = ($args->{search} // '') =~ s/^\s+|\s+$//gr;
	return _said($cb, 'A date is written YYYY-MM-DD, like 1984-10-20') unless $d =~ /^(\d{4})-(\d{2})-(\d{2})$/ && Plugins::AudioTimeMachine::Dates::valid($1, $2, $3);
	return _said($cb, 'No player is chosen') unless $client;
	$client->execute(['audiotimemachine', 'start', "date:$d"]);
	$cb->({ items => [ { name => "Playing the chart for $d", type => 'text', showBriefly => 1, nowPlaying => 1 } ] });
}

sub _ago {
	my $t = shift or return 'never';
	my $s = time() - $t;
	return 'just now' if $s < 90;
	return POSIX::floor($s / 60) . ' minutes ago' if $s < 5400;
	return POSIX::floor($s / 3600) . ' hours ago' if $s < 2 * 86400;
	return POSIX::floor($s / 86400) . ' days ago';
}

sub index {
	my ($client, $cb) = @_;
	my $s = Plugins::AudioTimeMachine::Indexing::status();
	my @lines;
	if ($s->{status} eq 'running') {
		push @lines, $s->{phase} && $s->{phase} eq 'musicbrainz' ? 'Asking MusicBrainz' . (defined $s->{asked} ? " ($s->{asked} asked, $s->{found} found)" : '')
			: 'Reading your files' . ($s->{total} ? " ($s->{done} of $s->{total})" : '');
	}
	elsif ($s->{status} eq 'ok') {
		push @lines, "$s->{indexed_tracks} tracks; $s->{exact_dates} with a release day ($s->{exact_pct}%)";
		push @lines, "$s->{month_dates} with a release month" if defined $s->{month_dates};
		my %by = %{ $s->{by_source} || {} };
		push @lines, join(', ', map { "$by{$_} by " . ({ tag => 'their tags', album => 'their album', musicbrainz => 'MusicBrainz' }->{$_} || $_) } grep { $by{$_} } qw(tag album musicbrainz)) if %by;
		push @lines, 'Built ' . _ago($s->{built_at});
	}
	elsif ($s->{status} eq 'error') { push @lines, "Not built: $s->{error}" }
	else { push @lines, 'Not built yet' }
	$cb->({ items => [ (map { +{ name => $_, type => 'text' } } @lines),
		{ name => 'Build the Index Again Now', type => 'link', url => \&rebuild, nextWindow => 'parent' } ] });
}

sub rebuild {
	my ($client, $cb) = @_;
	my $started = Plugins::AudioTimeMachine::Indexing::start();
	_said($cb, $started ? 'Building the date index' : (Plugins::AudioTimeMachine::HelperManager::running('index') ? 'The date index is being built already'
		: "The date index can\x{2019}t be built: " . (Plugins::AudioTimeMachine::Indexing::status()->{error} || 'see the server log')));
}

1;

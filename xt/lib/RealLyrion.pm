package RealLyrion;

# A REAL LYRION FOR THE END-TO-END TEST (xt/real-lyrion.t), run only by CI's "Real Lyrion" job. Starts Lyrion's own
# slimserver.pl from a checkout of its source (LYRION_SRC) with folders of its own, installs AudioTimeMachine.zip the
# way Lyrion installs a plugin from a repository (the zip in DownloadedPlugins, the plugin's state "needs-install"),
# makes a small library of FLAC files with release dates in their tags, starts a squeezelite player, and talks to the
# server as Material does: JSON-RPC (slim.request) and the web pages. Core Perl only, so it runs with no module of the
# system's: the plugin's helpers must find Lyrion's own.
#   new(%o)                 o: src (Lyrion's source), port; folders made under a temporary one
#   writeLibrary(\@tracks)  FLAC files: { file, artist, album, title, track, genre, date }
#   installPlugin($zip)     the zip put where Lyrion installs it from on its next start
#   start(), stop()         Lyrion (stop: stopserver, then TERM; 1 when it ended)
#   player($mac)            squeezelite started as that player; 1 once Lyrion has it
#   rpc($player, @cmd)      a command's result (a hash), or undef
#   waitFor($secs, $what, $cb)   [cb]->() asked every half second until it answers true: that answer, or undef
#   get($path), post($path, \%form)   a page of the web server: HTTP::Tiny's response
#   log()                   server.log's lines

use strict;
use warnings;
use File::Path qw(make_path remove_tree);
use File::Spec::Functions qw(catfile catdir);
use File::Temp ();
use HTTP::Tiny;
use JSON::PP ();
use POSIX ();
use Time::HiRes ();

my $json = JSON::PP->new->utf8->canonical;

sub new {
	my ($class, %o) = @_;
	my $base = File::Temp::tempdir('atm-lyrion-XXXXXX', TMPDIR => 1, CLEANUP => !$ENV{LYRION_KEEP});
	my $self = bless { src => $o{src}, port => $o{port} || 9123, base => $base,
		map { ($_ => catdir($base, $_)) } qw(prefs cache logs music charts) }, $class;
	make_path($self->{$_}) for qw(prefs cache logs music charts);
	# a connection a request: HTTP::Tiny sends a POST once only, even on a kept connection Lyrion has closed
	$self->{http} = HTTP::Tiny->new(timeout => 30, agent => 'AudioTimeMachine-ci/0', keep_alive => 0);
	return $self;
}

sub dir { $_[0]{ $_[1] } }

# A tone of [secs] seconds as a 16-bit stereo WAV.
sub _wav {
	my ($file, $secs, $hz) = @_;
	my $rate = 44100;
	my $n = int($secs * $rate);
	my $pcm = pack('s<*', map { my $v = int(8000 * sin(2 * 3.14159265 * $hz * $_ / $rate)); ($v, $v) } 0 .. $n - 1);
	open(my $fh, '>:raw', $file) or die "$file: $!";
	print $fh 'RIFF', pack('V', 36 + length $pcm), 'WAVEfmt ', pack('VvvVVvv', 16, 1, 2, $rate, $rate * 4, 4, 16), 'data', pack('V', length $pcm), $pcm;
	close $fh or die "$file: $!";
}

sub writeLibrary {
	my ($self, $tracks) = @_;
	my $i = 0;
	for my $t (@$tracks) {
		my $wav = catfile($self->{base}, 'tone.wav');
		_wav($wav, $t->{secs} || 4, 220 + 20 * $i++);
		my $out = catfile($self->{music}, $t->{file});
		my @tags = map { ('-T', "$_->[0]=$_->[1]") } grep { defined $_->[1] }
			(['ARTIST', $t->{artist}], ['ALBUM', $t->{album}], ['TITLE', $t->{title}], ['TRACKNUMBER', $t->{track}], ['GENRE', $t->{genre}], ['DATE', $t->{date}]);
		system('flac', '--silent', '--force', '-o', $out, @tags, $wav) == 0 or die "flac failed for $out\n";
		unlink $wav;
	}
	return scalar @$tracks;
}

sub installPlugin {
	my ($self, $zip) = @_;
	my $dl = catdir($self->{cache}, 'DownloadedPlugins');
	make_path($dl, catdir($self->{prefs}, 'plugin'));
	system('cp', $zip, catfile($dl, 'AudioTimeMachine.zip')) == 0 or die "can't copy $zip\n";
	open(my $fh, '>', catfile($self->{prefs}, 'plugin', 'state.prefs')) or die $!;
	print $fh "---\n_version: 1\nAudioTimeMachine: needs-install\n";
	close $fh;
}

sub start {
	my $self = shift;
	my @args = ($^X, catfile($self->{src}, 'slimserver.pl'), '--prefsdir', $self->{prefs}, '--cachedir', $self->{cache}, '--logdir', $self->{logs},
		'--httpport', $self->{port}, '--httpaddr', '127.0.0.1', '--norestart', '--nosb1slimp3sync', '--charset', 'utf8',
		'--logging', 'plugin.audiotimemachine=DEBUG,server.plugins=INFO,player.source=INFO');
	my $pid = fork // die "fork: $!";
	unless ($pid) {
		chdir $self->{src};
		open(STDOUT, '>', catfile($self->{logs}, 'stdout.log'));
		open(STDERR, '>&', \*STDOUT);
		exec @args or POSIX::_exit(127);
	}
	$self->{pid} = $pid;
	return $self->waitFor(180, 'Lyrion answering', sub { $self->_alive or die "Lyrion ended at start\n"; $self->rpc(undef, 'serverstatus', 0, 0) });
}

sub _alive { my $self = shift; $self->{pid} && waitpid($self->{pid}, POSIX::WNOHANG()) == 0 }

sub player {
	my ($self, $mac) = @_;
	my $pid = fork // die "fork: $!";
	unless ($pid) {
		open(STDOUT, '>', '/dev/null');
		open(STDERR, '>', catfile($self->{logs}, 'squeezelite.log'));
		exec('squeezelite', '-s', '127.0.0.1', '-o', '-', '-n', 'atm-ci', '-m', $mac) or POSIX::_exit(127);
	}
	push @{ $self->{children} }, $pid;
	return $self->waitFor(60, "player $mac", sub {
		my $r = $self->rpc(undef, 'players', 0, 20) or return 0;
		grep { lc($_->{playerid} // '') eq lc $mac } @{ $r->{players_loop} || [] };
	});
}

sub stop {
	my $self = shift;
	kill 'TERM', @{ $self->{children} || [] };
	waitpid($_, 0) for @{ delete $self->{children} || [] };
	return 1 unless $self->{pid};
	$self->rpc(undef, 'stopserver');
	my $ended = $self->waitFor(60, 'Lyrion stopping', sub { !$self->_alive });
	unless ($ended) { kill 'TERM', $self->{pid}; sleep 5; kill 'KILL', $self->{pid} if $self->_alive; waitpid($self->{pid}, 0) }
	delete $self->{pid};
	return $ended ? 1 : 0;
}

sub DESTROY { my $self = shift; local $@; eval { $self->stop } if $self->{pid} || $self->{children} }

sub rpc {
	my ($self, $player, @cmd) = @_;
	my $res = $self->{http}->post("http://127.0.0.1:$self->{port}/jsonrpc.js", {
		headers => { 'Content-Type' => 'application/json' },
		content => $json->encode({ id => 1, method => 'slim.request', params => [ $player // '', \@cmd ] }) });
	my $d = $res->{success} ? eval { $json->decode($res->{content}) } : undef;
	return $d->{result} if ref $d eq 'HASH' && ref $d->{result} eq 'HASH';
	print STDERR "# rpc @cmd: $res->{status} $res->{reason}" . ($res->{status} == 599 ? ": $res->{content}" : "\n");
	return undef;
}

sub waitFor {
	my ($self, $secs, $what, $cb) = @_;
	my $until = Time::HiRes::time() + $secs;
	while (Time::HiRes::time() < $until) {
		my $r = $cb->();
		return $r if $r;
		Time::HiRes::sleep(0.5);
	}
	$self->{timedOut} = $what;
	return undef;
}

sub get { my ($self, $path) = @_; $self->{http}->get("http://127.0.0.1:$self->{port}$path") }

sub post {
	my ($self, $path, $form) = @_;
	return $self->{http}->post_form("http://127.0.0.1:$self->{port}$path", $form);
}

sub log {
	my $self = shift;
	open(my $fh, '<:encoding(UTF-8)', catfile($self->{logs}, 'server.log')) or return ();
	my @l = <$fh>;
	close $fh;
	return @l;
}

sub stdout {
	my $self = shift;
	open(my $fh, '<', catfile($self->{logs}, 'stdout.log')) or return ();
	my @l = <$fh>;
	return @l;
}

1;

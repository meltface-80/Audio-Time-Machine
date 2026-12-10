package Plugins::AudioTimeMachine::EraHandler;

# WHAT LYRION STREAMS AN ERA-SOUND TRACK WITH (EXPERIMENTAL; spec v1 §5.2). Once ProtocolHandler's getNextTrack has
# given Lyrion the library file of a timemachine://track/<id>?dsp=<profile>, it hands the song to this: Lyrion's own
# file handler, but for the format (formatOverride: tmam, tmfm or tmvy), which custom-convert.conf streams through
# SoX's filters. It is not the shortcut handler, as Lyrion gives a song whose handler can overridePlayback to that and
# streams nothing itself (StreamingController::_Stream). A seek is SoX's: Lyrion has the command start the file at the
# time asked (custom-convert.conf's START, SoX's trim), as its own SoX rules do.
#   formatOverride($song)   the era sound's format, from the playlist's URL (song->_track)
#   canSeek, canTranscodeSeek   yes: Lyrion seeks by starting SoX where asked

use strict;
use warnings;
use base qw(Slim::Player::Protocols::File);

sub formatOverride {
	my ($class, $song) = @_;
	my (undef, $dsp) = Plugins::AudioTimeMachine::ProtocolHandler::trackOf(eval { $song->_track->url });
	return $dsp ? $Plugins::AudioTimeMachine::ProtocolHandler::DSP{$dsp} : Slim::Music::Info::contentType($song->currentTrack);
}

sub canSeek { 1 }
sub canTranscodeSeek { 1 }

1;

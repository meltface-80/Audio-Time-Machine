use strict;
use warnings;
use Test::More;
use FindBin;

# The icon Material draws in its own colours: Material recolours an icon's SVG by replacing "#000" in it
# (MaterialSkin/Plugin.pm, s/#000/$colour/g), so every shape names its colour as #000; a shape that names none stays
# black. The PNG beside it (audiotimemachine_svg.png) is what tells Material the SVG is there.
my $dir = "$FindBin::Bin/../AudioTimeMachine/HTML/EN/plugins/AudioTimeMachine/html/images";
open(my $fh, '<', "$dir/audiotimemachine.svg") or die "audiotimemachine.svg: $!";
my $svg = do { local $/; <$fh> };
my @shapes = $svg =~ /(<(?:path|circle|ellipse|rect|polygon|polyline|line)\b[^>]*>)/g;
ok(@shapes >= 2, 'the icon has its shapes (arrowed ring, hands)');
for my $s (@shapes) {
	ok($s =~ /\b(?:fill|stroke)="#000"/, "coloured #000, so Material recolours it: $s");
}
ok($svg !~ /#(?!000")[0-9a-fA-F]{3,6}\b/, 'no other colour in it');
ok(-f "$dir/audiotimemachine_svg.png", 'audiotimemachine_svg.png beside it');
done_testing;

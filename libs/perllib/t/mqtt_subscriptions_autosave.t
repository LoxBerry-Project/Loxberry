#!/usr/bin/perl
# MQTT subscriptions page: autosave switch, Save button and list of unsaved changes.
# Static checks only: the controls are in the template and every text they use
# exists in all five languages. The JavaScript itself is not run here.
use strict;
use warnings;
use Test::More;
use FindBin;

my $root = "$FindBin::Bin/../../..";
my $tpl  = do { local ( @ARGV, $/ ) = ("$root/templates/system/mqtt-gateway.html"); <> };

like( $tpl, qr/<input type="checkbox" id="chk_autosave" data-role="none"[^>]*\bchecked>/, 'autosave switch, on by default' );
like( $tpl, qr/<button [^>]*id="btn_save_now"[^>]*data-role="none"[^>]*style="display:none[;"]/, 'Save button, hidden at first' );
like( $tpl, qr/<details class="lb-collapsible mqttgw-group" id="unsaved_box" open style="display:none">/, 'list of unsaved changes, hidden at first' );
like( $tpl, qr/if \(!autoSave\) \{\s*(?:\/\/[^\n]*\n\s*)?var topics = [^\n]*\n\s*showSaveStatus\('unsaved'\);\s*if \(topics\) window\.scrollBy\([^\n]*\n\s*return;\s*\}/, 'without autosave a change is not saved by itself, and the clicked row stays in place' );
like( $tpl, qr/if \(isDirty && !autoSave\) \{\s*\/\/[^\n]*\n\s*e\.preventDefault\(\);/, 'leaving the page with unsaved changes asks first' );
like( $tpl, qr/if \(autoSave\) \{ clearTimeout\(saveTimer\); saveTimer = setTimeout\(doSave, 3000\); \}/, 'only autosave retries a failed save by itself' );

my @keys = qw(AUTOSAVE_LABEL AUTOSAVE_HINT SAVE_NOW SAVE_UNSAVED UNSAVED_TITLE UNSAVED_ADDED UNSAVED_REMOVED UNSAVED_CHANGED UNSAVED_MORE);
like( $tpl, qr/<TMPL_VAR MQTT\.$_>/, "template uses MQTT.$_" ) for @keys;

for my $lang (qw(en de cs es nl)) {
	open( my $fh, '<:encoding(UTF-8)', "$root/templates/system/lang/language_$lang.ini" ) or die "language_$lang.ini: $!";
	my ( $section, %mqtt ) = ('');
	while (<$fh>) {
		if (/^\[(.+)\]/) { $section = $1; next; }
		$mqtt{$1} = $2 if $section eq 'MQTT' and /^(\w+)="(.*)"\s*$/;
	}
	close $fh;
	for my $key (@keys) {
		ok( defined $mqtt{$key} && $mqtt{$key} ne '', "$lang: MQTT.$key has a text" );
		unlike( $mqtt{$key} // '', qr/'/, "$lang: MQTT.$key has no apostrophe (it is used inside a JavaScript string)" )
			if $key =~ /^(?:SAVE_UNSAVED|UNSAVED_)/;
	}
	like( $mqtt{SAVE_UNSAVED} // '', qr/%s/, "$lang: SAVE_UNSAVED has the place for the number" );
	like( $mqtt{UNSAVED_MORE} // '', qr/%s/, "$lang: UNSAVED_MORE has the place for the number" );
}

done_testing();

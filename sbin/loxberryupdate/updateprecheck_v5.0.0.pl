#!/usr/bin/perl

# Pre-check for updates to LoxBerry 5.x (issue #1629).
#
# Input parameters from loxberryupdate.pl:
# 	release: the final version update is going to (not the version of the script)
#   logfilename: The filename of LoxBerry::Log where the script can append
#   updatedir: The directory where the update resides
#   cron: If 1, the update was triggered automatically by cron
#
# loxberryupdate.pl runs only the highest pre-check that is newer than the
# installed version and not newer than the target release, before any file
# is replaced. This script is skipped for every update to 4.x. It stops an
# update to 5.x when the box does not meet the requirements in
# LoxBerry::System::Requirements (DietPi, Debian, MQTT Gateway V2, installed
# version >= 3.0). The same checks are shown in the healthcheck (check_os).

use LoxBerry::Update;
use LoxBerry::System;
use LoxBerry::JSON;

# The requirements module comes with the new release; load it from the
# update directory, because the installed libs are not replaced yet.
my $updatedir;
BEGIN {
	for (@ARGV) { $updatedir = $1 if /^updatedir=(.+)$/; }
}
use lib ( $updatedir ? "$updatedir/libs/perllib" : () );
use LoxBerry::System::Requirements;

init();

my $errors = 0;

my $gencfg = LoxBerry::JSON->new()->open( filename => "$lbsconfigdir/general.json", readonly => 1 );
my $gwversion = ( $gencfg && $gencfg->{Mqtt} ) ? $gencfg->{Mqtt}->{Gatewayversion} : undef;
my $lang = LoxBerry::System::lblanguage() eq 'de' ? 'de' : 'en';

foreach my $check ( LoxBerry::System::Requirements::lb5_requirements(
		lbversion      => LoxBerry::System::lbversion(),
		gatewayversion => $gwversion,
	) ) {
	if ( $check->{ok} ) {
		LOGOK "Requirement $check->{id} for LoxBerry 5 fulfilled ($check->{value}).";
		next;
	}
	LOGCRIT "Requirement $check->{id} for LoxBerry 5 NOT fulfilled ($check->{value}): $check->{en}";
	notify( 'updates', 'update', $check->{$lang}, 'Error' );
	$errors++;
}

# Exit with 1 if errors occurrred and stop installation
exit( $errors ? 1 : 0 );

#!/usr/bin/env perl
# Offline tests for LoxBerry::System::Requirements (LoxBerry 5 pre-check, #1629).
use strict;
use warnings;
use Test::More;
use FindBin;
use File::Spec;
use File::Temp qw(tempdir);
use File::Path qw(make_path);

use lib File::Spec->catdir( $FindBin::Bin, '..' );
use LoxBerry::System::Requirements;

# Build a fake root with the given files
sub fakeroot {
	my (%files) = @_;
	my $root = tempdir( CLEANUP => 1 );
	for my $path ( keys %files ) {
		my $full = "$root/$path";
		( my $dir = $full ) =~ s{/[^/]+$}{};
		make_path($dir);
		open( my $fh, '>', $full ) or die "$full: $!";
		print $fh $files{$path};
		close $fh;
	}
	return $root;
}

my $TRIXIE   = qq{PRETTY_NAME="Debian GNU/Linux 13 (trixie)"\nNAME="Debian GNU/Linux"\nVERSION_ID="13"\nVERSION_CODENAME=trixie\nID=debian\n};
my $BOOKWORM = qq{PRETTY_NAME="Debian GNU/Linux 12 (bookworm)"\nVERSION_ID="12"\nVERSION_CODENAME=bookworm\nID=debian\n};
my $BULLSEYE = qq{PRETTY_NAME="Raspbian GNU/Linux 11 (bullseye)"\nVERSION_ID="11"\nVERSION_CODENAME=bullseye\nID=raspbian\n};
my $DIETPI   = "G_DIETPI_VERSION_CORE=9\nG_DIETPI_VERSION_SUB=20\nG_DIETPI_VERSION_RC=1\nG_GITBRANCH='master'\n";

sub byid { my %h = map { $_->{id} => $_ } @_; return \%h; }

subtest 'os-release parsing' => sub {
	my $os = LoxBerry::System::Requirements::os_release( fakeroot( 'etc/os-release' => $TRIXIE ) );
	is( $os->{PRETTY_NAME}, 'Debian GNU/Linux 13 (trixie)', 'quoted value' );
	is( $os->{VERSION_CODENAME}, 'trixie', 'unquoted value' );
	is_deeply( LoxBerry::System::Requirements::os_release( fakeroot() ), {}, 'missing file gives empty hash' );
};

subtest 'Debian major version' => sub {
	is( LoxBerry::System::Requirements::debian_major( fakeroot( 'etc/os-release' => $TRIXIE ) ), 13, 'from VERSION_ID' );
	is( LoxBerry::System::Requirements::debian_major( fakeroot( 'etc/os-release' => "VERSION_CODENAME=bookworm\n" ) ), 12, 'from codename' );
	is( LoxBerry::System::Requirements::debian_major( fakeroot( 'etc/debian_version' => "12.8\n" ) ), 12, 'from /etc/debian_version' );
	is( LoxBerry::System::Requirements::debian_major( fakeroot( 'etc/debian_version' => "trixie/sid\n" ) ), 13, 'testing codename in /etc/debian_version' );
	is( LoxBerry::System::Requirements::debian_major( fakeroot() ), undef, 'unknown' );
};

subtest 'DietPi version' => sub {
	is( LoxBerry::System::Requirements::dietpi_version( fakeroot( 'boot/dietpi/.version' => $DIETPI ) ), '9.20', 'core.sub' );
	is( LoxBerry::System::Requirements::dietpi_version( fakeroot( 'boot/dietpi/.version' => "x\n" ) ), 'unknown', 'file without version' );
	is( LoxBerry::System::Requirements::dietpi_version( fakeroot() ), undef, 'no DietPi' );
};

subtest 'LoxBerry 4 on DietPi/Trixie with Gateway V2 meets all requirements' => sub {
	my $root = fakeroot( 'etc/os-release' => $TRIXIE, 'boot/dietpi/.version' => $DIETPI );
	my @r = LoxBerry::System::Requirements::lb5_requirements( root => $root, lbversion => '4.0.1.8', gatewayversion => 2 );
	is( scalar @r, 4, 'four checks' );
	ok( ( !grep { !$_->{ok} } @r ), 'all ok' );
	ok( ( !grep { !$_->{en} || !$_->{de} } @r ), 'every check has an English and a German message' );
};

subtest 'Bookworm is the minimum' => sub {
	my $r = byid( LoxBerry::System::Requirements::lb5_requirements(
		root => fakeroot( 'etc/os-release' => $BOOKWORM, 'boot/dietpi/.version' => $DIETPI ),
		lbversion => '4.0.0', gatewayversion => 2 ) );
	ok( $r->{debian}{ok}, 'Debian 12 accepted' );
	is( $r->{debian}{value}, '12 (bookworm)', 'value shows version and codename' );
};

subtest 'old Raspbian box fails DietPi and Debian' => sub {
	my $r = byid( LoxBerry::System::Requirements::lb5_requirements(
		root => fakeroot( 'etc/os-release' => $BULLSEYE ), lbversion => '3.0.1.3', gatewayversion => 2 ) );
	ok( !$r->{dietpi}{ok}, 'no DietPi' );
	ok( !$r->{debian}{ok}, 'Debian 11 rejected' );
	ok( $r->{lbversion}{ok}, '3.0.1.3 is new enough' );
};

subtest 'MQTT Gateway V1 blocks the update' => sub {
	my $root = fakeroot( 'etc/os-release' => $TRIXIE, 'boot/dietpi/.version' => $DIETPI );
	for my $gw ( 1, '1', undef, '' ) {
		my $r = byid( LoxBerry::System::Requirements::lb5_requirements( root => $root, lbversion => '4.0.1.8', gatewayversion => $gw ) );
		ok( !$r->{mqttgateway}{ok}, 'Gatewayversion ' . ( defined $gw ? "'$gw'" : 'undef' ) . ' counts as V1' );
	}
};

subtest 'installed version below 3.0 is rejected' => sub {
	my $root = fakeroot( 'etc/os-release' => $TRIXIE, 'boot/dietpi/.version' => $DIETPI );
	for ( [ '2.2.1.3', 0 ], [ '2.999', 0 ], [ '3.0.0', 1 ], [ 'v3.0.1.3', 1 ], [ '4.0.1.8', 1 ], [ undef, 0 ], [ 'garbage', 0 ] ) {
		my ( $v, $want ) = @$_;
		my $r = byid( LoxBerry::System::Requirements::lb5_requirements( root => $root, lbversion => $v, gatewayversion => 2 ) );
		is( $r->{lbversion}{ok}, $want, 'lbversion ' . ( $v // 'undef' ) );
	}
};

done_testing();

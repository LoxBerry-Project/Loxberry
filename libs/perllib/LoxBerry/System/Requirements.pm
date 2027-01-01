package LoxBerry::System::Requirements;

# Requirements of LoxBerry 5 (issue #1629). Used by the update pre-check
# sbin/loxberryupdate/updateprecheck_v5.0.0.pl (blocks the update) and by
# check_os in sbin/healthcheck.pl (shows the state months in advance).
#
# Pure functions without LoxBerry dependencies, so they can be tested
# offline (libs/perllib/t/system_requirements.t). All file paths are
# relative to an optional root directory for the tests.

use strict;
use warnings;
use version;

our $VERSION = "5.0.0.1";

# Minimum Debian major version for LoxBerry 5 (12 = Bookworm, 13 = Trixie)
our $MIN_DEBIAN = 12;
# Oldest installed LoxBerry version that may update to 5.x directly. Older
# boxes must update to the last 3.x release first (update_v3.0.0.pl switches
# them to Bullseye); only the highest matching pre-check runs, so this one
# has to enforce that as well.
our $MIN_LBVERSION = '3.0.0';

my %CODENAME = ( stretch => 9, buster => 10, bullseye => 11, bookworm => 12, trixie => 13, forky => 14 );

sub _read {
	my ($file) = @_;
	open( my $fh, '<', $file ) or return undef;
	local $/;
	my $data = <$fh>;
	close $fh;
	return $data;
}

# /etc/os-release as hash (ID, VERSION_ID, VERSION_CODENAME, PRETTY_NAME, ...)
sub os_release {
	my ($root) = @_;
	$root //= '';
	my $data = _read("$root/etc/os-release") // _read("$root/usr/lib/os-release") // '';
	my %os;
	for my $line ( split /\n/, $data ) {
		next unless $line =~ /^([A-Z0-9_]+)=(.*)$/;
		my ( $key, $value ) = ( $1, $2 );
		$value =~ s/^"(.*)"$/$1/;
		$value =~ s/^'(.*)'$/$1/;
		$os{$key} = $value;
	}
	return \%os;
}

# Debian major version as number, or undef. Uses VERSION_ID, then the
# codename, then /etc/debian_version ("12.8" or "trixie/sid").
sub debian_major {
	my ($root) = @_;
	$root //= '';
	my $os = os_release($root);
	return $1 + 0 if ( $os->{VERSION_ID} // '' ) =~ /^(\d+)/;
	my $codename = lc( $os->{VERSION_CODENAME} // '' );
	return $CODENAME{$codename} if $CODENAME{$codename};
	my $dv = _read("$root/etc/debian_version") // '';
	return $1 + 0 if $dv =~ /^(\d+)/;
	return $CODENAME{ lc $1 } if $dv =~ /^([a-z]+)/i && $CODENAME{ lc $1 };
	return undef;
}

# DietPi version as "9.20" or undef when this is no DietPi system
sub dietpi_version {
	my ($root) = @_;
	$root //= '';
	my $data = _read("$root/boot/dietpi/.version");
	return undef unless defined $data;
	my %v = $data =~ /^G_DIETPI_VERSION_(CORE|SUB|RC)=['"]?(-?\d+)/mg;
	return 'unknown' unless defined $v{CORE};
	return "$v{CORE}." . ( $v{SUB} // 0 );
}

sub _version_ok {
	my ( $have, $min ) = @_;
	return 0 unless defined $have && $have ne '';
	( my $h = lc $have ) =~ s/^v//;
	return 0 unless version::is_lax("v$h");
	return version->parse("v$h") >= version->parse("v$min") ? 1 : 0;
}

# List of checks for LoxBerry 5. Options:
#   root           root directory (tests only, default '/')
#   lbversion      installed LoxBerry version, e.g. "4.0.1.8"
#   gatewayversion Mqtt.Gatewayversion from general.json (missing = 1)
# Returns a list of hashes { id, ok, value, en, de }; en/de are the
# messages shown when ok is 0.
sub lb5_requirements {
	my (%opt) = @_;
	my $root = $opt{root} // '';
	my @checks;

	my $dietpi = dietpi_version($root);
	push @checks, {
		id    => 'dietpi',
		ok    => defined $dietpi ? 1 : 0,
		value => $dietpi // 'no',
		en    => 'LoxBerry 5 requires DietPi as base system. Please set up a new LoxBerry with the current image and restore your backup.',
		de    => 'LoxBerry 5 setzt DietPi als Basissystem voraus. Bitte eine neue LoxBerry mit dem aktuellen Image aufsetzen und das Backup zurückspielen.',
	};

	my $debian = debian_major($root);
	my $os     = os_release($root);
	push @checks, {
		id    => 'debian',
		ok    => ( defined $debian && $debian >= $MIN_DEBIAN ) ? 1 : 0,
		value => defined $debian ? "$debian" . ( $os->{VERSION_CODENAME} ? " ($os->{VERSION_CODENAME})" : '' ) : 'unknown',
		en    => "LoxBerry 5 requires Debian $MIN_DEBIAN or newer. Please set up a new LoxBerry with the current image and restore your backup.",
		de    => "LoxBerry 5 setzt Debian $MIN_DEBIAN oder neuer voraus. Bitte eine neue LoxBerry mit dem aktuellen Image aufsetzen und das Backup zurückspielen.",
	};

	my $gw = $opt{gatewayversion};
	$gw = 1 unless defined $gw && $gw ne '';
	push @checks, {
		id    => 'mqttgateway',
		ok    => "$gw" eq '1' ? 0 : 1,
		value => "V$gw",
		en    => 'MQTT Gateway V1 is still active. LoxBerry 5 only has Gateway V2. Please run the migration assistant in MQTT Gateway first.',
		de    => 'MQTT-Gateway V1 ist noch aktiv. LoxBerry 5 hat nur noch Gateway V2. Bitte vorher den Migrationsassistenten im MQTT-Gateway durchlaufen.',
	};

	push @checks, {
		id    => 'lbversion',
		ok    => _version_ok( $opt{lbversion}, $MIN_LBVERSION ),
		value => $opt{lbversion} // 'unknown',
		en    => "LoxBerry $MIN_LBVERSION or newer is required. Please update to the latest 3.x release first.",
		de    => "LoxBerry $MIN_LBVERSION oder neuer ist nötig. Bitte zuerst auf das letzte 3.x-Release aktualisieren.",
	};

	return @checks;
}

1;

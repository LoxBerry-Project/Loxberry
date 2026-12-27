#!/usr/bin/env perl
# Debian detection in LoxBerry::Update (#1661): Debian major version from
# /etc/os-release and Debian mirrors from sources.list and debian.sources.
use strict;
use warnings;
use Test::More;
use FindBin;
use File::Spec;
use File::Path qw(make_path);
use File::Temp qw(tempdir);

BEGIN {
	$ENV{LBHOMEDIR} ||= '/tmp/loxberry_pm_test_home';
}

# LoxBerry/ lives beside t/ under libs/perllib/
use lib File::Spec->catdir( $FindBin::Bin, '..' );
use LoxBerry::Update;

# Fake root with the given files (path relative to the root => content)
sub fakeroot {
	my (%files) = @_;
	my $root = tempdir( CLEANUP => 1 );
	while ( my ( $path, $content ) = each %files ) {
		my $file = "$root/$path";
		( my $dir = $file ) =~ s{/[^/]+$}{};
		make_path($dir);
		open( my $fh, '>', $file ) or die "$file: $!";
		print $fh $content;
		close($fh);
	}
	return $root;
}

subtest 'debian_major' => sub {
	my $root = fakeroot(
		'etc/os-release'    => qq{PRETTY_NAME="Debian GNU/Linux 13 (trixie)"\nNAME="Debian GNU/Linux"\nVERSION_ID="13"\nVERSION_CODENAME=trixie\nID=debian\n},
		'etc/debian_version' => "13.2\n",
	);
	is( LoxBerry::Update::debian_major($root), 13, 'Trixie: VERSION_ID' );

	$root = fakeroot(
		'etc/os-release'    => qq{PRETTY_NAME="Raspbian GNU/Linux 12 (bookworm)"\nVERSION_ID='12'\nVERSION_CODENAME=bookworm\nID=raspbian\n},
	);
	is( LoxBerry::Update::debian_major($root), 12, 'Raspberry Pi OS: VERSION_ID in single quotes' );

	$root = fakeroot(
		'etc/os-release'    => qq{PRETTY_NAME="Debian GNU/Linux forky/sid"\nNAME="Debian GNU/Linux"\nVERSION_CODENAME=forky\nID=debian\n},
		'etc/debian_version' => "forky/sid\n",
	);
	is( LoxBerry::Update::debian_major($root), 14, 'Forky testing: no VERSION_ID, codename' );

	$root = fakeroot( 'usr/lib/os-release' => qq{VERSION_ID="12"\n} );
	is( LoxBerry::Update::debian_major($root), 12, '/usr/lib/os-release when /etc/os-release is missing' );

	$root = fakeroot( 'etc/debian_version' => "11.11\n" );
	is( LoxBerry::Update::debian_major($root), 11, 'only /etc/debian_version with a number' );

	$root = fakeroot( 'etc/debian_version' => "forky/sid\n" );
	is( LoxBerry::Update::debian_major($root), 14, 'only /etc/debian_version with a codename' );

	$root = fakeroot( 'etc/hostname' => "loxberry\n" );
	is( LoxBerry::Update::debian_major($root), undef, 'nothing to read: undef' );
};

subtest 'apt_debian_mirrors' => sub {
	my $root = fakeroot(
		'etc/apt/sources.list' => <<'EOF',
# deb http://commented.example.org/debian trixie main
deb http://ftp.at.debian.org/debian bookworm main contrib
deb [arch=arm64 signed-by=/usr/share/keyrings/x.gpg] https://Mirror.Example.NET:8080/debian bookworm main
deb-src http://src.example.org/debian bookworm main
EOF
	);
	is_deeply( [ LoxBerry::Update::apt_debian_mirrors($root) ],
		[ 'ftp.at.debian.org', 'mirror.example.net', 'src.example.org' ],
		'one-line format, options and port, comment ignored' );

	$root = fakeroot(
		'etc/apt/sources.list.d/debian.sources' => <<'EOF',
Types: deb
URIs: http://debian.mirror.example.at/debian/ http://second.example.at/debian
Suites: trixie trixie-updates
Components: main contrib non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.pgp

# security updates
Types: deb
URIs:
 http://security.debian.org/debian-security
 https://continued.example.org/debian-security
Suites: trixie-security
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.pgp
X-Note: http://not-a-mirror.example.org/
EOF
	);
	is_deeply( [ LoxBerry::Update::apt_debian_mirrors($root) ],
		[ 'continued.example.org', 'debian.mirror.example.at', 'second.example.at', 'security.debian.org' ],
		'deb822: several URIs, continuation lines, other fields ignored' );

	$root = fakeroot(
		'etc/apt/sources.list'                  => "deb http://one.example.org/debian trixie main\n",
		'etc/apt/sources.list.d/debian.sources' => "Types: deb\nURIs: http://two.example.org/debian\nSuites: trixie\n",
		'etc/apt/sources.list.d/other.sources'  => "Types: deb\nURIs: http://plugin.example.org/repo\nSuites: trixie\n",
	);
	is_deeply( [ LoxBerry::Update::apt_debian_mirrors($root) ],
		[ 'one.example.org', 'two.example.org' ],
		'both files; other .sources files are not Debian mirrors' );

	$root = fakeroot( 'etc/hostname' => "loxberry\n" );
	is_deeply( [ LoxBerry::Update::apt_debian_mirrors($root) ], [], 'no sources: empty' );
};

done_testing();

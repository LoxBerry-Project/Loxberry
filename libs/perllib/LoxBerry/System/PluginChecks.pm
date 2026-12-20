package LoxBerry::System::PluginChecks;

# Checks the plugin installer (sbin/plugininstall.pl) runs on the files of a
# plugin archive. Pure functions without LoxBerry dependencies, so they can
# be tested offline (libs/perllib/t/plugin_checks.t).

use strict;
use warnings;

our $VERSION = "4.0.0.1";

# SysV init usage that stops working with Debian 14 (Forky): its systemd
# drops systemd-sysv-generator, systemd-sysv-install and rc-local.service,
# so scripts in /etc/init.d and /etc/rc.local are no longer started (#1661).
our @SYSV_PATTERNS = (
	[ '/etc/init.d'  => qr{/etc/init\.d/} ],
	[ 'update-rc.d'  => qr{\bupdate-rc\.d\b} ],
	[ 'insserv'      => qr{\binsserv\b} ],
	[ 'rc.local'     => qr{/etc/rc\.local\b|\brc-local(?:\.service)?\b} ],
);

# Finds SysV init usage in the given text files.
# Parameters: reference to a list of file names, optional base folder that
# is removed from the reported names.
# Returns a list of hashes { file, line, what, text }, sorted by file and line.
# Comment lines (#, //, ;, *) are skipped.
sub sysv_usage
{
	my ( $files, $basedir ) = @_;
	my @hits;
	foreach my $file ( sort @{ $files // [] } ) {
		open( my $fh, '<', $file ) or next;
		my $name = $file;
		if ( defined $basedir && $basedir ne '' ) {
			( my $base = $basedir ) =~ s{/+$}{};
			$name = substr( $file, length($base) + 1 ) if ( index( $file, "$base/" ) == 0 );
		}
		while ( my $line = <$fh> ) {
			next if ( $line =~ m{^\s*(?:#|//|;|\*)} );
			foreach my $pattern (@SYSV_PATTERNS) {
				my ( $what, $re ) = @$pattern;
				next unless ( $line =~ $re );
				( my $text = $line ) =~ s/^\s+|\s+$//g;
				$text = substr( $text, 0, 117 ) . '...' if ( length($text) > 120 );
				push( @hits, { file => $name, line => $., what => $what, text => $text } );
				last;
			}
		}
		close($fh);
	}
	return @hits;
}

1;

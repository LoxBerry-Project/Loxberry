package LoxBerry::System::PluginChecks;

# Checks the plugin installer (sbin/plugininstall.pl) runs on the files of a
# plugin archive. Pure functions without LoxBerry dependencies, so they can
# be tested offline (libs/perllib/t/plugin_checks.t).

use strict;
use warnings;

our $VERSION = "4.0.0.2";

# SysV init usage that stops working with Debian 14 (Forky): its systemd
# drops systemd-sysv-generator, systemd-sysv-install and rc-local.service,
# so scripts in /etc/init.d and /etc/rc.local are no longer started (#1661).
our @SYSV_PATTERNS = (
	[ '/etc/init.d'  => qr{/etc/init\.d(?![\w-]|\.\w)} ],
	[ 'update-rc.d'  => qr{\bupdate-rc\.d\b} ],
	[ 'insserv'      => qr{\binsserv\b} ],
	[ 'rc.local'     => qr{/etc/rc\.local\b|\brc-local(?:\.service)?\b} ],
);

# Commands that only remove a SysV script are clean-up, not usage
# (the same goes for disabling its autostart).
our @SYSV_REMOVALS = (
	qr{(?<![\w-])rm(?:\s+[^\s;&|<>]+)+},
	qr{\bupdate-rc\.d\b[^;&|]*?\s+(?:remove|disable)(?![\w-])},
	qr{\binsserv\b(?:\s+-[\w-]+)*?\s+(?:-[a-z]*r[a-z]*|--remove)(?![\w-])[^;&|]*},
);

# Documentation is not executed.
our $SYSV_DOCFILES = qr{\.(?:md|markdown|rst|txt|html?|log)$|(?:^|/)(?:README|CHANGELOG)$}i;

# Finds SysV init usage in the given text files.
# Parameters: reference to a list of file names, optional base folder that
# is removed from the reported names.
# Returns a list of hashes { file, line, what, text }, sorted by file and line.
# Documentation files, comment lines (#, //, ;, *) and removal commands are
# skipped. A leading "*)" or "*|" is a shell case branch, not a comment.
sub sysv_usage
{
	my ( $files, $basedir ) = @_;
	my @hits;
	foreach my $file ( sort @{ $files // [] } ) {
		next if ( $file =~ $SYSV_DOCFILES );
		open( my $fh, '<', $file ) or next;
		my $name = $file;
		if ( defined $basedir && $basedir ne '' ) {
			( my $base = $basedir ) =~ s{/+$}{};
			$name = substr( $file, length($base) + 1 ) if ( index( $file, "$base/" ) == 0 );
		}
		while ( my $line = <$fh> ) {
			next if ( $line =~ m{^\s*(?:#|//|;|\*(?![)|]))} );
			my $code = $line;
			$code =~ s/$_//g foreach (@SYSV_REMOVALS);
			foreach my $pattern (@SYSV_PATTERNS) {
				my ( $what, $re ) = @$pattern;
				next unless ( $code =~ $re );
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

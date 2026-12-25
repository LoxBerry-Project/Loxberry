#!/usr/bin/env perl
# SysV init check of the plugin installer (#1661)
use strict;
use warnings;
use Test::More;
use FindBin;
use File::Spec;
use File::Path qw(make_path);
use File::Temp qw(tempdir);

# LoxBerry/ lives beside t/ under libs/perllib/
use lib File::Spec->catdir( $FindBin::Bin, '..' );
use LoxBerry::System::PluginChecks;

my $dir = tempdir( CLEANUP => 1 );

sub put {
	my ( $path, $content ) = @_;
	my $file = "$dir/$path";
	( my $folder = $file ) =~ s{/[^/]+$}{};
	make_path($folder);
	open( my $fh, '>', $file ) or die "$file: $!";
	print $fh $content;
	close($fh);
	return $file;
}

my @files = (
	put( 'postroot.sh', <<'EOF' ),
#!/bin/bash
# old way, kept as comment: update-rc.d myplugin defaults
cp $LBPCONFIG/myplugin/init /etc/init.d/myplugin
chmod +x /etc/init.d/myplugin
update-rc.d myplugin defaults
systemctl daemon-reload
EOF
	put( 'uninstall/uninstall', <<'EOF' ),
#!/bin/sh
insserv -r myplugin
sed -i '/myplugin/d' /etc/rc.local
EOF
	put( 'webfrontend/htmlauth/index.php', <<'EOF' ),
<?php
// exec("sudo /etc/init.d/myplugin restart");
exec("sudo /bin/systemctl restart myplugin");
 * Old docs: /etc/init.d/foo
$x = "systemctl enable rc-local.service";
EOF
	put( 'bin/clean.pl', "#!/usr/bin/perl\nprint \"nothing to see\\n\";\nmy \$f = '/etc/init.dx';\n" ),

	# documentation is not executed
	put( 'README.md', "Copy the script to /etc/init.d/ and run update-rc.d.\n" ),
	put( 'README', "insserv myplugin\n" ),
	put( 'templates/help.html', "<p>See /etc/init.d/myplugin</p>\n" ),

	# only removing an old SysV script is clean-up; the last three lines are not
	put( 'uninstall/cleanup.sh', <<'EOF' ),
#!/bin/sh
rm -f /etc/init.d/myplugin
sudo rm "/etc/init.d/myplugin" /etc/rc.local 2>/dev/null
update-rc.d -f myplugin remove
insserv -f --remove myplugin
rm -f /etc/init.d/myplugin && cp new /etc/init.d/myplugin
update-rc.d remove-me defaults
insserv --force myplugin
update-rc.d myplugin disable
EOF

	# no trailing slash, and a case branch is not a comment
	put( 'postinstall', <<'EOF' ),
#!/bin/sh
cp myplugin /etc/init.d
case "$1" in
	*) /etc/init.d/myplugin restart ;;
	*|reload) insserv myplugin ;;
esac
 */
EOF
);

my @hits = LoxBerry::System::PluginChecks::sysv_usage( \@files, "$dir/" );

is_deeply(
	[ map { "$_->{file}:$_->{line} $_->{what}" } @hits ],
	[
		'postinstall:2 /etc/init.d',
		'postinstall:4 /etc/init.d',
		'postinstall:5 insserv',
		'postroot.sh:3 /etc/init.d',
		'postroot.sh:4 /etc/init.d',
		'postroot.sh:5 update-rc.d',
		'uninstall/cleanup.sh:6 /etc/init.d',
		'uninstall/cleanup.sh:7 update-rc.d',
		'uninstall/cleanup.sh:8 insserv',
		'uninstall/uninstall:3 rc.local',
		'webfrontend/htmlauth/index.php:5 rc.local',
	],
	'finds init.d, update-rc.d, insserv and rc.local; skips comments, documentation, removals, systemctl and look-alikes'
);

is( $hits[3]{text}, 'cp $LBPCONFIG/myplugin/init /etc/init.d/myplugin', 'reports the trimmed line' );
is( $hits[6]{text}, 'rm -f /etc/init.d/myplugin && cp new /etc/init.d/myplugin', 'a line that removes and installs is reported in full' );

my $long = put( 'long.sh', ( 'x' x 200 ) . " /etc/init.d/foo\n" );
my ($hit) = LoxBerry::System::PluginChecks::sysv_usage( [$long], $dir );
is( length( $hit->{text} ), 120, 'long lines are shortened to 120 characters' );
is( $hit->{file}, 'long.sh', 'base folder without trailing slash' );

is_deeply( [ LoxBerry::System::PluginChecks::sysv_usage( [ "$dir/missing" ] ) ], [], 'missing file: no hits' );
is_deeply( [ LoxBerry::System::PluginChecks::sysv_usage( [] ) ], [], 'no files: no hits' );
is_deeply( [ LoxBerry::System::PluginChecks::sysv_usage(undef) ], [], 'undef: no hits' );

done_testing();

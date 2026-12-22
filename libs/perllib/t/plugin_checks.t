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
);

my @hits = LoxBerry::System::PluginChecks::sysv_usage( \@files, "$dir/" );

is_deeply(
	[ map { "$_->{file}:$_->{line} $_->{what}" } @hits ],
	[
		'postroot.sh:3 /etc/init.d',
		'postroot.sh:4 /etc/init.d',
		'postroot.sh:5 update-rc.d',
		'uninstall/uninstall:2 insserv',
		'uninstall/uninstall:3 rc.local',
		'webfrontend/htmlauth/index.php:5 rc.local',
	],
	'finds init.d, update-rc.d, insserv and rc.local; skips comments, systemctl and look-alikes'
);

is( $hits[0]{text}, 'cp $LBPCONFIG/myplugin/init /etc/init.d/myplugin', 'reports the trimmed line' );

my $long = put( 'long.sh', ( 'x' x 200 ) . " /etc/init.d/foo\n" );
my ($hit) = LoxBerry::System::PluginChecks::sysv_usage( [$long], $dir );
is( length( $hit->{text} ), 120, 'long lines are shortened to 120 characters' );
is( $hit->{file}, 'long.sh', 'base folder without trailing slash' );

is_deeply( [ LoxBerry::System::PluginChecks::sysv_usage( [ "$dir/missing" ] ) ], [], 'missing file: no hits' );
is_deeply( [ LoxBerry::System::PluginChecks::sysv_usage( [] ) ], [], 'no files: no hits' );
is_deeply( [ LoxBerry::System::PluginChecks::sysv_usage(undef) ], [], 'undef: no hits' );

done_testing();

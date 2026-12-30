#!/usr/bin/env perl
# LoxBerry::Log::get_notifications_html(): works without LoxBerry::Web, shows the requested type
use strict;
use warnings;
use Test::More;
use Cwd qw(abs_path);
use FindBin;
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);

eval { require DBD::SQLite; require HTML::Template; 1 } or plan skip_all => "DBD::SQLite and HTML::Template needed";

my $repo = abs_path("$FindBin::Bin/../../..");
my $home = abs_path( tempdir( CLEANUP => 1 ) );
make_path( map { "$home/$_" } qw(config/system data/system log/system_tmpfs templates) );
copy( "$repo/config/system/general.json.default", "$home/config/system/general.json" ) or die "general.json: $!";
symlink( "$repo/templates/system", "$home/templates/system" ) or die "templates/system: $!";
open( my $fh, '>', "$home/data/system/plugindatabase.json" ) or die $!;
print $fh '{"plugins":{}}';
close($fh);

# Every call runs in its own process, only with LoxBerry::Log
sub run {
	my ($code) = @_;
	open( my $script, '>', "$home/run.pl" ) or die $!;
	print $script "use LoxBerry::System; use LoxBerry::Log;\n$code\nprint \"\\nEND\\n\";\n";
	close($script);
	local $ENV{LBHOMEDIR} = $home;
	my $out = qx("$^X" "-I$repo/libs/perllib" "$home/run.pl" 2>&1);
	like( $out, qr/^END$/m, 'script runs to its end' ) or diag($out);
	return $out;
}

# Which of the test messages are in the block, or "nothing" without a block
sub shown {
	my ($args) = @_;
	my $out = run("print LoxBerry::Log::get_notifications_html($args) // '';");
	return 'nothing' if $out !~ /id="notificationBlock"/;
	return join( ',', sort $out =~ /(TEXT-(?:ERROR|INFO|OTHER))/g );
}

run( q{notify('demo', 'both', 'TEXT-ERROR', 1); notify('demo', 'both', 'TEXT-INFO');}
	. q{notify('demo', 'infoonly', 'TEXT-OTHER');} );

is( shown("'demo', 'both'"),              'TEXT-ERROR,TEXT-INFO', 'no type: both' );
is( shown("'demo', 'both', 'all'"),       'TEXT-ERROR,TEXT-INFO', 'type all: both' );
is( shown("'demo', 'both', '$_'"),        'TEXT-ERROR',           "type $_: only errors" ) for qw(2 err error errors);
is( shown("'demo', 'both', '$_'"),        'TEXT-INFO',            "type $_: only infos" ) for qw(1 inf info infos);
is( shown("'demo', 'infoonly', 'error'"), 'nothing',              'no notification of this type: nothing' );
is( shown("'demo', 'unknown'"),           'nothing',              'no notification at all: nothing' );
is( shown(''), 'TEXT-ERROR,TEXT-INFO,TEXT-OTHER', 'without a package: everything' );

# Details link: a link to this LoxBerry itself is shown as path, every other link stays as it is
sub link_shown {
	my ($link) = @_;
	my $out = run( q{my $h = LoxBerry::System::lbhostname(); my $p = LoxBerry::System::lbwebserverport() || 80; my $l = '} . $link
		. q{'; $l =~ s/HOST/$h/; $l =~ s/PORT/$p/; my $o = $p + 1; $l =~ s/OTHER/$o/;}
		. q{LoxBerry::Log::notify_ext({ PACKAGE => 'linkdemo', NAME => 'n', MESSAGE => 'TEXT-LINK', SEVERITY => 6, LINK => $l });}
		. q{my $html = LoxBerry::Log::get_notifications_html('linkdemo', 'n') // ''; LoxBerry::Log::delete_notifications('linkdemo');}
		. q{$html =~ s/\Q$h\E/HOST/g; $html =~ s/HOST:$o\b/HOST:OTHER/g; $html =~ s/HOST:$p\b/HOST:PORT/g; print "\nLINK[$1] TARGET[$2]\n" if $html =~ /btnlink"\s+href="([^"]*)" target="([^"]*)"/;} );
	return $out =~ /^(LINK\[.*)$/m ? $1 : 'no link';
}
is( link_shown('http://HOST:PORT/admin/system/healthcheck.cgi'), 'LINK[/admin/system/healthcheck.cgi] TARGET[_blank]', 'own host with port: path only' );
is( link_shown('http://HOST:PORT/admin/system/main.cgi?a=1'),    'LINK[/admin/system/main.cgi?a=1] TARGET[_blank]',  'own host: query string kept' );
is( link_shown('http://HOST:PORT'),                              'LINK[/] TARGET[_blank]',                           'own host without a path: /' );
is( link_shown('http://HOST:OTHER/x'),                           'LINK[http://HOST:OTHER/x] TARGET[_blank]',         'own host, other port: unchanged' );
is( link_shown('https://HOST/x'),                                'LINK[https://HOST/x] TARGET[_blank]',              'own host via https: unchanged' );
is( link_shown('http://HOST.example.org/x'),                     'LINK[http://HOST.example.org/x] TARGET[_blank]',   'other host starting with the own name: unchanged' );
is( link_shown('http://HOST:PORT//evil.example/x'),              'LINK[http://HOST:PORT//evil.example/x] TARGET[_blank]', 'path starting with //: unchanged' );
is( link_shown('https://wiki.loxberry.de/start'),                'LINK[https://wiki.loxberry.de/start] TARGET[_blank]', 'external link: unchanged' );
is( link_shown('/admin/plugins/x/index.cgi'),                    'LINK[/admin/plugins/x/index.cgi] TARGET[_self]',   'relative link: unchanged' );

done_testing();

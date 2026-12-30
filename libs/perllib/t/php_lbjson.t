#!/usr/bin/perl
# LBJSON (libs/phplib/loxberry_json.php): missing, empty and damaged files, new keys, writing
use strict;
use warnings;
use Test::More;
use Cwd qw(abs_path);
use FindBin;
use File::Temp qw(tempdir);

my $repo = abs_path("$FindBin::Bin/../../..");
my $php = $ENV{PHP_BIN} || 'php';
plan skip_all => 'php not found' if ( system("$php -v >/dev/null 2>&1") != 0 );

my $dir = tempdir( CLEANUP => 1 );
my $file = "$dir/test.json";
my $err;

sub put { open( my $fh, '>', $_[0] ) or die $!; print $fh $_[1]; close $fh; }
sub slurp { open( my $fh, '<', $_[0] ) or return; local $/; return <$fh> // ''; }

# Runs PHP code with $f = name of the file, returns the output and "OK" at the end
sub php {
	my ( $content, $code ) = @_;
	unlink $file;
	put( $file, $content ) if defined $content;
	put( "$dir/t.php", "<?php error_reporting(E_ALL); require 'loxberry_json.php'; \$f = '$file'; $code echo 'OK';" );
	my $out = qx($php -d include_path=$repo/libs/phplib -d display_errors=0 -d log_errors=1 -d error_log= $dir/t.php 2>$dir/err);
	$err = slurp("$dir/err");
	return $out;
}

my $json = '{"Base":{"Lang":"de"},"Count":1}';

is( php( $json, 'echo $c = (new LBJSON($f))->Base->Lang;' ), 'deOK', 'read a value' );
is( $err, '', '... without messages' );
is( php( $json, '$c = new LBJSON($f); var_dump($c->Nothing);' ), "NULL\nOK", 'a missing key is null' );

for ( [ undef, 'missing' ], [ '', 'empty' ] ) {
	my ( $content, $name ) = @$_;
	is( php( $content, '$c = new LBJSON($f); var_dump($c->Base);' ), "NULL\nOK", "$name file: read" );
	is( $err, '', "$name file: no messages" );
	is( php( $content, '$c = new LBJSON($f); $c->write();' ) . ( slurp($file) // 'none' ), 'OK' . ( $content // 'none' ), "$name file: not written without a change" );
	is( php( $content, '$c = new LBJSON($f); $c->A = 5; $c->write(); echo (new LBJSON($f))->A;' ), '5OK', "$name file: write a value" );
}

is( php( '{"a":', '$c = new LBJSON($f); var_dump($c->a); $c->a = 1; $c->write();' ), "NULL\nOK", 'damaged file: no abort' );
is( slurp($file), '{"a":', 'damaged file: content is kept' );
like( $err, qr/no valid JSON/, 'damaged file: message in the log' );

is( php( $json, '$c = new LBJSON($f); $c->New = "x"; $c->write(); echo (new LBJSON($f))->New;' ), 'xOK', 'a new key is saved' );
is( php( $json, '$c = new LBJSON($f); $c->Count = 2; $c->write(); echo (new LBJSON($f))->Count;' ), '2OK', 'a changed key on the first level is saved' );
is( php( $json, '$c = new LBJSON($f); var_dump(isset($c->Base), isset($c->Base->Lang), isset($c->No), empty($c->Count));' ),
	"bool(true)\nbool(true)\nbool(false)\nbool(false)\nOK", 'isset and empty' );
is( php( $json, '$c = new LBJSON($f); unset($c->Count); $c->write(); var_dump((new LBJSON($f))->Count);' ), "NULL\nOK", 'unset' );
is( php( $json, '$c = new LBJSON($f); $c->Base->Lang = "en"; $c->write(); $c->Base->Lang = "de"; $c->write(); echo (new LBJSON($f))->Base->Lang;' ),
	'deOK', 'changing a value back is saved' );
is( php( $json, '$c = new LBJSON($f); $c->Base->Lang = "\xfc"; $c->write();' ), 'OK', 'invalid UTF-8: no abort' );
is( slurp($file), $json, 'invalid UTF-8: the file is not emptied' );
is( php( '[1,2]', '$c = new LBJSON($f); echo count($c->slave); $c->slave[] = 3; $c->write(); echo count((new LBJSON($f))->slave);' ), '23OK', 'list on the first level' );
is( php( $json, '$c = new LBJSON($f); $c->slave->Direct = 1; $c->write(); echo (new LBJSON($f))->Direct;' ), '1OK', 'access by slave' );

is( php( $json, '$c = new LBJSON($f); unset($c->Base); $c->write(); echo json_encode((new LBJSON($f))->slave);' ), '{"Count":1}OK', 'a shorter content leaves nothing behind' );

done_testing();

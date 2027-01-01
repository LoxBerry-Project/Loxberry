#!/usr/bin/env perl
# LoxBerry::System::write_file(): the content is written completely, or the
# file keeps its old content and the error is returned.
# A file size limit (ulimit -f) stands in for the full disk.
use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use File::Temp qw(tempdir);

BEGIN {
	$ENV{LBHOMEDIR} ||= '/tmp/loxberry_pm_test_home';
}
use lib "$FindBin::Bin/..";
use LoxBerry::System;

# Called by limited(): write $ARGV[2] characters with the size limit in place
if ( @ARGV and $ARGV[0] eq 'write' ) {
	$SIG{XFSZ} = 'IGNORE';
	print LoxBerry::System::write_file( $ARGV[1], 'n' x $ARGV[2] );
	exit 0;
}

my $dir = tempdir( CLEANUP => 1 );
my $n = 0;

sub slurp {
	open( my $fh, '<:raw', shift ) or return undef;
	local $/;
	my $content = <$fh>;
	return defined $content ? $content : '';
}

sub file_with {
	my $file = "$dir/file" . ++$n;
	open( my $fh, '>:raw', $file ) or die $!;
	print $fh shift;
	close $fh;
	return $file;
}

# write_file() in a process that cannot write files larger than 8 kB
sub limited {
	my ( $file, $length ) = @_;
	open( my $fh, '-|', 'bash', '-c', 'ulimit -f 8; exec "$@"', 'bash',
		$^X, "-I$FindBin::Bin/..", $0, 'write', $file, $length ) or die $!;
	local $/;
	my $error = <$fh>;
	close $fh;
	is( $?, 0, 'the process ended normally' );
	return defined $error ? $error : '';
}

# --- Normal use ---
for (
	[ 'longer', 'old', 'new content' ],
	[ 'shorter', 'old content', 'new' ],
	[ 'same length', 'old', 'new' ],
	[ 'empty', 'old', '' ],
	[ 'large', 'old', 'x' x 300000 ],
) {
	my ( $name, $old, $new ) = @$_;
	my $file = file_with($old);
	is( LoxBerry::System::write_file( $file, $new ), '', "$name: no error" );
	ok( slurp($file) eq $new, "$name: content" );
}

is( LoxBerry::System::write_file( "$dir/created", 'abc' ), '', 'new file: no error' );
is( slurp("$dir/created"), 'abc', 'new file: content' );

my $file = file_with('old');
is( LoxBerry::System::write_file( $file, undef ), '', 'undef: no error' );
is( slurp($file), '', 'undef: empty file' );

# The bytes on disk are the ones that print writes
for ( [ 'character string', "\x{20ac} \x{e4}", "\xe2\x82\xac \xc3\xa4" ], [ 'byte string', "\xc3\xa4", "\xc3\xa4" ] ) {
	my ( $name, $content, $bytes ) = @$_;
	$file = file_with('old');
	is( LoxBerry::System::write_file( $file, $content ), '', "$name: no error" );
	ok( slurp($file) eq $bytes, "$name: bytes" );
}

# Permissions and links stay
$file = file_with('old');
chmod 0640, $file;
symlink $file, "$dir/link";
is( LoxBerry::System::write_file( "$dir/link", 'new content' ), '', 'link: no error' );
ok( -l "$dir/link", 'link: still a link' );
is( slurp($file), 'new content', 'link: target written' );
is( ( stat $file )[2] & 07777, 0640, 'permissions kept' );

# --- Errors ---
like( LoxBerry::System::write_file( "$dir/missing/file", 'abc' ), qr/^Cannot open/, 'missing folder: error' );

$file = file_with('old content');
like( limited( $file, 100000 ), qr/^Cannot write/, 'does not fit: error' );
is( slurp($file), 'old content', 'does not fit: old content kept' );

$file = file_with('old content');
is( limited( $file, 5000 ), '', 'fits: no error' );
is( slurp($file), 'n' x 5000, 'fits: new content' );

SKIP: {
	skip 'no /dev/full', 1 if ( !-c '/dev/full' );
	like( LoxBerry::System::write_file( '/dev/full', 'abc' ), qr/^Cannot write/, '/dev/full: error' );
}

done_testing();

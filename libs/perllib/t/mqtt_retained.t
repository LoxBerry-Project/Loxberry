#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use File::Spec;
use File::Temp qw(tempdir);
use IO::Socket::IP;

# LoxBerry/ lives beside t/ under libs/perllib/
use lib File::Spec->catdir( $FindBin::Bin, '..' );
use LoxBerry::MQTTRetained;

subtest 'check_filter' => sub {
	my $ok = \&LoxBerry::MQTTRetained::check_filter;
	is( $ok->('weather4lox/#'), undef, 'weather4lox/#' );
	is( $ok->('w4l/+/tt'), undef, 'w4l/+/tt' );
	is( $ok->('/calc_plus12_popmax'), undef, 'leading slash, plain topic' );
	is( $ok->('/calc/#'), undef, '/calc/#' );
	is( $ok->('a'), undef, 'single topic' );
	ok( $ok->($_), "rejected: '$_'" ) for ( '', '#', '+', '+/#', '/#', '//#', '+/x', '$SYS/#', 'a/#/b', 'a/b#', 'a/+b', ' a/#', "a\n" );
	ok( $ok->( 'a/' x 600 ), 'too long' );
};

subtest 'topic_matches' => sub {
	my $m = \&LoxBerry::MQTTRetained::topic_matches;
	ok( $m->('a/#', 'a/b'), 'a/# matches a/b' );
	ok( $m->('a/#', 'a/b/c'), 'a/# matches a/b/c' );
	ok( $m->('a/+', 'a/b'), 'a/+ matches a/b' );
	ok( !$m->('a/+', 'a/b/c'), 'a/+ does not match a/b/c' );
	ok( !$m->('a/#', 'x/a'), 'a/# does not match x/a' );
	ok( !$m->('a/#', 'a/#'), 'a wildcard is never a topic' );
	ok( !$m->('a/#', 'a/+'), 'a wildcard is never a topic (+)' );
	ok( !$m->('a/#', ''), 'empty topic' );
	ok( $m->('wetter/#', 'wetter/Außen'), 'non-ASCII topic' );
};

# --- Against a real broker, if mosquitto is installed -----------------------
my $broker_pid;
END { kill 'TERM', $broker_pid if ($broker_pid); }
my ($mosquitto) = grep { -x } map { "$_/mosquitto" } ( split( /:/, $ENV{PATH} // '' ), '/usr/sbin' );
SKIP: {
	skip 'mosquitto not installed', 1 if ( !$mosquitto );

	my $dir = tempdir( CLEANUP => 1 );
	my $port = 20000 + $$ % 20000;
	open my $fh, '>', "$dir/mosquitto.conf" or die;
	print $fh "listener $port 127.0.0.1\nallow_anonymous true\npersistence false\n";
	close $fh;
	$broker_pid = fork() // die "fork: $!";
	if ( !$broker_pid ) {
		open STDOUT, '>', '/dev/null'; open STDERR, '>', '/dev/null';
		{ no warnings 'exec'; exec $mosquitto, '-c', "$dir/mosquitto.conf"; }
		require POSIX; POSIX::_exit(1);
	}
	my $up = 0;
	for ( 1 .. 50 ) {
		if ( IO::Socket::IP->new( PeerAddr => "127.0.0.1:$port" ) ) { $up = 1; last; }
		select undef, undef, undef, 0.1;
	}
	skip 'mosquitto did not start', 1 if ( !$up );

	require Net::MQTT::Simple;
	my $pub = Net::MQTT::Simple->new("127.0.0.1:$port");
	$pub->retain( 'a/b'    => '1' );
	$pub->retain( 'a/c'    => '2' );
	$pub->retain( 'a/d/e'  => '3' );
	$pub->retain( 'a/Außen' => '4' );
	$pub->retain( 'a/long' => 'x' x 300 );
	$pub->retain( 'x/y'    => '9' );
	$pub->publish( 'a/live' => 'not retained' );
	$pub->tick(0.3);

	my $mqtt = Net::MQTT::Simple->new("127.0.0.1:$port");
	my %o = ( quiet => 0.5, maxwait => 5 );
	my $topics = sub { [ map { $_->{topic} } @{ LoxBerry::MQTTRetained::scan( $mqtt, $_[0], %o )->{topics} } ] };

	subtest 'scan' => sub {
		my $r = LoxBerry::MQTTRetained::scan( $mqtt, 'a/#', %o );
		is_deeply( [ map { $_->{topic} } @{ $r->{topics} } ], [ 'a/Außen', 'a/b', 'a/c', 'a/d/e', 'a/long' ], 'retained topics under a/#, live publish left out' );
		my ($long) = grep { $_->{topic} eq 'a/long' } @{ $r->{topics} };
		is( $long->{size}, 300, 'size of the full value' );
		is( length( $long->{value} ), 201, 'shown value cut to 200 characters + ellipsis' );
		is_deeply( $topics->('a/+'), [ 'a/Außen', 'a/b', 'a/c', 'a/long' ], 'a/+ is one level' );
		is_deeply( $topics->('nothing/#'), [], 'nothing under nothing/#' );
	};

	subtest 'delete only listed, matching, retained topics' => sub {
		my $r = LoxBerry::MQTTRetained::delete_topics( $mqtt, 'a/#', [ 'a/b', 'a/Außen', 'x/y', 'a/#', 'a/missing', 'a/b' ], %o );
		is_deeply( [ map { $_->{topic} } @{ $r->{deleted} } ], [ 'a/b', 'a/Außen' ], 'deleted a/b and a/Außen' );
		is_deeply( $r->{skipped}, [ 'x/y', 'a/#', 'a/missing' ], 'outside the filter, wildcard and unknown topic skipped' );
		$pub->tick(0.3);
		is_deeply( $topics->('a/#'), [ 'a/c', 'a/d/e', 'a/long' ], 'a/b and a/Außen are gone' );
		is_deeply( $topics->('x/#'), [ 'x/y' ], 'x/y is still there' );
	};
}

done_testing();

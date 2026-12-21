#!/usr/bin/perl

# List and delete retained MQTT messages under a topic filter (#1575).
# Used by the manual clean-up in the MQTT Finder; see LoxBerry::MQTTRetained.
#
# POST action=scan   filter=<topic filter>
#      action=delete filter=<topic filter> topics=<JSON array of topics>
#
# Reply (JSON): { filter, external, topics:[{topic,value,size}], truncated }
#           or  { filter, external, deleted:[topic...], skipped:[topic...] }
#           or  { error }

use strict;
use warnings;
use CGI;
use JSON;
use LoxBerry::System;
use LoxBerry::IO;
use LoxBerry::Log;
use LoxBerry::MQTTRetained;

my $version = "4.0.0.1";

my $cgi = CGI->new;
print $cgi->header('application/json;charset=utf-8');

my $action = $cgi->param('action') // '';
# Net::MQTT::Simple works with character strings for topics
my $filter = $cgi->param('filter') // '';
utf8::decode($filter);

reply( { error => "POST required" } ) if ( ($cgi->request_method // '') ne 'POST' );
reply( { error => "unknown action" } ) if ( $action ne 'scan' and $action ne 'delete' );
my $filtererror = LoxBerry::MQTTRetained::check_filter($filter);
reply( { error => "invalid filter: $filtererror" } ) if ($filtererror);

LoxBerry::System::read_generaljson();
my $external = is_enabled( $LoxBerry::System::mqttcfg->{Uselocalbroker} // 'true' ) ? 0 : 1;

my $mqtt = LoxBerry::IO::mqtt_connect();
reply( { error => "no connection to the MQTT broker" } ) if ( !$mqtt );

if ( $action eq 'scan' ) {
	my $result = LoxBerry::MQTTRetained::scan( $mqtt, $filter );
	$mqtt->disconnect();
	reply( {
		filter    => $filter,
		external  => $external,
		truncated => $result->{truncated} ? 1 : 0,
		topics    => $result->{topics},
	} );
}

# delete
my $topics = eval { JSON->new->utf8->decode( $cgi->param('topics') // '' ) };
reply( { error => "topics must be a JSON array" } ) if ( ref($topics) ne 'ARRAY' );
my @topics = map { "$_" } grep { defined and !ref } @$topics;

my $log = LoxBerry::Log->new (
	name => 'MQTT retained clean-up',
	package => 'mqtt',
	logdir => $lbslogdir,
	addtime => 1,
	stderr => 0,
);
LOGSTART "Delete retained messages under $filter";
LOGINF "Broker: " . ( $external ? "external broker" : "LoxBerry broker" );
LOGINF "Requested: " . scalar(@topics) . " topics";

my $result = LoxBerry::MQTTRetained::delete_topics( $mqtt, $filter, \@topics );
$mqtt->disconnect();

LOGOK "Deleted: $_->{topic} (was: $_->{value})" for @{ $result->{deleted} };
LOGWARN "Skipped (not retained or not under the filter): $_" for @{ $result->{skipped} };
LOGEND scalar( @{ $result->{deleted} } ) . " retained messages deleted";

reply( {
	filter   => $filter,
	external => $external,
	deleted  => [ map { $_->{topic} } @{ $result->{deleted} } ],
	skipped  => $result->{skipped},
} );

sub reply
{
	my ($data) = @_;
	print JSON->new->utf8->canonical->encode($data);
	exit 0;
}

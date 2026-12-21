package LoxBerry::MQTTRetained;

# Find and delete retained MQTT messages under a topic filter (#1575).
#
# Only for the manual clean-up in the MQTT Finder: the user enters a filter,
# sees the retained messages the broker holds for it and confirms the ones to
# delete. Nothing here runs on its own.
#
# - scan() subscribes to the filter and collects what the broker delivers
#   with the retain flag set. Live messages (retain flag 0) are ignored.
# - delete_topics() deletes exactly the topics it is given, one by one, with
#   an empty retained message. It scans again first and only deletes topics
#   that match the filter and are still retained, so a crafted request cannot
#   delete anything outside the list the user saw. Never a wildcard publish.

use strict;
use warnings;
use Time::HiRes ();

our $VERSION = "4.0.0.1";

our $MAX_TOPICS   = 5000;   # stop collecting after this many retained topics
our $VALUE_MAXLEN = 200;    # value shown in the list, in characters

# Returns an error text for a filter that may not be used, undef if it is fine.
# A topic name must come before the first wildcard: "#", "+/#", "/#" or "+/x"
# would cover the whole broker or most of it. Topics starting with "$" belong
# to the broker.
sub check_filter
{
	my ($filter) = @_;
	return "empty filter" if ( !defined $filter or $filter eq "" );
	return "filter too long" if ( length($filter) > 1024 );
	return "filter must not start or end with whitespace" if ( $filter =~ /^\s|\s$/ );
	return "filter must not contain control characters" if ( $filter =~ /[\x00-\x1f\x7f]/ );
	return "broker topics (\$...) are not allowed" if ( $filter =~ /^\$/ );
	my @levels = split( /\//, $filter, -1 );
	# A topic name before the first wildcard ("/x/#" is fine, "/#" is not)
	my $named = 0;
	for my $l (@levels) {
		last if ( $l eq '+' or $l eq '#' );
		$named = 1 if ( $l ne '' );
	}
	return "the filter must start with a topic name, not a wildcard" if ( !$named );
	for my $i ( 0 .. $#levels ) {
		my $l = $levels[$i];
		if ( $l =~ /#/ ) {
			return "# is only allowed as the last level" if ( $l ne '#' or $i != $#levels );
		}
		if ( $l =~ /\+/ and $l ne '+' ) {
			return "+ must be a whole level";
		}
	}
	return undef;
}

# Does a topic (no wildcards) match the filter?
sub topic_matches
{
	my ($filter, $topic) = @_;
	return 0 if ( !defined $topic or $topic eq "" or $topic =~ /[+#]/ );
	require Net::MQTT::Simple;
	my $re = Net::MQTT::Simple::filter_as_regex($filter);
	return $topic =~ $re ? 1 : 0;
}

# Collect the retained messages under $filter.
# $mqtt: a connected Net::MQTT::Simple object.
# Options: quiet => seconds without a new message to stop (default 1),
#          maxwait => seconds at most (default 10).
# Returns { topics => [ { topic, value, size } ... ] sorted by topic,
#           truncated => 1 if $MAX_TOPICS was reached }
sub scan
{
	my ($mqtt, $filter, %opt) = @_;
	my $quiet   = $opt{quiet}   // 1;
	my $maxwait = $opt{maxwait} // 10;

	my %found;
	my $truncated = 0;
	my $last = Time::HiRes::time();
	$mqtt->subscribe( $filter => sub {
		my ($topic, $message, $retain) = @_;
		return if ( !$retain );                          # live publish, not stored
		return if ( !defined $message or $message eq "" );  # deletion marker
		if ( keys %found >= $MAX_TOPICS and !exists $found{$topic} ) {
			$truncated = 1;
			return;
		}
		$found{$topic} = $message;
		$last = Time::HiRes::time();
	} );

	my $start = Time::HiRes::time();
	while (1) {
		my $now = Time::HiRes::time();
		last if ( $now - $start >= $maxwait );
		last if ( $now - $last >= $quiet and $now - $start >= $quiet );
		$mqtt->tick(0.1);
	}
	$mqtt->unsubscribe($filter);

	my @topics = map {
		my $v = $found{$_};
		my $size = length($v);
		my $shown = $v;
		utf8::decode($shown);
		$shown = substr( $shown, 0, $VALUE_MAXLEN ) . "\x{2026}" if ( length($shown) > $VALUE_MAXLEN );
		+{ topic => $_, value => $shown, size => $size };
	} sort keys %found;

	return { topics => \@topics, truncated => $truncated };
}

# Delete the given topics under $filter (see the comment at the top).
# Returns { deleted => [ { topic, value } ... ], skipped => [ topic ... ] }.
sub delete_topics
{
	my ($mqtt, $filter, $topics, %opt) = @_;
	my $current = scan( $mqtt, $filter, %opt );
	my %retained = map { $_->{topic} => $_->{value} } @{ $current->{topics} };

	my (@deleted, @skipped, %seen);
	for my $topic ( @{ $topics // [] } ) {
		next if ( !defined $topic or $seen{$topic}++ );
		if ( topic_matches( $filter, $topic ) and exists $retained{$topic} ) {
			$mqtt->retain( $topic => "" );
			push @deleted, { topic => $topic, value => $retained{$topic} };
		}
		else {
			push @skipped, $topic;
		}
	}
	# Let the publishes go out before the caller disconnects
	$mqtt->tick(0.2) if (@deleted);
	return { deleted => \@deleted, skipped => \@skipped };
}

1;

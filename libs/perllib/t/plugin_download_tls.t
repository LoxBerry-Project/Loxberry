#!/usr/bin/env perl
# Downloads of plugins, release files and the AppStore catalog must verify
# TLS certificates.
use strict;
use warnings;
use Test::More;
use FindBin;

my $root = "$FindBin::Bin/../../..";
my %calls = (
	'sbin/pluginsupdate.pl' => 3,
	'webfrontend/htmlauth/system/plugininstall.cgi' => 1,
	'libs/perllib/LoxBerry/AppStore.pm' => 1,
);

foreach my $file (sort keys %calls) {
	open(my $fh, '<', "$root/$file") or die "$file: $!";
	my @curl = grep { /(?:\{CURL\}|"curl) / } <$fh>;
	close $fh;
	is(scalar @curl, $calls{$file}, "$file: number of curl calls");
	my @insecure = grep { /(?:\{CURL\}|"curl)[^'\n]*?\s(?:-[a-zA-Z]*k[a-zA-Z]*|--insecure)\b/ } @curl;
	is(scalar @insecure, 0, "$file: no call switches verification off");
}

done_testing();

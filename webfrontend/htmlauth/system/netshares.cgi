#!/usr/bin/perl

# Copyright 2018-2020 Michael Schlenstedt, michael@loxberry.de
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
# 
#     http://www.apache.org/licenses/LICENSE-2.0
# 
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.


##########################################################################
# Modules
##########################################################################
use LoxBerry::System;
# use LoxBerry::System::General;
use LoxBerry::Storage;
use LoxBerry::Web;
use LoxBerry::Log;
print STDERR "Execute netshares.cgi\n#####################\n";
# use Config::Simple;
use warnings;
use strict;

##########################################################################
# Variables
##########################################################################

my $helpurl = "https://wiki.loxberry.de/konfiguration/widget_help/widget_netshares";
my $helptemplate = "help_netshares.html";

our $phrase;
our $namef;
our $value;
our %query;
our $lang;
our $template_title;
our $help;
our @help;
our $installfolder;
our $languagefile;
our $param_a="";

##########################################################################
# Read Settings
##########################################################################

# Version of this script
my $version = "4.0.1.8";

# Additional mount options that can be set for a server. The same list is in
# system/autofs/auto.smb, which checks the options again before mounting.
my $mountopt_switches = 'noserverino|serverino|nounix|nobrl|mapchars|nomapchars|mapposix|nomapposix|noperm|seal|hard|soft|nosharesock';
my $mountopt_values = 'vers=(1\.0|2\.0|2\.1|3|3\.0|3\.02|3\.1\.1)|cache=(strict|loose|none)|sec=(ntlmssp|ntlmsspi|krb5|krb5i|none)|(actimeo|rsize|wsize|echo_interval)=[0-9]{1,10}|iocharset=[a-z0-9_-]{1,32}';
my $mountoptdir = "$lbhomedir/system/samba/mountoptions";

# my $jsonobj = LoxBerry::System::General->new();
# our $cfg = $jsonobj->open();

##########################################################################
# Language Settings
##########################################################################

$lang = lblanguage();

##########################################################################
# Main program
##########################################################################

# Get CGI
our  $cgi = CGI->new;

my $maintemplate = HTML::Template->new(
		filename => "$lbstemplatedir/netshares.html",
		global_vars => 1,
		loop_context_vars => 1,
		die_on_bad_params=> 0,
#		associate => $jsonobj,
		%htmltemplate_options,
		# debug => 1,
		);
	
my %SL = LoxBerry::System::readlanguage($maintemplate);

# Print Template
$template_title = $SL{'COMMON.LOXBERRY_MAIN_TITLE'} . ": " . $SL{'NETSHARES.WIDGETLABEL'};

LoxBerry::Web::lbheader($template_title, $helpurl, $helptemplate);
	
# Save new server
if ($cgi->param("saveformdata")) {
	
	$maintemplate->param("SAVE", 1);

	# Credits
	my $file=$cgi->param("serverip");
	my $username=$cgi->param("username");
	my $password=$cgi->param("password");
	my $type=$cgi->param("type");
        open(F,">$lbhomedir/system/samba/credentials/$file");
        print F <<EOF;
uid=1001
gid=1001
username=$username
password=$password
EOF
        close (F);

	# Additional mount options
	my @rejected = save_mountoptions($file, $cgi->param("mountoptions") // "");
	$maintemplate->param("MOUNTOPTIONS_REJECTED", join(", ", @rejected)) if (@rejected);

	qx(ln -f -s /media/$type/$file $lbhomedir/system/storage/$type/$file 2>/dev/null);

	# Check read state
	qx(sudo /etc/init.d/autofs restart);
	qx(ls $lbhomedir/system/storage/$type/$file/ 2>/dev/null);
	if ($? ne 0) {
		# Some servers semms not to list the shares, so try to list files inside the shares
		qx(ls $lbhomedir/system/storage/$type/$file/* 2>/dev/null);
		if ($? ne 0) {
			$maintemplate->param("WARNING", $SL{'NETSHARES.ADD_WARNING'});
		}
	}

}

# Add new server?
$param_a=$cgi->param("a") if $cgi->param("a");

if ($param_a eq "add") {

	$maintemplate->param("ADD", 1);

}

# Remove server?
if ($param_a eq "del") {

	my @fields = split(/\|/, $cgi->param("server"));
	my $server = $fields[0];
	my $type = $fields[1];
	if ($cgi->param("q") ne "y") {
		$maintemplate->param("SELFURL", "/admin/system/netshares.cgi?a=del&s=$server&t=$type");
		$maintemplate->param("SERVER", $server);
		$maintemplate->param("QUESTION", 1);
	} else {
		my $server = $cgi->param("s");
		my $type = $cgi->param("t");
		qx(rm -f $lbhomedir/system/storage/$type/$server 2>/dev/null);
		qx(rm -f $lbhomedir/system/samba/credentials/$server 2>/dev/null);
		save_mountoptions($server, "");
		$maintemplate->param("DEL", 1);
	}

}

# Create debuglog?
if ($param_a eq "debuglog") {

	$maintemplate->param("DEBUGLOG", 1);

	# Create a logging object
	my $log = LoxBerry::Log->new (	
			name => 'daemon',
       			filename => "$lbhomedir/log/system_tmpfs/netshare_debug.log",
			package => 'LoxBerry Netshares',
			name => 'netshares.cgi',
			loglevel => 7,
			stderr => 1,
	);
	
	LOGSTART "netshares.cgi - debugging starts";
	LOGALERT "WARNING! THIS LOGFILE WILL CONTAIN YOUR NETSHARE CREDENTIALS!";

	my @netservers = LoxBerry::Storage::get_netservers();
	LOGINF "Output of 'cat /etc/fstab':";
	$log->close;
	qx ( cat /etc/fstab >> $lbhomedir/log/system_tmpfs/netshare_debug.log 2>&1 );
	$log->open;
	LOGINF "Output of 'mount':";
	$log->close;
	qx ( mount >> $lbhomedir/log/system_tmpfs/netshare_debug.log 2>&1 );
	$log->open;
	LOGINF "Output of 'ls -l /etc/creds':";
	$log->close;
	qx ( ls -l /etc/creds  >> $lbhomedir/log/system_tmpfs/netshare_debug.log 2>&1 );
	$log->open;
	LOGINF "Output of 'ls -l $lbhomedir/system/samba/credentials':";
	$log->close;
	qx ( ls -l $lbhomedir/system/samba/credentials  >> $lbhomedir/log/system_tmpfs/netshare_debug.log 2>&1 );
	$log->open;
	foreach my $netserver (@netservers) {
		LOGOK "Server: $netserver->{NETSERVER_SERVER}";
		LOGINF "Type: $netserver->{NETSERVER_TYPE}";
		LOGINF "PATH: $netserver->{NETSERVER_SERVERPATH}";
		if ($netserver->{NETSERVER_TYPE} eq "smb") {
			LOGINF "Output of 'cat $lbhomedir/system/samba/credentials/$netserver->{NETSERVER_SERVER}':";
			$log->close;
			qx ( cat $lbhomedir/system/samba/credentials/$netserver->{NETSERVER_SERVER}  >> $lbhomedir/log/system_tmpfs/netshare_debug.log 2>&1 );
			$log->open;
			LOGINF "Output of '/etc/auto.smb $netserver->{NETSERVER_SERVER}'";
			$log->close;
			qx ( /etc/auto.smb $netserver->{NETSERVER_SERVER} >> $lbhomedir/log/system_tmpfs/netshare_debug.log 2>&1 );
			$log->open;
			LOGINF "Output of 'smbclient -A $lbhomedir/system/samba/credentials/$netserver->{NETSERVER_SERVER} -gL $netserver->{NETSERVER_SERVER} --debuglevel=10':";
			$log->close;
			qx ( smbclient -A $lbhomedir/system/samba/credentials/$netserver->{NETSERVER_SERVER} -gL $netserver->{NETSERVER_SERVER} --debuglevel=10 >> $lbhomedir/log/system_tmpfs/netshare_debug.log 2>&1 );
			$log->open;
		}
	}

}

# Show overview?
if ( !$param_a && !$cgi->param("saveformdata") ) {

	# Get all Network shares
	my @netshares = LoxBerry::Storage::get_netshares(0, 1);
	my @netservers = LoxBerry::Storage::get_netservers();
	$_->{NETSERVER_MOUNTOPTIONS} = read_mountoptions($_->{NETSERVER_SERVER}) foreach (@netservers);
	if (-e "$lbhomedir/log/system_tmpfs/netshare_debug.log" ) {
		$maintemplate->param("DEBUGLOGEXISTS", 1);
	}
	
	# Get SMB version of SMB servers
	my %smbvers;
	foreach my $share ( @netshares ) {
		next if ( $share->{NETSHARE_TYPE} ne "smb" );
		if ( defined $smbvers{$share->{NETSHARE_SERVER}} ) {
			$share->{NETSHARE_DIALECT} = $smbvers{$share->{NETSHARE_SERVER}};
			next;
		}
		my ($exitcode, $output) = execute( "smbclient -L '$share->{NETSHARE_SERVER}' -d 4 -N 2>&1" );
		$output =~ /negotiated dialect\[(\w*?)\]/;
		$share->{NETSHARE_DIALECT} = $1 if($1);
		$smbvers{$share->{NETSHARE_SERVER}} = $1;
	}
	
	$maintemplate->param("FORM", 1);
	$maintemplate->param("NETSHARES", \@netshares);
	$maintemplate->param("NETSERVERS", \@netservers);

}

# Output Template
print $maintemplate->output();
undef $maintemplate;			

LoxBerry::Web::lbfooter();

exit;

##########################################################################
# Additional mount options of a server
##########################################################################

# File with the options (one line, separated by commas), undef if the server
# name cannot be used as a file name
sub mountoptions_file
{
	my ($server) = @_;
	return undef if (!defined $server || $server !~ /\A[A-Za-z0-9][A-Za-z0-9._:-]*\z/);
	return "$mountoptdir/$server";
}

# Returns the allowed and the rejected options as two array references
sub check_mountoptions
{
	my ($options) = @_;
	my (@allowed, @rejected, %seen);
	foreach my $option (grep { $_ ne "" } split(/[\s,]+/, $options)) {
		next if ($seen{lc($option)}++);
		if (lc($option) =~ /\A(?:$mountopt_switches|$mountopt_values)\z/) {
			push(@allowed, lc($option));
		} else {
			push(@rejected, $option);
		}
	}
	return (\@allowed, \@rejected);
}

sub read_mountoptions
{
	my $file = mountoptions_file(shift);
	return "" if (!$file || !-e $file);
	open(my $fh, "<", $file) or return "";
	my $line = <$fh> // "";
	close($fh);
	my ($allowed) = check_mountoptions($line);
	return join(", ", @$allowed);
}

# Saves the allowed options, without options the file is removed.
# Returns the options that were not saved.
sub save_mountoptions
{
	my ($server, $options) = @_;
	my ($allowed, $rejected) = check_mountoptions($options);
	my $file = mountoptions_file($server);
	return (@$allowed, @$rejected) if (!$file);
	unlink($file);
	return @$rejected if (!@$allowed);
	mkdir($mountoptdir) if (!-d $mountoptdir);
	my $fh;
	if (!open($fh, ">", $file) || !print($fh join(",", @$allowed) . "\n") || !close($fh)) {
		print STDERR "Cannot write $file: $!\n";
		return (@$allowed, @$rejected);
	}
	return @$rejected;
}

#!/usr/bin/perl

# Login page of the web interface (form login).
# Apache (system/apache2/conf-available/loxberry-formlogin.conf) redirects
# requests without a session to this page; the form posts to /admin/dologin,
# which is handled by Apache itself (mod_auth_form). This script only renders
# the page - it never sees or checks a password.

use LoxBerry::System;
use CGI;
use HTML::Template;
use strict;
use warnings;

my $default_target = '/admin/system/index.cgi';

my $cgi = CGI->new;

# Apache appends the requested page as req=<path>&qs=<query string>. Its
# escape() only encodes '%' and a few other characters, not '&' and '=', so
# the query string of the requested page is everything after "&qs=". A '+' is
# not encoded either and has to stay a '+', so only %XX is decoded here.
# For the same reason "loggedout=1" inside the query string of the requested
# page would look like a parameter of this page, so it only counts as the
# whole query string.
my $query = $ENV{QUERY_STRING} // '';
my ( $req, $qs ) = ( '', '' );
if ( $query =~ /^req=([^&]*)&qs=(.*)$/s ) {
	( $req, $qs ) = ( pct_decode($1), pct_decode($2) );
}
my $loggedout = $query eq 'loggedout=1' ? 1 : 0;

my $failed = 0;
my $target = '';

if ( $req =~ m{^/admin/dologin$} ) {
	# Apache sent us back from the login handler: wrong username or password.
	# The page that was requested originally travels in t=
	$failed = 1;
	$target = $qs =~ /(?:^|&)t=([^&]*)/ ? pct_decode($1) : '';
} elsif ( $req ne '' and $req !~ m{[\x00-\x1f\\]} and $req !~ m{^/admin/(?:dologin|logout)(?:[/?]|$)}i ) {
	# Apache passes the path decoded. It goes back into an address, so a
	# space, '?', '#' or '%' in a file name has to be encoded again.
	( my $path = $req ) =~ s/([^A-Za-z0-9\/._~!\$&'()*+,;=:@-])/sprintf '%%%02X', ord $1/ge;
	$target = $path . ( $qs ne '' ? "?$qs" : '' );
}
$target = $default_target if !target_ok($target);

my $template = HTML::Template->new(
	filename          => "$lbstemplatedir/login.html",
	global_vars       => 1,
	loop_context_vars => 1,
	die_on_bad_params => 0,
);
# The login page has to appear even if general.json is damaged: without it
# nobody could sign in to repair it. The texts are English then.
my $lang = 'en';
if ( !eval { LoxBerry::System::read_generaljson(); $lang = LoxBerry::System::lblanguage(); 1 } ) {
	$LoxBerry::System::lang = 'en';
}
my %SL = eval { LoxBerry::System::readlanguage($template) };

my $theme = $LoxBerry::System::lbtheme // 'soft-rounded';
$theme = 'soft-rounded' unless $theme =~ /^(soft-rounded|clean-admin|glass|classic-lb)$/;

my $friendlyname = eval { LoxBerry::System::lbfriendlyname() } // '';
my $hostname     = eval { LoxBerry::System::lbhostname() }     // '';

$template->param(
	LANG         => $lang,
	THEME_CLASS  => "theme-$theme",
	THEME_FILE   => "theme-$theme.css",
	TARGET       => $target,
	TARGET_URL   => CGI::escape($target),
	FAILED       => $failed,
	LOGGEDOUT    => $loggedout,
	LBNAME       => ( $friendlyname ne '' ? $friendlyname : $hostname ),
);

# A background request (XHR/fetch) of a page whose session has ended follows
# the redirect to this page. With status 200 a page that only checks the
# status would report success (e.g. "saved"), so such a request gets 401.
# A page opened in the browser asks for text/html and is not a background
# request; Sec-Fetch-Dest is only sent via HTTPS or localhost.
my $background = 0;
$background = 1 if lc( $ENV{HTTP_X_REQUESTED_WITH} // '' ) eq 'xmlhttprequest';
$background = 1 if lc( $ENV{HTTP_SEC_FETCH_DEST} // '' ) eq 'empty';
$background = 1 if ( $ENV{HTTP_ACCEPT} // '' ) !~ m{text/html}i;
$background = 0 if lc( $ENV{HTTP_SEC_FETCH_DEST} // '' ) =~ /^(?:document|iframe|frame)$/;

print $cgi->header(
	( $background ? ( -status => '401 Unauthorized' ) : () ),
	-type          => 'text/html',
	-charset       => 'utf-8',
	-Cache_Control => 'no-store',
);
print $template->output();
exit;

# Only pages below /admin/ are accepted as the page to open after the login -
# never another host, and not the login/logout handlers. (/auth/ always uses
# Basic auth and never leads here.)
sub target_ok
{
	my ($t) = @_;
	return 0 if !defined $t or $t eq '';
	return 0 if $t !~ m{^/admin/};
	return 0 if $t =~ m{[\x00-\x1f\\#]};
	# Not the handlers themselves, in any spelling Apache would map to them
	# (/admin/logout/x, /admin//logout, /admin/./logout, /admin/%6cogout)
	my ($path) = $t =~ m{^([^?]*)};
	return 0 if $path =~ m{//|/\.\.?(?:/|$)|%(?:2[ef]|5c|[46][0-9a-f]|[57][0-9a])}i;
	return 0 if $path =~ m{^/admin/(?:dologin|logout)(?:/|$)}i;
	return 1;
}

sub pct_decode
{
	my ($s) = @_;
	$s =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
	return $s;
}

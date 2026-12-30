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
my ( $req, $qs ) = ( '', '' );
if ( ( $ENV{QUERY_STRING} // '' ) =~ /^req=([^&]*)&qs=(.*)$/s ) {
	( $req, $qs ) = ( pct_decode($1), pct_decode($2) );
}

my $failed = 0;
my $target = '';

if ( $req =~ m{^/admin/dologin$} ) {
	# Apache sent us back from the login handler: wrong username or password.
	# The page that was requested originally travels in t=
	$failed = 1;
	$target = $qs =~ /(?:^|&)t=([^&]*)/ ? pct_decode($1) : '';
} elsif ( $req ne '' ) {
	$target = $req . ( $qs ne '' ? "?$qs" : '' );
}
$target = $default_target if !target_ok($target);

my $template = HTML::Template->new(
	filename          => "$lbstemplatedir/login.html",
	global_vars       => 1,
	loop_context_vars => 1,
	die_on_bad_params => 0,
);
my %SL = LoxBerry::System::readlanguage($template);

my $theme = $LoxBerry::System::lbtheme // 'soft-rounded';
$theme = 'soft-rounded' unless $theme =~ /^(soft-rounded|clean-admin|glass|classic-lb)$/;

my $friendlyname = eval { LoxBerry::System::lbfriendlyname() } // '';
my $hostname     = eval { LoxBerry::System::lbhostname() }     // '';

$template->param(
	LANG         => LoxBerry::System::lblanguage(),
	THEME_CLASS  => "theme-$theme",
	THEME_FILE   => "theme-$theme.css",
	TARGET       => $target,
	TARGET_URL   => CGI::escape($target),
	FAILED       => $failed,
	LOGGEDOUT    => ( $cgi->param('loggedout') ? 1 : 0 ),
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

# A session cookie the browser still holds but Apache cannot read (encrypted
# with another key, e.g. after the key was created anew) has to go before
# the sign-in: Apache up to 2.4.6x (Debian 11) sets no new cookie in that
# case (httpd PR 56052), so the correct password would lead back to this
# page every time. The browser only gets here from a protected page when it
# has no valid session, and after signing out, so nothing valid is removed.
my $drop_cookie = !$background && !$failed && ( $req ne '' || $cgi->param('loggedout') );

print $cgi->header(
	( $background ? ( -status => '401 Unauthorized' ) : () ),
	( $drop_cookie ? ( -cookie => 'lbadmin=; Path=/admin; Max-Age=0; HttpOnly; SameSite=Lax' ) : () ),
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
	return 0 if $t =~ m{[\x00-\x1f\\]};
	return 0 if $t =~ m{^/admin/(?:dologin|logout)(?:$|\?)};
	return 1;
}

sub pct_decode
{
	my ($s) = @_;
	$s =~ s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
	return $s;
}

#!/usr/bin/env perl
# Login page (webfrontend/html/system/login.cgi): the page to open after the
# sign-in never leaves /admin/ and is never shown as HTML, a background
# request gets 401, the page also appears with a damaged general.json, and
# all languages have the texts. The real CGI runs in a throwaway LBHOMEDIR.
# Also: the two places of the Apache configuration that hold the login
# settings (pages and terminal) are the same.
use strict;
use warnings;
use Test::More;
use FindBin;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);

my $root = abs_path("$FindBin::Bin/../../..");
my $home = tempdir(CLEANUP => 1);

make_path(map { "$home/$_" } 'config/system', 'data/system', 'log/system_tmpfs');
symlink("$root/$_", "$home/$_") or die $! for 'templates', 'libs', 'webfrontend';

sub spew { my ($file, $content) = @_; open(my $fh, '>', $file) or die "$file: $!"; print $fh $content; close $fh; }
sub slurp { my ($file) = @_; open(my $fh, '<', $file) or return ''; local $/; return <$fh> // ''; }

my $general = slurp("$root/config/system/general.json.default");
sub lang {
	my ($lang) = @_;
	(my $json = $general) =~ s/("Lang"\s*:\s*)"[^"]*"/$1"$lang"/;
	spew("$home/config/system/general.json", $json);
	spew("$home/config/system/general.cfg", "[BASE]\nLANG=$lang\nVERSION=4.0.0.0\n");
}
lang('en');

# Request as Apache sends it: the query string is passed on unchanged.
# Returns (headers, page).
sub get {
	my ($query, %header) = @_;
	local %ENV = (%ENV, LBHOMEDIR => $home, PERL5LIB => "$root/libs/perllib",
		REQUEST_METHOD => 'GET', REQUEST_URI => "/system/login.cgi?$query", SCRIPT_NAME => '/system/login.cgi',
		QUERY_STRING => $query, HTTP_ACCEPT => 'text/html,application/xhtml+xml,*/*;q=0.8', %header);
	delete $ENV{$_} for grep { !defined $ENV{$_} } keys %ENV;
	open(my $out, '-|', "$^X '$root/webfrontend/html/system/login.cgi' 2>'$home/stderr.log'") or die $!;
	local $/;
	my ($head, $page) = split /\r?\n\r?\n/, <$out> // '', 2;
	return ($head // '', $page // '');
}
sub target { my ($page) = @_; return $page =~ /name="httpd_location" value="([^"]*)"/ ? $1 : undef; }
sub action { my ($page) = @_; return $page =~ /<form[^>]* action="([^"]*)"/ ? $1 : undef; }

my $default = '/admin/system/index.cgi';

# --- The page to open after the sign-in
my ($head, $page) = get('req=/admin/system/mqtt-gateway.cgi&qs=form=subscriptions&a=1+2&b=%25C3%25BC');
is(target($page), '/admin/system/mqtt-gateway.cgi?form=subscriptions&amp;a=1+2&amp;b=%C3%BC', 'requested page and its query string are kept');
like(action($page), qr{^/admin/dologin\?t=%2Fadmin%2Fsystem%2Fmqtt-gateway\.cgi%3Fform%3Dsubscriptions%26a%3D1%2B2%26b%3D%25C3%25BC$},
	'the form posts to the login handler, with the page encoded');
like($head, qr/^Cache-Control: no-store/mi, 'the login page is not cached');
unlike($head, qr/^Status:/mi, 'a page request gets status 200');
like($page, qr/autocomplete="username"/, 'user field is marked for password managers');
like($page, qr/autocomplete="current-password"/, 'password field is marked for password managers');

for my $bad ('//evil.example/x', 'https://evil.example/', '/\\evil.example', '/system/login.cgi', '/plugins/x/index.cgi',
	'/auth/system/index.cgi', '/admin', '/admin/dologin', '/admin/logout', '/admin/logout?x=1', "/admin/x%0d%0aSet-Cookie:a=b", '/admin/x%00',
	'/admin/logout/', '/admin/logout/x', '/admin//logout', '/admin/./logout', '/admin/x/../logout', '/admin/LogOut', '/admin/dologin/x', '') {
	(my $name = $bad) =~ s/%0d%0a/<CRLF>/;
	my (undef, $page) = get("req=$bad&qs=");
	is(target($page), $default, "'$name' is not accepted as the page to open");
	is(action($page), '/admin/dologin?t=%2Fadmin%2Fsystem%2Findex.cgi', "'$name' is not passed to the login handler");
}
(undef, $page) = get('');
is(target($page), $default, 'opened directly: the start page is the target');

# Apache passes the path decoded: special characters in a file name are encoded again
(undef, $page) = get('req=/admin/plugins/x/a%20b%23c%3Fd%25e.cgi&qs=f=1');
is(target($page), '/admin/plugins/x/a%20b%23c%3Fd%25e.cgi?f=1', 'space, #, ? and % in the path are encoded again');
(undef, $page) = get("req=/admin/plugins/pr\xc3\xbcfung/index.cgi&qs=");
is(target($page), '/admin/plugins/pr%C3%BCfung/index.cgi', 'so is an umlaut');

# --- Never shown as HTML
(undef, $page) = get('req=/admin/a"><script>alert(1)</script>&qs="><b class="x">');
unlike($page, qr/<script>alert|<b class="x">/, 'markup in the requested address is not interpreted');
like(target($page) // '', qr{^/admin/a%22%3E%3Cscript%3Ealert\(1\)%3C/script%3E\?&quot;&gt;&lt;b class=&quot;x&quot;&gt;$}, 'it is kept as text');
unlike(action($page), qr/[<>"]/, 'and encoded in the address of the form');

# --- After a wrong password Apache sends the browser back with req=/admin/dologin
($head, $page) = get('req=/admin/dologin&qs=t=/admin/system/network.cgi%253Fa%253D1');
like($page, qr/role="alert"/, 'wrong password: the message is shown');
is(target($page), '/admin/system/network.cgi?a=1', 'wrong password: the page requested first is kept');
unlike($head, qr/^Set-Cookie:/mi, 'wrong password: no cookie is touched');
for my $bad ('//evil.example', '/admin/%256cogout', '/admin/%252e/logout', '/admin/logout%2523') {
	(undef, $page) = get("req=/admin/dologin&qs=t=$bad");
	is(target($page), $default, "wrong password: '$bad' in t= is not accepted");
}
(undef, $page) = get('req=/admin/system/index.cgi&qs=');
unlike($page, qr/role="alert"/, 'no message without a failed sign-in');
(undef, $page) = get('loggedout=1');
like($page, qr/role="status"/, 'after signing out: the message is shown');
(undef, $page) = get('req=/admin/system/index.cgi&qs=a=1&loggedout=1');
unlike($page, qr/role="status"/, 'loggedout=1 in the address of the requested page is not taken for a sign-out');
is(target($page), '/admin/system/index.cgi?a=1&amp;loggedout=1', 'and stays part of that address');

# --- Background requests get 401, never the Basic auth popup
my $q = 'req=/admin/system/index.cgi&qs=';
my @background = (
	[ 'fetch (Accept */*)',                   HTTP_ACCEPT => '*/*' ],
	[ 'no Accept header',                     HTTP_ACCEPT => undef ],
	[ 'jQuery (X-Requested-With)',            HTTP_X_REQUESTED_WITH => 'XMLHttpRequest' ],
	[ 'fetch asking for text/html via HTTPS', HTTP_SEC_FETCH_DEST => 'empty' ],
);
for my $case (@background) {
	my ($name, %header) = @$case;
	my ($head, $page) = get($q, %header);
	like($head, qr/^Status: 401/mi, "$name: status 401");
	unlike($head, qr/^WWW-Authenticate:/mi, "$name: no Basic auth popup");
	unlike($head, qr/^Set-Cookie:/mi, "$name: no cookie is touched");
	like($page, qr/name="httpd_password"/, "$name: the login page is the content");
}
for my $dest ('document', 'iframe', 'frame') {
	my ($head) = get($q, HTTP_SEC_FETCH_DEST => $dest, HTTP_ACCEPT => '*/*');
	unlike($head, qr/^Status:/mi, "page request ($dest): status 200");
}

# --- The page never touches the session cookie (it cannot know if it is valid)
for my $query ($q, 'loggedout=1', '', 'req=/admin/dologin&qs=t=/admin/system/index.cgi') {
	my ($head) = get($query);
	unlike($head, qr/^Set-Cookie:/mi, "no cookie is set or removed ('$query')");
}

# --- All languages have the texts
my @keys = qw(TITLE LABEL_USER LABEL_PASS BTN_LOGIN BTN_SHOW BTN_HIDE ERR_FAILED MSG_LOGGEDOUT);
my %text;
for my $file (sort glob("$root/templates/system/lang/language_*.ini")) {
	my ($lang) = $file =~ /language_(\w+)\.ini$/;
	my ($section) = slurp($file) =~ /^\[LOGIN\]\s*\n(.*?)(?=^\[|\z)/ms;
	ok(defined $section, "$lang: section [LOGIN] exists") or next;
	for my $key (@keys) {
		my @value = $section =~ /^\Q$key\E\s*=\s*"?(.*?)"?\s*$/mg;
		is(scalar @value, 1, "$lang: LOGIN.$key exists once");
		isnt($value[0] // '', '', "$lang: LOGIN.$key has a text");
		$text{$lang}{$key} = $value[0];
	}
	like(slurp($file), qr/^LOGOUT\s*=\s*\S/m, "$lang: text of the sign-out button exists");
}
ok(scalar(keys %text) >= 5, 'language files found');
for my $lang (sort keys %text) {
	lang($lang);
	my (undef, $page) = get('req=/admin/dologin&qs=t=/admin/system/index.cgi');
	unlike($page, qr/LOGIN\.\w+|TMPL_/, "$lang: the page has no unfilled text");
	like($page, qr/<html lang="$lang">/, "$lang: the page states its language");
	like($page, qr/role="alert">[^<]{3,}</, "$lang: the message for a wrong password has a text");
}

is(slurp("$home/stderr.log"), '', 'no warnings');

# --- A damaged general.json must not lock everybody out
lang('en');
for my $damage ('{ "Base": ', '') {
	spew("$home/config/system/general.json", $damage);
	my ($head, $page) = get('req=/admin/system/index.cgi&qs=a=1');
	like($head, qr{^Content-Type: text/html}mi, 'damaged general.json: the login page still appears');
	like($page, qr/name="httpd_password"/, 'damaged general.json: with the form');
	is(target($page), '/admin/system/index.cgi?a=1', 'damaged general.json: the requested page is kept');
	like($page, qr/<html lang="en">/, 'damaged general.json: in English');
}

# --- Apache configuration: pages and terminal use the same login settings
my $conf = slurp("$root/system/apache2/conf-available/loxberry-formlogin.conf");
my ($pages) = $conf =~ m{^\t<Directory [^>]*htmlauth>\n(.*?)^\t</Directory>}ms;
my ($terminal) = $conf =~ m{^\t<Location /admin/system/tools/terminal>\n(.*?)^\t</Location>}ms;
ok(defined $pages && $pages =~ /AuthType form/, 'login settings of the pages found');
is($terminal, $pages, 'the terminal has the same login settings as the pages');
like($conf, qr{\A(?:#[^\n]*\n|\s*\n)*<IfFile \$\{LBHOMEDIR\}/sbin/apache-session-secret\.sh>}, 'the configuration only applies while the key script exists');
ok(-x "$root/sbin/apache-session-secret.sh", 'the key script is executable');
ok(-x "$root/webfrontend/html/system/login.cgi", 'the login page is executable');

done_testing();

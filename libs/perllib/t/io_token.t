#!/usr/bin/env perl
# LoxBerry::IO mit Authmethod "token" (#1211): Token-Weg, Rückfall auf Basic Auth,
# und unveränderter Basic-Auth-Weg. Kein Netz - Auth-Transport und LWP sind gefälscht.
use strict;
use warnings;
use Test::More;
use FindBin;
use File::Spec;
use File::Path qw( make_path );

my $home;
BEGIN {
	require File::Temp;
	$home = File::Temp::tempdir( CLEANUP => 1 );
	$ENV{LBHOMEDIR} = $home;
}

make_path("$home/config/system");
make_path("$home/data/system");

open( my $gfh, '>', "$home/config/system/general.json" ) or die $!;
print $gfh <<'GENERALJSON';
{
  "Base": { "Lang": "de", "Version": "4.0.0.15" },
  "Miniserver": {
    "1": {
      "Name": "MS Basic", "Ipaddress": "192.0.2.10",
      "Admin": "loxberry", "Pass": "secret",
      "Credentials": "loxberry:secret",
      "Admin_raw": "loxberry", "Pass_raw": "secret",
      "Credentials_raw": "loxberry:secret",
      "Port": 80, "Porthttps": 443, "Preferhttps": 0
    },
    "2": {
      "Name": "MS Token", "Ipaddress": "192.0.2.11",
      "Admin": "loxberry", "Pass": "secret",
      "Credentials": "loxberry:secret",
      "Admin_raw": "loxberry", "Pass_raw": "secret",
      "Credentials_raw": "loxberry:secret",
      "Port": 80, "Porthttps": 443, "Preferhttps": 0,
      "Authmethod": "Token"
    }
  }
}
GENERALJSON
close($gfh);

use lib File::Spec->catdir( $FindBin::Bin, '..' );
use LoxBerry::System;
use LoxBerry::IO;
use LoxBerry::Auth;

$LoxBerry::Auth::store_file = "$home/data/system/tokens.json";

my %ms = LoxBerry::System::get_miniservers();
is( $ms{1}{Authmethod}, 'basicauth', 'ohne Schlüssel: basicauth' );
is( $ms{2}{Authmethod}, 'token',     'Token (gross geschrieben) wird zu token' );

# --- Fake Miniserver für LoxBerry::Auth -------------------------------------
my $KEY = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
my %b = ( gettoken => 'ok', getkey => 'ok', cmd => 'ok' );
my @authcalls;
$LoxBerry::Auth::transport = sub {
	my ($url, %o) = @_;
	push @authcalls, $url;
	if ($url =~ m{/jdev/cfg/api$}) {
		return (200, q({"LL": { "control": "dev/cfg/api", "value": "{'snr': 'AA:BB:CC:00:11:22', 'version':'17.3.11.23'}", "Code": "200"}}), '200 OK');
	}
	if ($url =~ m{/jdev/sys/getkey2/}) {
		return (undef, undef, 'timed out') if ($b{getkey} eq 'unreachable');
		return (200, '{"LL":{"control":"dev/sys/getkey2","code":"200","value":{"key":"' . $KEY . '","salt":"41B0A8F1","hashAlg":"SHA256"}}}', '200 OK');
	}
	if ($url =~ m{/jdev/sys/gettoken/}) {
		return (401, '<html>401</html>', '401 Unauthorized') if ($b{gettoken} eq '401');
		return (200, '{"LL":{"code":"200","value":{"token":"tokNR","validUntil":999999999,"tokenRights":4}}}', '200 OK')
			if ($b{gettoken} eq 'missingright');
		return (200, '{"LL":{"control":"dev/sys/gettoken","code":"200","value":{"token":"tokIO","key":"' . $KEY
		           . '","validUntil":999999999,"tokenRights":1924}}}', '200 OK');
	}
	if ($url =~ m{/dev/sps/io/}) {
		return (undef, undef, 'Connection refused') if ($b{cmd} eq 'unreachable');
		return (404, '<html>404</html>', '404 Not Found') if ($b{cmd} eq '404');
		return (403, '<html>403</html>', '403 Forbidden') if ($b{cmd} eq '403');
		return (200, '<?xml version="1.0" encoding="utf-8"?><LL control="dev/sps/io/VI1/42" value="42" Code="200"/>', '200 OK');
	}
	return (404, 'not found', '404 Not Found');
};

# --- Fake LWP für den Basic-Auth-Weg ----------------------------------------
my @lwpcalls;
{
	no warnings qw( redefine once );
	require LWP::UserAgent;
	require HTTP::Response;
	*LWP::UserAgent::get = sub {
		my ($self, $url) = @_;
		push @lwpcalls, $url;
		my $r = HTTP::Response->new(200, 'OK');
		$r->content('<?xml version="1.0" encoding="utf-8"?><LL control="dev/sps/io/VI1/7" value="7" Code="200"/>');
		return $r;
	};
}

# --- Basic-Auth-Miniserver: unverändert -------------------------------------
@authcalls = (); @lwpcalls = ();
my ($v, $c, $raw) = mshttp_call(1, '/dev/sps/io/VI1/7');
is( $v, '7',   'MS1: Wert über Basic Auth' );
is( $c, '200', 'MS1: Code' );
is( scalar @authcalls, 0, 'MS1: LoxBerry::Auth wird gar nicht gefragt' );
like( $lwpcalls[0], qr{^http://loxberry:secret\@192\.0\.2\.10:80/dev/sps/io/VI1/7$}, 'MS1: FullURI mit Zugangsdaten' );

# --- Token-Miniserver: Gutfall ---------------------------------------------
@authcalls = (); @lwpcalls = ();
($v, $c, $raw) = mshttp_call(2, '/dev/sps/io/VI1/42');
is( $v, '42',  'MS2: Wert über Token' );
is( $c, '200', 'MS2: Code aus der LL-Antwort' );
is( scalar @lwpcalls, 0, 'MS2: kein Basic-Auth-Aufruf' );
my ($cmdurl) = grep { m{/dev/sps/io/} } @authcalls;
like( $cmdurl, qr{^http://192\.0\.2\.11:80/dev/sps/io/VI1/42\?autht=[0-9a-f]{64}&user=loxberry$}, 'MS2: signierte URL ohne Passwort' );
unlike( join(' ', @authcalls), qr/secret/, 'MS2: Passwort steht in keiner URL' );

my ($body, $info) = mshttp_call2(2, '/dev/sps/io/VI1/42');
like( $body, qr/value="42"/, 'mshttp_call2 MS2: Inhalt' );
is( $info->{code}, 200, 'mshttp_call2 MS2: code' );
is( $info->{message}, 'Request ok', 'mshttp_call2 MS2: message' );
is( $info->{authmethod}, 'token', 'mshttp_call2 MS2: authmethod token' );

($body, $info) = mshttp_call2(1, '/dev/sps/io/VI1/7');
is( $info->{authmethod}, 'basicauth', 'mshttp_call2 MS1: authmethod basicauth' );

# --- Umlaute: gleiches Ergebnis mit Token und Basic Auth --------------------
{
	my $xml = "<LL control=\"x\" value=\"K\x{fc}che 21\x{b0}\" Code=\"200\"/>";
	my $bytes = Encode::encode_utf8($xml);
	utf8::upgrade($xml);   # like decoded_content of LWP
	my $type = 'text/xml; charset=utf-8';
	my $transport = $LoxBerry::Auth::transport;
	local $LoxBerry::Auth::transport = sub {
		my @answer = $transport->(@_);
		return $_[0] =~ m{/dev/sps/io/} ? (200, $type =~ /json/ ? $bytes : $xml, '200 OK') : @answer;
	};
	no warnings 'redefine';
	local *LWP::UserAgent::get = sub {
		my $r = HTTP::Response->new(200, 'OK', [ 'Content-Type' => $type ]);
		$r->content($bytes);
		return $r;
	};
	is( ( mshttp_call(2, '/dev/sps/io/x') )[0], ( mshttp_call(1, '/dev/sps/io/x') )[0], 'Umlaute: mshttp_call' );
	is( ( mshttp_call2(2, '/dev/sps/io/x') )[0], ( mshttp_call2(1, '/dev/sps/io/x') )[0], 'Umlaute: mshttp_call2' );
	$type = 'application/json';   # LWP does not decode it
	is( ( mshttp_call(2, '/dev/sps/io/x') )[2], ( mshttp_call(1, '/dev/sps/io/x') )[2], 'Umlaute in JSON: mshttp_call' );
}

# --- Befehl mit 404: kein Rückfall ------------------------------------------
$b{cmd} = '404';
@lwpcalls = ();
($v, $c) = mshttp_call(2, '/dev/sps/io/GIBTSNICHT/1');
is( $c, 404, '404 vom Befehl wird durchgereicht' );
is( scalar @lwpcalls, 0, '404: kein Basic-Auth-Versuch' );

# --- Miniserver nicht erreichbar: kein Rückfall -----------------------------
$b{cmd} = 'unreachable';
@lwpcalls = ();
($v, $c) = mshttp_call(2, '/dev/sps/io/VI1/1');
is( $c, 500, 'nicht erreichbar: 500 wie bei LWP' );
is( scalar @lwpcalls, 0, 'nicht erreichbar: kein Basic-Auth-Versuch' );
($body, $info) = mshttp_call2(2, '/dev/sps/io/VI1/1');
is( $body, undef, 'mshttp_call2 nicht erreichbar: kein Inhalt' );
is( $info->{code}, 500, 'mshttp_call2 nicht erreichbar: code 500' );

# Vierter Wert von _mshttp_call: kam der Befehl sicher nicht an? Nur dann schickt
# mshttp_send_mem denselben Wert beim nächsten Aufruf noch einmal.
is( ( LoxBerry::IO::_mshttp_call(2, '/dev/sps/io/VI1/1') )[3], 0, 'Befehl ohne Antwort: kann angekommen sein' );
$b{cmd} = 'ok';
$b{getkey} = 'unreachable';
is( ( LoxBerry::IO::_mshttp_call(2, '/dev/sps/io/VI1/1') )[3], 1, 'kein Schlüssel: Befehl wurde nie gesendet' );
$b{getkey} = 'ok';

# --- Download in eine Datei: Bytes unverändert, deshalb Basic Auth ----------
@authcalls = (); @lwpcalls = ();
($body, $info) = mshttp_call2(2, '/any/file', filename => "$home/download.bin");
is( $info->{authmethod}, 'basicauth', 'Download in Datei: Basic Auth' );
is( scalar @authcalls, 0, 'Download in Datei: kein Token-Versuch' );
ok( -s "$home/download.bin", 'Download in Datei: Inhalt geschrieben' );

# --- Falsches Passwort: kein Basic Auth, keine zweite Anfrage --------------
$b{cmd} = 'ok';
$b{gettoken} = '401';
unlink $LoxBerry::Auth::store_file, "$LoxBerry::Auth::store_file.pause";
LoxBerry::Auth::_cache_clear();
@authcalls = (); @lwpcalls = ();
{
	my $stderr = '';
	my $notreached;
	{
		local *STDERR;
		open( STDERR, '>', \$stderr ) or die;
		($v, $c, $raw, $notreached) = LoxBerry::IO::_mshttp_call(2, '/dev/sps/io/VI1/7');
		($body, $info) = mshttp_call2(2, '/dev/sps/io/VI1/7');
	}
	is( $c, 401, 'falsches Passwort: Code 401 wie bei Basic Auth' );
	is( $notreached, 1, 'falsches Passwort: mshttp_send_mem sendet den Wert später noch einmal' );
	is( $info->{code}, 401, 'falsches Passwort: mshttp_call2 meldet 401' );
	like( $info->{message}, qr/refused user and password, next attempt at/, 'falsches Passwort: Grund und Zeitpunkt' );
	is( scalar @lwpcalls, 0, 'falsches Passwort: kein Basic-Auth-Versuch' );
	is( scalar( grep { m{/gettoken/} } @authcalls ), 1, 'falsches Passwort: nur eine Anmeldung' );
	my @lines = ( $stderr =~ /refuses user and password/g );
	is( scalar @lines, 1, 'falsches Passwort: einmal je Prozess gemeldet' );
}

# --- Token nicht nutzbar (Recht fehlt): Rückfall auf Basic Auth -------------
$b{gettoken} = 'missingright';
unlink $LoxBerry::Auth::store_file, "$LoxBerry::Auth::store_file.pause";
LoxBerry::Auth::_cache_clear();
@authcalls = (); @lwpcalls = ();
my $stderr = '';
{
	local *STDERR;
	open( STDERR, '>', \$stderr ) or die;
	($v, $c) = mshttp_call(2, '/dev/sps/io/VI1/7');
	mshttp_call(2, '/dev/sps/io/VI1/7');
}
is( $v, '7', 'Rückfall: Wert über Basic Auth' );
is( scalar @lwpcalls, 2, 'Rückfall: beide Aufrufe über Basic Auth' );
is( scalar( grep { m{/gettoken/} } @authcalls ), 1, 'Rückfall: nur ein Token geholt' );
my @lines = ( $stderr =~ /using Basic Auth/g );
is( scalar @lines, 1, 'Rückfall wird nur einmal je Prozess gemeldet' );
like( $stderr, qr/missingright/, 'Meldung nennt den Grund' );

# --- Dateisystem und Statistik: gleich Basic Auth (Token wird dort abgelehnt) -
$b{gettoken} = 'ok';
$b{cmd} = 'ok';
unlink $LoxBerry::Auth::store_file, "$LoxBerry::Auth::store_file.pause";
LoxBerry::Auth::_cache_clear();
foreach my $cmd ( '/dev/fslist/prog', '/dev/fsget/log/def.log', 'dev/fslist/log', '/jdev/fslist/prog', '/stats', '/stats/', '/stats/abc.201301.xml' ) {
	@authcalls = (); @lwpcalls = ();
	mshttp_call(2, $cmd);
	is( scalar @authcalls, 0, "$cmd: LoxBerry::Auth wird nicht gefragt" );
	is( scalar @lwpcalls,  1, "$cmd: über Basic Auth" );
}
@authcalls = (); @lwpcalls = ();
mshttp_call(2, '/dev/sps/io/statsVI/1');
is( scalar @lwpcalls, 0, 'ähnlicher Name (statsVI) bleibt beim Token' );

# --- 403 vom Befehl: Rückfall auf Basic Auth, einmal gemeldet ---------------
$b{cmd} = '403';
@lwpcalls = ();
$stderr = '';
{
	local *STDERR;
	open( STDERR, '>', \$stderr ) or die;
	($v, $c) = mshttp_call(2, '/dev/sps/io/VI1/7');
	($body, $info) = mshttp_call2(2, '/dev/sps/io/VI1/7');
}
is( $v, '7', '403: Wert über Basic Auth' );
is( scalar @lwpcalls, 2, '403: beide Aufrufe über Basic Auth' );
is( $info->{authmethod}, 'basicauth', '403: mshttp_call2 über Basic Auth' );
@lines = ( $stderr =~ /not allowed with the token/g );
is( scalar @lines, 1, '403: nur einmal je Prozess gemeldet' );

done_testing();

#!/usr/bin/perl
# Tests fuer webfrontend/htmlauth/system/report.cgi (Schwaerzen, Repo-Erkennung, Log-Zugriff)
# Kein Netzwerk, schreibt nur in ein temporaeres Verzeichnis.
#
# Aufruf:
#   RP_CGI=/pfad/zu/report.cgi perl -I<perllib> testreport_cgi.pl
use utf8;
use strict;
use warnings;
use Test::More;
use JSON;
use Encode;
no warnings "once";
use File::Temp qw(tempdir);
use File::Path qw(make_path);

Test::More->builder->output(*STDOUT);
Test::More->builder->failure_output(*STDERR);
binmode(STDOUT, ':utf8');

my $cgi = $ENV{RP_CGI} // "$ENV{LBHOMEDIR}/webfrontend/htmlauth/system/report.cgi";
require $cgi;

my $tmp = tempdir(CLEANUP => 1);

sub writefile {
	my ($path, $content) = @_;
	open(my $fh, '>:raw', $path) or die "$path: $!";
	print $fh Encode::encode('UTF-8', $content);
	close($fh);
}

# --- Geheimnisse aus Core-Konfiguration ---
writefile("$tmp/general.json", encode_json_chars({
	Miniserver => {
		1 => { Admin => 'admin', Pass => 'p%40ss%C3%A4wort', Pass_raw => 'p@ssäwort', Credentials => 'admin:p%40ss%C3%A4wort', Credentials_raw => 'admin:p@ssäwort', Ipaddress => '192.168.30.11' },
	},
	Mqtt => { Brokeruser => 'loxberry', Brokerpass => 'mqttGeheim1', Brokerhost => 'localhost' },
	Base => { Lang => 'de' },
}));
writefile("$tmp/telegram.json", '{"BOT_TOKEN":"123456:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA","ACTIVATE_TELEGRAM":1}');
writefile("$tmp/broken.json", '{ kaputt');

# --- Plugin-Konfigurationen ---
make_path("$tmp/plugins/weather/sub");
writefile("$tmp/plugins/weather/weather.cfg", "[SERVER]\nAPIKEY=wx_ApiKey_4711\nUNITS=metric\nENABLED=true\n");
writefile("$tmp/plugins/weather/sub/cloud.json", '{"account":{"user":"me","client_secret":"cs-0815-xyz","refresh_token":"rt.ABCDEFGH"}}');
writefile("$tmp/plugins/weather/notes.yaml", "token: \"yamlToken99\"\nport: 1883\n");

@main::RP_SECRETFILES = ("$tmp/general.json", "$tmp/telegram.json", "$tmp/broken.json", "$tmp/missing.json");
$main::RP_PLUGINCONFIGDIR = "$tmp/plugins";

my $secrets = rp_secrets();
my %s = map { $_ => 1 } @$secrets;

ok($s{'p@ssäwort'}, 'secret_pass_raw');
ok($s{'p%40ss%C3%A4wort'}, 'secret_pass_urlencoded');
ok($s{'admin:p@ssäwort'}, 'secret_credentials');
ok($s{'mqttGeheim1'}, 'secret_mqtt');
ok($s{'wx_ApiKey_4711'}, 'secret_plugin_ini');
ok($s{'cs-0815-xyz'}, 'secret_plugin_json_nested');
ok($s{'rt.ABCDEFGH'}, 'secret_plugin_refresh_token');
ok($s{'yamlToken99'}, 'secret_plugin_yaml');
ok(!$s{'metric'}, 'no_secret_units');
ok(!$s{'true'}, 'no_secret_bool');
ok(!$s{'loxberry'}, 'no_secret_username');
ok(!$s{'192.168.30.11'}, 'no_secret_ip');
ok(!$s{'loxberry'}, 'no_secret_common_default_password');
ok(!$s{'strict'}, 'no_secret_cookie_setting');
ok(!$s{'/opt/loxberry/data/key.pem'}, 'no_secret_path');
ok(!$s{'${INFLUX_PASS}'}, 'no_secret_envref');
ok(!grep({ length($secrets->[$_]) < length($secrets->[$_ + 1]) } 0 .. $#$secrets - 1), 'longest_first');

# --- Schwaerzen ---
sub red { rp_redact($_[0], $secrets) }

is(red('connect with p@ssäwort now'), 'connect with *** now', 'redact_known_value');
is(red('http://admin:p%40ss%C3%A4wort@192.168.30.11/dev/sps'), 'http://***@192.168.30.11/dev/sps', 'redact_credentials_in_url');
is(red('http://user:other@host/x'), 'http://user:***@host/x', 'redact_unknown_url_password');
is(red('mqtt pass mqttGeheim1'), 'mqtt pass ***', 'redact_mqtt');
is(red('<INFO> Password: hunter2xx'), '<INFO> Password: ***', 'redact_password_pattern');
is(red('{"apikey": "abcdef123"}'), '{"apikey": "***"}', 'redact_json_apikey');
is(red('api_key=zzz999&units=metric'), 'api_key=***&units=metric', 'redact_api_key_param');
is(red('GET https://api.example.com/data?lat=1&appid=0123456789abcdef&lang=de'), 'GET https://api.example.com/data?lat=1&appid=***&lang=de', 'redact_query_appid');
is(red('https://x.org/?key=secretvalue'), 'https://x.org/?key=***', 'redact_query_key');
is(red('Authorization: Bearer abcdefghijklmnop'), 'Authorization: Bearer ***', 'redact_bearer');
is(red('bot 987654321:BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB send'), 'bot *** send', 'redact_telegram_token_pattern');
is(red('key AIzaSyA1234567890abcdefghijklmnopqrstuv'), 'key ***', 'redact_google_key');
is(red('jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijklmnop'), 'jwt ***', 'redact_jwt');
is(red('mail to max.mustermann@example.com failed'), 'mail to ***@*** failed', 'redact_email');
is(red('Cloud dns.loxonecloud.com/504F94A0B1C2 ok'), 'Cloud dns.loxonecloud.com/*** ok', 'redact_cloud_serial');
is(red('refresh rt.ABCDEFGH and cs-0815-xyz'), 'refresh *** and ***', 'redact_plugin_values');
is(red('access_token=foo.bar.baz'), 'access_token=***', 'redact_access_token');
is(red('Temperatur 21.5 °C, Status OK'), 'Temperatur 21.5 °C, Status OK', 'no_false_positive_plain');
is(red('Passwort geändert'), 'Passwort geändert', 'no_false_positive_word');
is(red('log at /opt/loxberry/log/x.log'), 'log at /opt/loxberry/log/x.log', 'no_redact_loxberry_path');
is(red('admin_password = loxberry'), 'admin_password = ***', 'default_password_by_pattern');

my $deep = rp_redact_deep({ a => [ 'x mqttGeheim1' ], b => 'ok' }, $secrets);
is($deep->{a}[0], 'x ***', 'redact_deep');

# --- GitHub-Repo aus Plugin-Links ---
is(rp_github_repo('https://raw.githubusercontent.com/jan21493/LoxBerry-Plugin-Weather4Lox/v4-prod/release.cfg'), 'jan21493/LoxBerry-Plugin-Weather4Lox', 'repo_raw');
is(rp_github_repo('', undef, 'https://github.com/Strike1988/LoxBerry-Plugin-Matter4Lox'), 'Strike1988/LoxBerry-Plugin-Matter4Lox', 'repo_website');
is(rp_github_repo('https://github.com/a/b.git'), 'a/b', 'repo_dotgit');
is(rp_github_repo('https://music-server.net/download/release.cfg', 'https://www.loxwiki.eu/x'), '', 'repo_none');

# --- Log-Zugriff nur unter dem Log-Verzeichnis ---
make_path("$tmp/log/plugins/x");
my @lines = map { "<INFO> Zeile $_" } 1..400;
writefile("$tmp/log/plugins/x/test.log", join("\n", @lines) . "\n<ERROR> token=abc12345<br>\n");
writefile("$tmp/outside.log", "geheim\n");
$main::RP_LOGROOT = "$tmp/log/";
my $tail = rp_tail("$tmp/log/plugins/x/test.log");
my @t = split /\n/, $tail;
is(scalar(@t), $main::RP_LOGLINES, 'tail_linecount');
is($t[-1], '<ERROR> token=abc12345', 'tail_strips_br');
is(red($t[-1]), '<ERROR> token=***', 'tail_redacted');
ok(!defined rp_tail("$tmp/outside.log"), 'tail_outside_refused');
ok(!defined rp_tail("$tmp/log/../outside.log"), 'tail_dotdot_refused');
ok(!defined rp_tail("$tmp/log/missing.log"), 'tail_missing');

done_testing();

sub encode_json_chars { return Encode::decode('UTF-8', JSON->new->utf8->canonical->encode($_[0])) }

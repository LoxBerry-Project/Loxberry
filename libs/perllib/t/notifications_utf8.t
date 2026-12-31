#!/usr/bin/env perl
# LoxBerry::Log notifications: umlauts and special characters are encoded exactly once,
# whether the caller hands over UTF-8 bytes (Perl, PHP, Bash, MQTT gateway) or
# characters ("use utf8", Python library)
use strict;
use warnings;
use Test::More;
use Cwd qw(abs_path);
use Encode qw(decode encode);
use FindBin;
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);

eval { require DBD::SQLite; require HTML::Template; require HTML::Entities; require JSON; require CGI; 1 }
	or plan skip_all => "DBD::SQLite, HTML::Template, HTML::Entities, JSON and CGI needed";

my $repo = abs_path("$FindBin::Bin/../../..");
my $home = abs_path( tempdir( CLEANUP => 1 ) );
make_path( map { "$home/$_" } qw(config/system data/system log/system_tmpfs templates sbin/notifyproviders) );
copy( "$repo/config/system/general.json.default", "$home/config/system/general.json" ) or die "general.json: $!";
symlink( "$repo/templates/system", "$home/templates/system" ) or die "templates/system: $!";

sub spew {
	my ($file, $content) = @_;
	open( my $fh, '>:raw', $file ) or die "$file: $!";
	print $fh $content;
	close($fh);
}

sub slurp {
	my ($file) = @_;
	open( my $fh, '<:raw', $file ) or return '';
	local $/;
	return scalar <$fh>;
}

spew( "$home/data/system/plugindatabase.json", '{"plugins":{}}' );
spew( "$home/config/system/mail.json", '{"SMTP":{"ACTIVATE_MAIL":"1"},"NOTIFICATION":{"MAIL_SYSTEM_INFOS":"1"}}' );
# Mail provider stub: stores the message as email.pl gets it
spew( "$home/sbin/notifyproviders/email.pl", <<'STUB' );
#!/usr/bin/env perl
use Encode;
use JSON;
my $p = from_json( Encode::decode( 'UTF-8', $ARGV[0] ) );
open( my $fh, '>:raw', "$ENV{LBHOMEDIR}/mail.txt" );
print $fh $p->{MESSAGE};
STUB
chmod 0755, "$home/sbin/notifyproviders/email.pl";

local $ENV{LBHOMEDIR} = $home;
local $ENV{PERL5LIB} = "$repo/libs/perllib";

sub run {
	my ($code) = @_;
	spew( "$home/run.pl", "use LoxBerry::System; use LoxBerry::Log;\n$code\n" );
	return qx("$^X" "$home/run.pl" 2>/dev/null);
}

# What notify.sh and the PHP library do: post to the AJAX handler
sub ajax {
	my ($body) = @_;
	spew( "$home/post", $body );
	local $ENV{REQUEST_METHOD} = 'POST';
	local $ENV{CONTENT_TYPE}   = 'application/x-www-form-urlencoded';
	local $ENV{CONTENT_LENGTH} = length $body;
	return qx("$^X" "$repo/webfrontend/htmlauth/system/ajax/ajax-notification-handler.cgi" 2>/dev/null < "$home/post");
}

sub urlenc {
	my $s = shift;
	$s =~ s/([^A-Za-z0-9])/sprintf('%%%02X', ord $1)/ge;
	return $s;
}

# Perl source of a string with exactly these characters
sub literal { return '"' . join( '', map { sprintf( '\x{%x}', ord ) } split //, shift ) . '"' }

sub db {
	my $dbh = DBI->connect( "dbi:SQLite:dbname=$home/data/system/notifications_sqlite.dat", '', '', { RaiseError => 1 } );
	$dbh->{sqlite_unicode} = 1;
	return $dbh;
}

# Checks storage, the JSON of the AJAX handler and the HTML block of one notification
sub check {
	my ($name, $text) = @_;
	my ($stored) = db()->selectrow_array("SELECT message FROM notifications WHERE name = '$name'");
	is( $stored, $text, "$name: stored once encoded" );

	my $json = ajax("action=get_notifications&package=demo&name=$name");
	$json =~ s/^.*?\r?\n\r?\n//s;
	my $list = eval { JSON->new->utf8->decode($json) } || [];
	is( $list->[0]{CONTENTRAW}, $text, "$name: JSON" );

	my $html = run("print LoxBerry::Log::get_notifications_html('demo', '$name');");
	my ($shown) = $html =~ m{<div class="lb-notify-message">(.*?)</div>}s;
	my $want = HTML::Entities::encode_entities( $text, '<>&"' );
	$want =~ s/\n/<br>\n/g;
	is( $shown, encode( 'UTF-8', $want ), "$name: HTML" );
}

my %text = (
	umlaut => "Geb\x{e4}ude \x{d6}l Stra\x{df}e 0\x{d7}",
	euro   => "Preis 5 \x{20ac}",
	emoji  => "Alarm \x{1F6A8} \x{fc}ber",
	ascii  => "plain text",
	lines  => "Zeile \x{e4}\nZeile 2 & \"x\" < 3",
);

foreach my $key ( sort keys %text ) {
	my $text  = $text{$key};
	my $bytes = encode( 'UTF-8', $text );

	unlink "$home/mail.txt";
	run( "notify('demo', '${key}_bytes', " . literal($bytes) . ");" );
	check( "${key}_bytes", $text );
	is( slurp("$home/mail.txt"), $bytes, "${key}_bytes: mail" );

	unlink "$home/mail.txt";
	run( "my \$m = " . literal($text) . "; utf8::upgrade(\$m); notify('demo', '${key}_chars', \$m);" );
	check( "${key}_chars", $text );
	is( slurp("$home/mail.txt"), $bytes, "${key}_chars: mail" );

	ajax( "action=notifyext&PACKAGE=demo&NAME=${key}_ajax&SEVERITY=6&MESSAGE=" . urlenc($bytes) );
	check( "${key}_ajax", $text );
}

# Latin-1 bytes which are not valid UTF-8
run( q{notify('demo', 'latin1', "Geb\xe4ude");} );
check( 'latin1', "Geb\x{e4}ude" );

# Further attributes, and the caller's data stays usable
my $out = run( q{my %n = ( PACKAGE => 'demo', NAME => 'attr', MESSAGE => "Geb\xc3\xa4ude", SEVERITY => 6, room => "K\xc3\xbcche" );}
	. q{LoxBerry::Log::notify_ext(\%n); my ($r) = get_notifications('demo', 'attr');}
	. q{print join('|', $r->{room}, $r->{CONTENTRAW}, $n{MESSAGE}, $n{room});} );
is( $out, "K\xc3\xbcche|Geb\xc3\xa4ude|Geb\xc3\xa4ude|K\xc3\xbcche", 'get_notifications returns UTF-8 bytes, caller data unchanged' );

# Entry stored double encoded by an older version: shown correctly, database not rewritten
my $old = "Geb\x{c3}\x{a4}ude";
db()->do( "INSERT INTO notifications (PACKAGE, NAME, MESSAGE, SEVERITY) VALUES ('demo', 'old', ?, 6)", undef, $old );
my $html = run( q{print LoxBerry::Log::get_notifications_html('demo');} );
unlike( $html, qr/\xc3\x83/, 'whole list: nothing double encoded' );
like( $html, qr{lb-notify-message">Preis 5 \xe2\x82\xac<}, 'whole list: euro sign' );
is( scalar( () = $html =~ /Geb\xc3\xa4ude/g ), 6, 'whole list: all entries with this word, the old one included' );
is( ( db()->selectrow_array("SELECT message FROM notifications WHERE name = 'old'") )[0], $old, 'old entry unchanged in the database' );

done_testing();

#!/usr/bin/perl

# Problem melden: sammelt Systemdaten, Healthcheck und Logs fuer ein GitHub-Issue
# bzw. eine Discussion. Der Browser baut daraus das vorausgefuellte Formular.
# AJAX-Aktionen (POST action=...): info, logs
# Passwoerter, Tokens und Zugangsdaten werden vor der Ausgabe geschwaerzt.

##########################################################################
# Modules
##########################################################################

use LoxBerry::System;
use CGI;
use JSON;
use Encode qw(decode);
use Cwd qw(abs_path);
use File::Basename qw(basename);
use warnings;
use strict;

##########################################################################
# Variables
##########################################################################

# Ueberschreibbar fuer Tests
our @RP_SECRETFILES = (
	"$lbsconfigdir/general.json",
	"$lbsconfigdir/mail.json",
	"$lbsconfigdir/telegram.json",
);
our $RP_HEALTHFILES = [ '/dev/shm/healthcheck.json', "$lbhomedir/log/system/healthcheck.json" ];
our $RP_LOGROOT = "$lbhomedir/log/";
our $RP_PLUGINCONFIGDIR = "$lbhomedir/config/plugins";

# Schluessel, deren Werte als geheim gelten (Core- und Plugin-Konfiguration)
our $RP_SECRETKEY = qr/pass|pwd|cred|token|secret|api.?key|psk|private|auth.?key|access.?key|client.?id|bearer|(?:^|[_.\-])key$|^key/i;

# Werte, die zwar unter einem Geheimnis-Schluessel stehen koennen (Standardpasswoerter),
# aber zu haeufig sind, um sie ueberall zu ersetzen. Hinter password= usw. greifen die Muster trotzdem.
our %RP_COMMONWORDS = map { $_ => 1 } qw(loxberry admin administrator root pi user guest test password passwort changeme default secret strict lax none);

our $RP_MAXLOGS  = 5;       # Logs pro Bericht
our $RP_LOGLINES = 150;     # Zeilen pro Log (Ende der Datei)
our $RP_LOGBYTES = 65536;   # gelesener Dateischluss

our $REDACTED = '***';

our $cgi;
our %response;
our %SL;
# Seitentitel, liest LoxBerry::Web::head() aus $main::template_title
our $template_title;

main() unless caller;

##########################################################################
# Main program
##########################################################################

sub main
{
	$cgi = CGI->new;
	%response = ( error => -1, message => "Unspecified error" );

	my $action = $cgi->param('action') // '';
	if ($action ne '') {
		rp_action($action, scalar $cgi->param('keys'));
		jsonresponse();
	}

	form();
	exit(0);
}

sub rp_action
{
	my ($action, $keys) = @_;
	my $secrets = rp_secrets();

	if ($action eq 'info') {
		%response = (
			error   => 0,
			system  => rp_redact(rp_systeminfo(), $secrets),
			plugins => rp_plugins(),
			health  => rp_redact_deep(rp_health(), $secrets),
			logs    => rp_loglist(),
		);
		return;
	}
	if ($action eq 'logs') {
		my @keys = grep { /^\d+$/ } split(/,/, $keys // '');
		splice(@keys, $RP_MAXLOGS) if @keys > $RP_MAXLOGS;
		my %bykey = map { $_->{key} => $_ } @{ rp_loglist(1) };
		my @out;
		foreach my $k (@keys) {
			my $log = $bykey{$k} or next;
			my $content = rp_tail($log->{file});
			next if !defined $content;
			push @out, {
				key     => $log->{key},
				package => $log->{package},
				name    => $log->{name},
				file    => basename($log->{file}),
				content => rp_redact($content, $secrets),
			};
		}
		%response = ( error => 0, logs => \@out );
		return;
	}
	$response{error} = 1;
	$response{message} = "Unknown action";
	return;
}

##########################################################################
# Schwaerzen (fuer Tests per require ladbar)
##########################################################################

# Sammelt geheime Werte aus den Konfigurationsdateien des Core und aller Plugins:
# alle Werte, deren Schluessel nach Passwort, Zugangsdaten, Token oder API-Key klingt.
sub rp_secrets
{
	my %seen;
	foreach my $file (@RP_SECRETFILES, rp_pluginconfigs()) {
		next if !-r $file or -s $file > 262144;
		my $raw = LoxBerry::System::read_file($file);
		next if !defined $raw;
		my $data = eval { JSON->new->utf8->relaxed->decode($raw) };    # Bytes rein, Zeichen raus
		if (ref $data) {
			rp_collect($data, undef, \%seen);
			next;
		}
		# INI/CFG/YAML/ENV: key = value bzw. key: value
		foreach my $line (split /\r?\n/, rp_chars($raw)) {
			next if $line =~ /^\s*[#;]/;
			next if $line !~ /^\s*(?:export\s+)?["']?([\w.\-\[\]]+)["']?\s*[:=]\s*(.*?)\s*$/;
			my ($k, $v) = ($1, $2);
			$v =~ s/^(["'])(.*)\1$/$2/;
			rp_collect($v, $k, \%seen);
		}
	}
	# Laengste zuerst, damit Teilstrings (Pass in Credentials) nichts Halbes stehen lassen
	return [ sort { length($b) <=> length($a) } keys %seen ];
}

sub rp_pluginconfigs
{
	my @files;
	my @dirs = ($RP_PLUGINCONFIGDIR);
	my $depth = 0;
	while (@dirs and $depth++ < 3) {
		my @next;
		foreach my $d (@dirs) {
			opendir(my $dh, $d) or next;
			foreach my $e (readdir $dh) {
				next if $e =~ /^\./;
				my $p = "$d/$e";
				if (-d $p and !-l $p) {
					push @next, $p;
				} elsif (-f $p and $e =~ /\.(?:json|cfg|ini|conf|ya?ml|env|txt)$/i) {
					push @files, $p;
				}
			}
			closedir($dh);
		}
		@dirs = @next;
	}
	return @files;
}

sub rp_collect
{
	my ($node, $key, $seen) = @_;
	if (ref $node eq 'HASH') {
		rp_collect($node->{$_}, $_, $seen) for keys %$node;
	} elsif (ref $node eq 'ARRAY') {
		rp_collect($_, $key, $seen) for @$node;
	} elsif (defined $node and !ref $node and defined $key) {
		return if $key !~ $RP_SECRETKEY;
		my $v = rp_chars("$node");
		return if length($v) < 4;
		return if $v =~ /^(?:true|false|null|none|yes|no|on|off|enabled?|disabled?)$/i;
		return if $RP_COMMONWORDS{lc $v} or lc($v) eq lc(LoxBerry::System::lbhostname() // '');
		# Dateipfade und Umgebungsverweise sind keine Geheimnisse
		return if $v =~ m{^(?:/|~/|\$\{|\$[A-Z_]+$|%2F)}i;
		$seen->{$v} = 1;
		# Auch URL-kodiert (Pass vs. Pass_raw)
		my $enc = rp_urlencode($v);
		$seen->{$enc} = 1 if $enc ne $v;
	}
	return;
}

sub rp_urlencode
{
	my ($s) = @_;
	my $b = Encode::encode('UTF-8', $s);
	$b =~ s/([^A-Za-z0-9\-._~])/sprintf("%%%02X", ord($1))/ge;
	return $b;
}

# Schwaerzt bekannte Geheimnisse und typische Muster in einem Text (Zeichen-String).
sub rp_redact
{
	my ($text, $secrets) = @_;
	return $text if !defined $text;
	foreach my $s (@{ $secrets || [] }) {
		my $q = quotemeta($s);
		$text =~ s/$q/$REDACTED/g;
	}
	# Zugangsdaten in URLs: scheme://user:pass@host
	$text =~ s{(\b[a-z][a-z0-9+.-]*://[^\s/:@]+):[^\s@/]+@}{$1:$REDACTED\@}gi;
	# Telegram-Bot-Token
	$text =~ s/\b\d{6,}:[A-Za-z0-9_-]{30,}\b/$REDACTED/g;
	# Authorization-Header
	$text =~ s/\b(Bearer|Basic|Token)\s+[A-Za-z0-9._~+\/=-]{8,}/$1 $REDACTED/g;
	# Query-Parameter in URLs (?appid=..., &key=...)
	$text =~ s/([?&](?:key|apikey|api_key|appid|token|access_token|auth|password|pass|pw|secret|sig|signature|code)=)[^&\s"'<>]+/$1$REDACTED/gi;
	# key=value / "key": "value" fuer typische Geheimnis-Schluessel
	$text =~ s/((?:pass(?:word|wd)?|pwd|[a-z_]*token|api[_-]?key|apikey|secret|client[_-]?secret|credentials?|psk|private[_-]?key|access[_-]?key|auth[_-]?key)["']?\s*[:=]\s*["']?)(?!\Q$REDACTED\E)[^\s"'&,;}]+/$1$REDACTED/gi;
	# Bekannte Key-Formate: Google, GitHub, AWS, JWT
	$text =~ s/\bAIza[0-9A-Za-z_-]{35}\b/$REDACTED/g;
	$text =~ s/\bgh[pousr]_[A-Za-z0-9]{30,}\b/$REDACTED/g;
	$text =~ s/\bAKIA[0-9A-Z]{16}\b/$REDACTED/g;
	$text =~ s/\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b/$REDACTED/g;
	# E-Mail-Adressen
	$text =~ s/\b[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b/$REDACTED\@$REDACTED/g;
	# Loxone-Cloud-DNS (enthaelt die Seriennummer des Miniservers)
	$text =~ s{(dns\.loxonecloud\.com/)[0-9A-Fa-f]{12}}{$1$REDACTED}g;
	return $text;
}

sub rp_redact_deep
{
	my ($node, $secrets) = @_;
	if (ref $node eq 'HASH') {
		return { map { $_ => rp_redact_deep($node->{$_}, $secrets) } keys %$node };
	} elsif (ref $node eq 'ARRAY') {
		return [ map { rp_redact_deep($_, $secrets) } @$node ];
	}
	return rp_redact($node, $secrets);
}

##########################################################################
# Daten sammeln
##########################################################################

sub rp_firstline
{
	my ($file) = @_;
	return '' if !-r $file;
	my $c = LoxBerry::System::read_file($file) // '';
	$c =~ s/\0//g;
	$c =~ s/\s+$//;
	($c) = split(/\n/, $c);
	return rp_chars($c // '');
}

sub rp_systeminfo
{
	my $model = rp_firstline('/proc/device-tree/model');
	if ($model eq '') {
		my $vendor = rp_firstline('/sys/class/dmi/id/sys_vendor');
		my $product = rp_firstline('/sys/class/dmi/id/product_name');
		$model = join(' ', grep { $_ ne '' } $vendor, $product);
	}
	my $kernel = qx(uname -r 2>/dev/null) // '';
	my $arch = qx(uname -m 2>/dev/null) // '';
	chomp($kernel, $arch);
	my %os = rp_osrelease();
	my %info = (
		version  => LoxBerry::System::lbversion() // '',
		debian   => rp_firstline('/etc/debian_version'),
		os       => $os{PRETTY_NAME} // '',
		kernel   => $kernel,
		arch     => $arch,
		model    => $model eq '' ? 'unknown' : $model,
		lang     => LoxBerry::System::lblanguage() // '',
	);
	return join("\n", map { "$_: $info{$_}" } qw(version model os debian kernel arch lang));
}

sub rp_osrelease
{
	my %os;
	my $c = LoxBerry::System::read_file('/etc/os-release') // '';
	foreach (split /\n/, $c) {
		$os{$1} = $2 if /^([A-Z_]+)="?(.*?)"?$/;
	}
	return %os;
}

# Plugin-Liste mit dem GitHub-Repo, sofern es sich aus den Update-Links ablesen laesst
sub rp_plugins
{
	my @list;
	foreach my $p (LoxBerry::System::get_plugins()) {
		push @list, {
			title   => rp_chars($p->{PLUGINDB_TITLE} // ''),
			folder  => $p->{PLUGINDB_FOLDER} // '',
			version => rp_chars($p->{PLUGINDB_VERSION} // ''),
			repo    => rp_github_repo($p->{PLUGINDB_RELEASECFG}, $p->{PLUGINDB_PRERELEASECFG}, $p->{PLUGINDB_PLUGIN_WEBSITE}),
		};
	}
	@list = sort { lc($a->{title}) cmp lc($b->{title}) } @list;
	return \@list;
}

sub rp_github_repo
{
	foreach my $url (@_) {
		next if !defined $url or $url eq '';
		return "$1/$2" if $url =~ m{^https?://raw\.githubusercontent\.com/([\w.-]+)/([\w.-]+)/}i;
		if ($url =~ m{^https?://(?:www\.)?github\.com/([\w.-]+)/([\w.-]+?)(?:\.git)?(?:[/?#]|$)}i) {
			return "$1/$2";
		}
	}
	return '';
}

sub rp_health
{
	foreach my $file (@$RP_HEALTHFILES) {
		next if !-r $file;
		my $raw = LoxBerry::System::read_file($file);
		my $h = eval { JSON->new->utf8->decode($raw // '') };
		next if ref $h ne 'HASH';
		my $text = $h->{errorstrings} // '';
		$text =~ s/<[^>]*>//g;
		$text =~ s/&nbsp;/ /g;
		$text =~ s/\s+/ /g;
		$text =~ s/^\s+|\s+$//g;
		return {
			lastupdate => $h->{lastupdate} // '',
			ok         => $h->{ok} // 0,
			errors     => $h->{errors} // 0,
			warnings   => $h->{warnings} // 0,
			text       => $text,
		};
	}
	return { lastupdate => '', ok => 0, errors => 0, warnings => 0, text => '' };
}

# Neuester Log je Paket/Name. Mit $withfile auch der Dateipfad (nur serverintern).
sub rp_loglist
{
	my ($withfile) = @_;
	require LoxBerry::Log;
	my @logs = eval { LoxBerry::Log::get_logs() };
	my (%seen, @list);
	foreach my $l (sort { ($b->{LASTMODIFIEDISO} // '') cmp ($a->{LASTMODIFIEDISO} // '') } @logs) {
		next if !$l->{FILENAME} or !-f $l->{FILENAME};
		my $id = ($l->{PACKAGE} // '') . "\0" . ($l->{NAME} // '');
		next if $seen{$id}++;
		my %e = (
			key      => $l->{KEY},
			package  => rp_chars($l->{PACKAGE} // ''),
			name     => rp_chars($l->{NAME} // ''),
			title    => rp_chars($l->{PLUGINTITLE} // ''),
			modified => $l->{LASTMODIFIEDSTR} // '',
			status   => (defined $l->{STATUS} && $l->{STATUS} ne '') ? int($l->{STATUS}) : undef,
		);
		$e{file} = $l->{FILENAME} if $withfile;
		push @list, \%e;
		last if @list >= 60;
	}
	return \@list;
}

# Ende einer Logdatei, nur innerhalb von $LBHOMEDIR/log
sub rp_tail
{
	my ($file) = @_;
	my $real = abs_path($file);
	my $root = abs_path($RP_LOGROOT) // $RP_LOGROOT;
	my $tmpfsroot = abs_path("$RP_LOGROOT/system_tmpfs") // '';
	return undef if !$real or !-f $real;
	my $inside = index($real, "$root/") == 0 || ($tmpfsroot ne '' && index($real, "$tmpfsroot/") == 0);
	return undef if !$inside;

	open(my $fh, '<:raw', $real) or return undef;
	my $size = -s $fh;
	my $start = $size > $RP_LOGBYTES ? $size - $RP_LOGBYTES : 0;
	seek($fh, $start, 0);
	local $/;
	my $data = <$fh> // '';
	close($fh);
	my @lines = split(/\r?\n/, $data);
	shift @lines if $start > 0;    # angeschnittene erste Zeile
	splice(@lines, 0, @lines - $RP_LOGLINES) if @lines > $RP_LOGLINES;
	my $text = rp_chars(join("\n", @lines));
	# HTML-Reste aus Logs (z. B. <br>) entfernen, Loglevel-Tags wie <INFO> bleiben
	$text =~ s{<br\s*/?>}{}gi;
	return $text;
}

# UTF-8-Bytes in Zeichen wandeln (ungueltige Bytes werden ersetzt)
sub rp_chars
{
	my ($s) = @_;
	return $s if !defined $s or utf8::is_utf8($s);
	return decode('UTF-8', $s, Encode::FB_DEFAULT);
}

##########################################################################
# Ausgabe
##########################################################################

sub jsonresponse
{
	my $status = $response{error} == -1 ? '500 Internal Server Error' : '200 OK';
	print $cgi->header(-type => 'application/json', -charset => 'utf-8', -status => $status, -cache_control => 'no-store');
	print JSON->new->utf8->encode(\%response);
	exit(0);
}

sub form
{
	no warnings 'once';
	require LoxBerry::Web;

	my $helptemplate = "help_report.html";
	my $helplink = "https://wiki.loxberry.de/";

	my $maintemplate = HTML::Template->new(
		filename => "$lbstemplatedir/report.html",
		global_vars => 1,
		loop_context_vars => 1,
		die_on_bad_params => 0,
		%LoxBerry::Web::htmltemplate_options,
	);

	%SL = LoxBerry::System::readlanguage($maintemplate);

	$template_title = $SL{'COMMON.LOXBERRY_MAIN_TITLE'} . ": " . $SL{'REPORT.WIDGETLABEL'};
	LoxBerry::Web::head();
	LoxBerry::Web::pagestart($template_title, $helplink, $helptemplate);
	print $maintemplate->output();
	LoxBerry::Web::pageend();
	LoxBerry::Web::foot();
	return;
}

1;

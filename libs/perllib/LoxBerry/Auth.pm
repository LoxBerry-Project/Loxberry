# Please change version number (numbering after underscore) on EVERY change - keep it two-digits as recommended in perlmodstyle
# Major.Minor represents LoxBerry version (e.g. 0.23 = LoxBerry V0.2.3)

use strict;
use Digest::SHA;
use JSON;
use URI::Escape;
use LoxBerry::System;

package LoxBerry::Auth;

# Imported AFTER the package statement on purpose - the flock/O_* constants
# have to land in this namespace, not in main::
use Fcntl qw( :flock O_RDWR O_CREAT O_EXCL O_NOFOLLOW );

use base 'Exporter';

our @EXPORT_OK = qw (
	auth_method
	get_token
	refresh_token
	kill_token
	token_info
	request
);

our $VERSION = "4.0.0.1";
our $DEBUG = 0;

# Permission bits of the Miniserver token API
our $PERM_ADMIN = 0x01;
our $PERM_WEB   = 0x02;
our $PERM_APP   = 0x04;
our $PERM_SYSWS = 0x100;

# App + Sys-WS: ~3 months lifetime, includes the right to reboot
our $DEFAULT_PERM = 0x104;

# Renew as soon as less than this many seconds are left
our $REFRESH_THRESHOLD = 7 * 86400;

# HTTP timeout in seconds
our $TIMEOUT = 10;

# Below this firmware the token endpoints require application layer encryption
our $MIN_FIRMWARE = "11.2.10.22";

##################################################################
# Pure helpers - no I/O, no state
##################################################################

# Normalise the hashAlg field of getkey2. An empty field means SHA1
# (Miniservers from before the field was introduced).
sub _norm_alg
{
	my ($alg) = @_;
	$alg = defined $alg ? uc($alg) : '';
	$alg =~ s/[^A-Z0-9]//g;
	return 'SHA1'   if ($alg eq '' or $alg eq 'SHA1');
	return 'SHA256' if ($alg eq 'SHA256');
	return undef;
}

sub _hash_hex
{
	my ($alg, $data) = @_;
	return $alg eq 'SHA256' ? Digest::SHA::sha256_hex($data)
	                        : Digest::SHA::sha1_hex($data);
}

# The key from getkey2 is hex encoded and has to be used as raw bytes
sub _hmac_hex
{
	my ($alg, $data, $keyhex) = @_;
	my $key = pack("H*", $keyhex);
	return $alg eq 'SHA256' ? Digest::SHA::hmac_sha256_hex($data, $key)
	                        : Digest::SHA::hmac_sha1_hex($data, $key);
}

# The Miniserver expects the password hash in uppercase
sub _pw_hash
{
	my ($password, $salt, $alg) = @_;
	return uc( _hash_hex($alg, "$password:$salt") );
}

sub _auth_hash
{
	my ($user, $pwhash, $keyhex, $alg) = @_;
	return _hmac_hex($alg, "$user:$pwhash", $keyhex);
}

sub _token_hash
{
	my ($token, $keyhex, $alg) = @_;
	return _hmac_hex($alg, $token, $keyhex);
}

# jdev/cfg/api returns its value as a STRING using single quotes - that is not
# valid JSON and must not be fed to a JSON parser.
sub _parse_api_value
{
	my ($value) = @_;
	return undef if (!defined $value or $value eq '');
	my %out;
	while ( $value =~ /'([^']+)'\s*:\s*(?:'([^']*)'|([^,}\s]+))/g ) {
		$out{$1} = defined $2 ? $2 : $3;
	}
	return undef if (! %out);
	return \%out;
}

sub _fw_supported
{
	my ($fw) = @_;
	return 0 if (!defined $fw or $fw eq '');
	my @is  = split(/\./, $fw);
	my @min = split(/\./, $MIN_FIRMWARE);
	for my $i (0..3) {
		my $a = defined $is[$i]  ? int($is[$i])  : 0;
		my $b = defined $min[$i] ? int($min[$i]) : 0;
		return 1 if ($a > $b);
		return 0 if ($a < $b);
	}
	return 1;
}

# tokenRights is a bitmask; perm 0x104 was measured to return 1924
sub _rights_granted
{
	my ($rights, $bit) = @_;
	return 0 if (!defined $rights or !defined $bit);
	return ( (int($rights) & int($bit)) == int($bit) ) ? 1 : 0;
}

##################################################################
# Result objects
##################################################################

# more: code = HTTP status, slow = only this request was not answered
sub _err
{
	my ($code, $message, %more) = @_;
	print STDERR "LoxBerry::Auth: $code - $message\n" if ($DEBUG);
	return { %more, ok => 0, error => $code, message => $message };
}

##################################################################
# Token store - data/system/tokens.json, 0600, owner loxberry
##################################################################

# Test hook: set this to a temp path to decouple tests from the installation
our $store_file;

sub _store_file
{
	return $store_file if ($store_file);
	if ( defined $LoxBerry::System::lbsdatadir and $LoxBerry::System::lbsdatadir ne '' ) {
		return "$LoxBerry::System::lbsdatadir/tokens.json";
	}
	return "$ENV{LBSDATA}/tokens.json" if ($ENV{LBSDATA});
	return undef;
}

sub _store_decode
{
	my ($content) = @_;
	return {} if (!defined $content or $content !~ /\S/);
	my $data;
	eval { $data = JSON::from_json($content); };
	if ($@ or ref($data) ne 'HASH') {
		print STDERR "LoxBerry::Auth: tokens.json is not readable JSON - starting empty\n" if ($DEBUG);
		return {};
	}
	return $data;
}

sub _store_encode
{
	my ($data) = @_;
	return JSON->new->pretty->canonical(1)->encode($data);
}

# Read the full store under a shared lock. A missing file is an empty store
# and is NOT created here.
sub _store_read
{
	my $file = _store_file();
	return {} if (!$file or ! -e $file);
	my $fh;
	if ( ! CORE::open($fh, '<', $file) ) {
		print STDERR "LoxBerry::Auth: cannot open $file: $!\n" if ($DEBUG);
		return {};
	}
	flock($fh, LOCK_SH);
	my $content = do { local $/; <$fh> };
	close($fh);
	return _store_decode($content);
}

# Read-modify-write under ONE exclusive lock. The callback gets the decoded
# store and mutates it in place. Written only when the content really changed.
# Returns 1 = written, 0 = unchanged, undef = error.
sub _store_update
{
	my ($cb) = @_;
	my $file = _store_file();
	if (!$file) {
		print STDERR "LoxBerry::Auth: no token store path available\n" if ($DEBUG);
		return undef;
	}

	my $fh;
	if ( ! sysopen($fh, $file, O_RDWR | O_CREAT, 0600) ) {
		print STDERR "LoxBerry::Auth: cannot open $file: $!\n" if ($DEBUG);
		return undef;
	}
	if ( ! flock($fh, LOCK_EX) ) {
		print STDERR "LoxBerry::Auth: cannot lock $file: $!\n" if ($DEBUG);
		close($fh);
		return undef;
	}

	my $content = do { local $/; <$fh> };
	my $data    = _store_decode($content);
	my $before  = _store_encode($data);

	$cb->($data);

	my $after = _store_encode($data);
	if ($after eq $before and -s $file) {
		close($fh);
		return 0;
	}

	seek($fh, 0, 0);
	print $fh $after;
	truncate($fh, tell($fh));
	close($fh);   # releases the lock

	chmod 0600, $file;
	eval {
		my ($login, $pass, $uid, $gid) = getpwnam("loxberry");
		chown $uid, $gid, $file if (defined $uid);
	};
	return 1;
}

# Process cache: the token lives in the process, the file is pure persistence
# across restarts. Another process may change the file behind our back - the
# single 401 retry in request() is the safety net for that.
my %tokencache;

sub _cache_clear
{
	%tokencache = ();
	return 1;
}

sub _store_get_token
{
	my ($serial, $user) = @_;
	return undef if (!$serial or !$user);
	my $ck = "$serial|$user";
	return $tokencache{$ck} if (exists $tokencache{$ck});

	my $data = _store_read();
	return undef if (! exists $data->{$serial});
	my $tok = $data->{$serial}{users}{$user};
	$tokencache{$ck} = $tok if ($tok);
	return $tok;
}

sub _store_put_token
{
	my ($serial, $user, $msmeta, $tokendata) = @_;
	return undef if (!$serial or !$user);
	$tokencache{"$serial|$user"} = { %$tokendata };
	return _store_update( sub {
		my ($data) = @_;
		$data->{$serial} = {} if (! exists $data->{$serial});
		foreach my $k (keys %$msmeta) {
			$data->{$serial}{$k} = $msmeta->{$k};
		}
		$data->{$serial}{users} = {} if (! exists $data->{$serial}{users});
		$data->{$serial}{users}{$user} = { %$tokendata };
		# A number belongs to one Miniserver. After an exchange the old serial would
		# be found first, and its token be refused, in every new process.
		foreach my $other (grep { $_ ne $serial } keys %$data) {
			delete $data->{$other}{msnr} if (defined $msmeta->{msnr} and defined $data->{$other}{msnr}
				and $data->{$other}{msnr} eq $msmeta->{msnr});
		}
		return;
	} );
}

# With token: only if it is still this one, another process may have stored a newer
sub _store_del_token
{
	my ($serial, $user, $token) = @_;
	return undef if (!$serial or !$user);
	delete $tokencache{"$serial|$user"};
	return _store_update( sub {
		my ($data) = @_;
		return if (! exists $data->{$serial});
		my $have = $data->{$serial}{users}{$user};
		delete $data->{$serial}{users}{$user}
			if (!defined $token or !$have or ($have->{token} // '') eq $token);
		return;
	} );
}

##################################################################
# Pause after a failure, shared by all processes and by Perl, PHP and Python
#
# Without it every call of every program would ask again: a wrong password then
# gets the LoxBerry locked out by the Miniserver, a missing right issues one
# unused token per call.
#
# The file is in the RAM disk (0600). An entry belongs to Miniserver, user and
# the version of general.json (time and size) the process has read: after saving
# new credentials there is no entry for them, and a daemon still running with
# the old ones keeps its own. Nothing in it is derived from the password.
# Scopes: "" = login and token, "renew" = renewal, "401:..." / "403:..." = this
# kind of command is refused with the token.
# If the file cannot be used, the pause only applies to this process.
##################################################################
our @PAUSE_STEPS = (60, 120, 240, 480, 900);
# Basic Auth does the job meanwhile, so there is no hurry to try the token again
our @PAUSE_STEPS_BASIC = (@PAUSE_STEPS, 1800, 3600);
# One process tries again after a pause, the others wait this long for the result
our $PAUSE_CLAIM = 20;
our $PAUSE_MAX_ENTRIES = 200;

our $pause_file;   # test hook
my %pause_local;

# Users sharing the file: root and loxberry. Any other user has its own.
sub _pause_owners
{
	my $uid = getpwnam("loxberry");
	return defined $uid ? (0, $uid) : (0);
}

sub _pause_file
{
	return $pause_file if ($pause_file);
	return "$store_file.pause" if ($store_file);
	my $name = 'loxberry_token_pause';
	$name .= "_$>" if (! grep { $_ == $> } _pause_owners());
	foreach my $folder ('/run/shm', '/dev/shm') {
		return "$folder/$name.json" if (-d $folder);
	}
	return undef;
}

# The locked file, or undef. The folder is writable for everybody, so links and
# files of strangers are not used.
sub _pause_open
{
	my ($create) = @_;
	my $file = _pause_file();
	return undef if (!$file);
	# Not O_CREAT for an existing file: the kernel (fs.protected_regular) refuses
	# that to root in this folder if the file belongs to loxberry.
	my $fh;
	my $flags = O_RDWR | O_NOFOLLOW;
	if ( ! sysopen($fh, $file, $flags)
	     and ( !$create or ( ! sysopen($fh, $file, $flags | O_CREAT | O_EXCL, 0600)
	                         and ! sysopen($fh, $file, $flags) ) ) ) {
		print STDERR "LoxBerry::Auth: cannot open $file: $!\n" if ($DEBUG);
		return undef;
	}
	my @owners = _pause_owners();
	my $owner = (stat($fh))[4];
	if ( ! grep { $_ == $owner } (@owners, $>) ) {
		print STDERR "LoxBerry::Auth: $file belongs to somebody else\n" if ($DEBUG);
		return undef;
	}
	chown $owners[1], -1, $fh if ($owner == 0 and $> == 0 and @owners > 1);
	return undef if (! flock($fh, LOCK_EX));
	return $fh;
}

# undef: no pause, because the caller brought a password of his own
sub _pause_key
{
	my ($res, %opts) = @_;
	return undef if (defined $opts{password} or !$res->{user});
	return "$res->{msnr}|$res->{user}|$LoxBerry::System::generaljson_id|";
}

sub _pause_decode
{
	my ($fh) = @_;
	my $data = _store_decode( do { local $/; <$fh> } );
	foreach my $name (keys %$data) {
		my $e = $data->{$name};
		delete $data->{$name} if ( ref($e) ne 'HASH'
			or grep { !defined $e->{$_} or $e->{$_} !~ /^\d+$/ } qw( until count ) );
		# The check made strings of the numbers, Python wants numbers back
		$e->{$_} += 0 for ( exists $data->{$name} ? qw( until count ) : () );
	}
	return $data;
}

# ASCII only: names with umlauts are the same in all three languages
sub _pause_encode
{
	my ($data) = @_;
	return JSON->new->ascii(1)->canonical(1)->encode($data);
}

# The entries of a key, { scope => entry } with active and left (seconds)
sub _pause_all
{
	my ($key) = @_;
	return {} if (!defined $key);
	my %data = %pause_local;
	my $file = _pause_file();
	if ( $file and -e $file and my $fh = _pause_open(0) ) {
		%data = ( %data, %{ _pause_decode($fh) } );
		close($fh);
	}
	my %out;
	foreach my $name (keys %data) {
		next if (index($name, $key) != 0);
		my $left = $data{$name}{until} - time;
		# Longer than any pause: the clock was set back
		$out{ substr($name, length($key)) } = { %{ $data{$name} }, left => $left,
			active => ($left > 0 and $left <= $PAUSE_STEPS_BASIC[-1]) ? 1 : 0 };
	}
	return \%out;
}

# Read-modify-write under one lock. Returns the result of the callback.
sub _pause_update
{
	my ($cb) = @_;
	my $fh = _pause_open(1);
	return $cb->(\%pause_local) if (!$fh);

	my $data   = _pause_decode($fh);
	my $before = _pause_encode($data);
	my $result = $cb->($data);
	my @keep = sort { $data->{$b}{until} <=> $data->{$a}{until} }
	           grep { $data->{$_}{until} > time - 86400 } keys %$data;
	splice(@keep, $PAUSE_MAX_ENTRIES) if (@keep > $PAUSE_MAX_ENTRIES);
	my %kept = map { $_ => $data->{$_} } @keep;
	my $after = _pause_encode(\%kept);
	my $ok = 1;
	if ($after ne $before) {
		seek($fh, 0, 0);
		$ok = ( print $fh $after );
		truncate($fh, length($after)) if ($ok);
	}
	$ok = 0 if (! close($fh));   # releases the lock
	return $ok ? $result : $cb->(\%pause_local);
}

# Remember a failure. Another process that failed at the same time counts once.
sub _pause_set
{
	my ($key, $scope, $reason) = @_;
	return if (!defined $key);
	_pause_update( sub {
		my ($data) = @_;
		my $entry = $data->{"$key$scope"} || { count => 0, until => 0 };
		return if ($entry->{until} > time and !$entry->{claim});
		my @steps = $reason eq 'badcredentials' ? @PAUSE_STEPS : @PAUSE_STEPS_BASIC;
		my $count = $entry->{count} + 1;
		$data->{"$key$scope"} = { reason => $reason, count => $count,
			until => time + $steps[ $count > @steps ? -1 : $count - 1 ] };
		return;
	} );
	return;
}

# The pause is over: only the first caller gets 1 and may try again
sub _pause_claim
{
	my ($key, $scope) = @_;
	return _pause_update( sub {
		my ($data) = @_;
		my $entry = $data->{"$key$scope"};
		return 1 if (!$entry);
		return 0 if ($entry->{until} > time and $entry->{until} <= time + $PAUSE_STEPS_BASIC[-1]);
		$entry->{until} = time + $PAUSE_CLAIM;
		$entry->{claim} = 1;
		return 1;
	} );
}

sub _pause_clear
{
	my ($key, $scope) = @_;
	return if (!defined $key);
	delete $pause_local{"$key$scope"};
	_pause_update( sub { delete $_[0]->{"$key$scope"}; return; } ) if ( _pause_all($key)->{$scope} );
	return;
}

# True as long as nothing may be tried
sub _pause_blocks
{
	my ($key, $entry, $scope) = @_;
	return 0 if (!$entry);
	return ( $entry->{active} or ! _pause_claim($key, $scope) ) ? 1 : 0;
}

sub _pause_text
{
	my ($entry) = @_;
	my $left = $entry->{left} > $PAUSE_CLAIM ? $entry->{left} : $PAUSE_CLAIM;
	return sprintf( "next attempt at %02d:%02d:%02d", (localtime(time + $left))[2,1,0] );
}

# No answer, overloaded, or locked out (403, 429): trying again helps, and Basic
# Auth would fail in the same way.
sub _is_temporary
{
	my ($err) = @_;
	return $err->{slow} ? 0 : 1 if ($err->{error} eq 'unreachable');
	return 0 if ($err->{error} ne 'httperror');
	my $code = $err->{code} || 0;
	return ( $code == 403 or $code == 429 or $code >= 500 ) ? 1 : 0;
}

# A refused login (401) counts for all commands of the kind (dev/sps), because a
# lockout is near. A missing right (403) only for the one input or path.
sub _command_scopes
{
	my ($command) = @_;
	my ($path) = split(/\?/, lc($command));
	$path = '' if (!defined $path);
	$path =~ s{^/?j?}{};
	my @parts = split(/\//, $path, -1);
	return map { my $n = $_->[1] > @parts ? scalar(@parts) : $_->[1];
	             $_->[0] . join('/', @parts[0 .. $n - 1]) } (['401:', 2], ['403:', 4]);
}

##################################################################
# Miniserver resolution
##################################################################

sub _ms_baseurl
{
	my ($msc) = @_;
	return undef if (!$msc);
	my $transport = $msc->{Transport} ? $msc->{Transport} : 'http';
	my $port = ($transport eq 'https') ? $msc->{PortHttps} : $msc->{Port};
	$port = ($transport eq 'https') ? 443 : 80 if (!$port);
	my $ip = $msc->{IPAddress};
	$ip = "[$ip]" if (index($ip, ':') != -1);
	return "$transport://$ip:$port";
}

# Accepts a Miniserver number or a serial number. A serial is resolved through
# the token store, which remembers which number it belonged to.
# Without the user option the credentials from general.json are used. With a
# user but without a password the password stays undef on purpose - the
# password from general.json belongs to that user and to no other.
sub _resolve_ms
{
	my ($ms, %opts) = @_;
	return _err('msnotfound', 'No Miniserver given') if (!defined $ms or $ms eq '');

	my $serial;
	my $msnr;
	if ($ms =~ /^\d+$/) {
		$msnr = $ms;
	} else {
		$serial = uc($ms);
		my $data = _store_read();
		if ( exists $data->{$serial} and defined $data->{$serial}{msnr} ) {
			$msnr = $data->{$serial}{msnr};
		}
		if (!defined $msnr) {
			return _err('msnotfound',
				"Serial $ms is unknown - fetch a token for this Miniserver first");
		}
	}

	my %miniservers = LoxBerry::System::get_miniservers();
	my $msc = $miniservers{$msnr};
	return _err('msnotfound', "Miniserver $ms is not configured") if (!$msc);

	my $user     = defined $opts{user} ? $opts{user} : $msc->{Admin_RAW};
	my $password = defined $opts{password} ? $opts{password}
	             : ( defined $opts{user} ? undef : $msc->{Pass_RAW} );

	return {
		ok            => 1,
		msnr          => $msnr,
		name          => $msc->{Name},
		baseurl       => _ms_baseurl($msc),
		user          => $user,
		password      => $password,
		serial        => $serial,
		is_lbsystem   => 1,
		lbsystem_user => $msc->{Admin_RAW},
	};
}

##################################################################
# general.json: Authmethod (read only - never written by this lib)
##################################################################

sub auth_method
{
	my ($ms) = @_;
	return 'basicauth' if (!defined $ms or $ms eq '');

	my $msnr = $ms;
	if ($ms !~ /^\d+$/) {
		my $data = _store_read();
		my $serial = uc($ms);
		$msnr = ( exists $data->{$serial} ) ? $data->{$serial}{msnr} : undef;
		return 'basicauth' if (!defined $msnr);
	}

	my $cfg;
	eval {
		$cfg = JSON::from_json(
			LoxBerry::System::read_file("$LoxBerry::System::lbsconfigdir/general.json") );
	};
	return 'basicauth' if ($@ or ref($cfg) ne 'HASH');

	my $val = $cfg->{Miniserver}{$msnr}{Authmethod};
	return 'token' if (defined $val and lc($val) eq 'token');
	return 'basicauth';
}

##################################################################
# HTTP transport
# Verified on Miniserver 17.1.7.3: jdev/cfg/api and jdev/sys/getkey2
# answer without any authentication. Only killtoken needs Basic Auth.
##################################################################

# Test hook: replaced by the unit tests.
# sub ($url, %opts) -> ($code, $body, $statusline); $code undef = no connection
our $transport;

sub _http_get
{
	my ($url, %opts) = @_;
	require LWP::UserAgent;
	my $ua = LWP::UserAgent->new(
		timeout  => $opts{timeout} ? $opts{timeout} : $TIMEOUT,
		ssl_opts => { verify_hostname => 0, SSL_verify_mode => 0 },
	);
	my @headers;
	if ( defined $opts{basicauth_user} ) {
		require MIME::Base64;
		my $pw = defined $opts{basicauth_password} ? $opts{basicauth_password} : '';
		push @headers, 'Authorization' => 'Basic '
			. MIME::Base64::encode_base64( $opts{basicauth_user} . ':' . $pw, '' );
	}
	my $resp;
	my $method = defined $opts{method} ? uc($opts{method}) : 'GET';
	if ( $method eq 'POST' ) {
		my $ctype = defined $opts{content_type} ? $opts{content_type}
		                                        : 'text/plain; charset=utf-8';
		$resp = $ua->post( $url, @headers,
			'Content-Type' => $ctype,
			Content        => ( defined $opts{content} ? $opts{content} : '' ) );
	} else {
		$resp = $ua->get($url, @headers);
	}

	# LWP fakes a 500 when the connection never happened - tell that apart
	my $cw = $resp->header('Client-Warning');
	if ( defined $cw and $cw eq 'Internal response' ) {
		return (undef, undef, $resp->status_line);
	}
	return ($resp->code, $resp->decoded_content, $resp->status_line);
}

# request() passes its options on to get_token, cfg/api and getkey2 as well.
# Without this filter a POST command would turn the key request into a POST too -
# and the Miniserver does not answer that with the one-time key.
sub _helper_opts
{
	my (%opts) = @_;
	delete @opts{ qw( method content content_type ) };
	return %opts;
}

sub _call
{
	my ($url, %opts) = @_;
	my $t = $transport ? $transport : \&_http_get;
	print STDERR "LoxBerry::Auth: GET $url\n" if ($DEBUG);
	return $t->($url, %opts);
}

# The LL envelope. value is a hashref for most endpoints and a string for
# jdev/cfg/api. A non-JSON body (the Miniserver answers 401 in HTML) is undef.
sub _ll_value
{
	my ($body) = @_;
	return undef if (!defined $body or $body !~ /\S/);
	my $j;
	eval { $j = JSON::from_json($body); };
	return undef if ($@ or ref($j) ne 'HASH' or ref($j->{LL}) ne 'HASH');
	return $j->{LL}{value};
}

# The LL envelope carries its OWN status code, and the Miniserver does not
# always mirror it into the HTTP status: refreshjwt answers HTTP 200 with
# LL.code 401 when the token signature is not accepted. Measured on 17.1.7.3.
# The field is spelled "Code" by some endpoints (jdev/cfg/api) and "code" by
# others (jdev/sys/*), so both are read.
sub _ll_code
{
	my ($body) = @_;
	return undef if (!defined $body or $body !~ /\S/);
	my $j;
	eval { $j = JSON::from_json($body); };
	return undef if ($@ or ref($j) ne 'HASH' or ref($j->{LL}) ne 'HASH');
	my $c = defined $j->{LL}{code} ? $j->{LL}{code} : $j->{LL}{Code};
	return undef if (!defined $c or $c !~ /^\d+$/);
	return int($c);
}

# The code that really decides: an HTTP 200 carrying a different LL code is a
# failure, not a success.
sub _effective_code
{
	my ($code, $body) = @_;
	return $code if (!defined $code or $code != 200);
	my $ll = _ll_code($body);
	return $ll if (defined $ll and $ll != 200);
	return $code;
}

# Stable per host and user, so the Miniserver does not collect a new client
# entry on every call. Never persisted - it is derived, not stored.
sub _client_uuid
{
	my ($user) = @_;
	my $seed = LoxBerry::System::lbhostname() . '|' . $user . '|loxberry-auth';
	my $h = Digest::SHA::sha256_hex($seed);
	return join('-', substr($h,0,8), substr($h,8,4), substr($h,12,4),
	                 substr($h,16,4), substr($h,20,12));
}

##################################################################
# Miniserver identity: serial + firmware in one call
##################################################################

sub _ms_api
{
	my ($res, %opts) = @_;
	my ($code, $body) = _call($res->{baseurl} . '/jdev/cfg/api', %opts);
	return _err('unreachable', "$res->{baseurl} did not answer") if (!defined $code);
	$code = _effective_code($code, $body);
	return _err('httperror', "jdev/cfg/api returned $code", code => $code) if ($code != 200);

	my $api = _parse_api_value( _ll_value($body) );
	return _err('parseerror', 'jdev/cfg/api could not be parsed') if (!$api);
	return _err('parseerror', 'jdev/cfg/api has no serial') if (!$api->{snr});

	return { ok => 1, serial => uc($api->{snr}), firmware => $api->{version} };
}

sub _getkey2
{
	my ($res, $user, %opts) = @_;
	my $url = $res->{baseurl} . '/jdev/sys/getkey2/' . URI::Escape::uri_escape($user);
	my ($code, $body) = _call($url, %opts);
	return _err('unreachable', "$res->{baseurl} did not answer") if (!defined $code);
	$code = _effective_code($code, $body);
	return _err('badcredentials', "getkey2 returned $code for user $user") if ($code == 401);
	return _err('httperror', "getkey2 returned $code", code => $code) if ($code != 200);

	my $v = _ll_value($body);
	return _err('parseerror', 'getkey2 could not be parsed') if (ref($v) ne 'HASH');
	my $alg = _norm_alg( $v->{hashAlg} );
	return _err('parseerror', "getkey2 returned an unknown hashAlg") if (!$alg);
	return { ok => 1, key => $v->{key}, salt => $v->{salt}, alg => $alg };
}

# The serial of a Miniserver number, as far as an earlier run persisted it.
# Looking it up here keeps get_token free of HTTP when a token is cached -
# without it every single call would have to ask jdev/cfg/api first.
sub _serial_from_store
{
	my ($msnr) = @_;
	my $data = _store_read();
	foreach my $s ( sort keys %$data ) {
		next if ( !defined $data->{$s}{msnr} or $data->{$s}{msnr} ne $msnr );
		return ( $s, $data->{$s}{firmware} );
	}
	return (undef, undef);
}

# Like _resolve_ms, but an unknown serial makes every configured Miniserver be
# asked for its own serial. That is the only way a serial can enter the store.
sub _resolve_ms_probing
{
	my ($ms, %opts) = @_;
	my $res = _resolve_ms($ms, %opts);
	return $res if ( $res->{ok} );
	return $res if ( $ms =~ /^\d+$/ );

	my $want = uc($ms);
	my %miniservers = LoxBerry::System::get_miniservers();
	foreach my $msnr ( sort { $a <=> $b } keys %miniservers ) {
		my $cand = _resolve_ms($msnr, %opts);
		next if (! $cand->{ok});
		my $api = _ms_api($cand, %opts);
		next if (! $api->{ok});
		next if ( $api->{serial} ne $want );
		$cand->{serial}   = $want;
		$cand->{firmware} = $api->{firmware};
		return $cand;
	}
	return _err('msnotfound', "No configured Miniserver has serial $ms");
}

##################################################################
# get_token
##################################################################

# A valid token, from the store or from the Miniserver. Always asks if there is
# none (force: anyway), but the result starts or ends the pause of request().
# cached: do not ask the Miniserver.
sub get_token
{
	my ($ms, %opts) = @_;
	my $tok = _get_token($ms, %opts);
	if ( $tok->{acquired} or ( !$tok->{ok} and $tok->{error} !~ /^(?:msnotfound|notoken)$/
	                           and ! _is_temporary($tok) ) ) {
		my $res = _resolve_ms($ms, %opts);
		my $key = $res->{ok} ? _pause_key($res, %opts) : undef;
		if (! $tok->{ok}) {
			_pause_set($key, '', $tok->{error});
		} elsif (! $tok->{stored}) {
			# Every new process would fetch another one
			_pause_set($key, '', 'notstored');
		} else {
			_pause_clear($key, '');
		}
	}
	return $tok;
}

# gettoken takes longer than a value, callers may allow more time for it
sub _token_timeout
{
	my (%opts) = @_;
	$opts{timeout} = $opts{token_timeout} if ($opts{token_timeout});
	return %opts;
}

sub _get_token
{
	my ($ms, %opts) = @_;

	my $res = _resolve_ms_probing($ms, %opts);
	return $res if (! $res->{ok});

	my $user = $res->{user};
	return _err('nocredentials', "No user for Miniserver $ms") if (!$user);

	my $perm = defined $opts{perm} ? int($opts{perm}) : $DEFAULT_PERM;

	# The serial is stable and may come from the store - that is what keeps a
	# cached token completely free of HTTP.
	my $serial   = $res->{serial};
	my $firmware = $res->{firmware};
	if (!$serial) {
		my ($s, $f) = _serial_from_store( $res->{msnr} );
		$serial   = $s;
		$firmware = $f if (!$firmware);
	}

	# Cached token, unless force
	if (! $opts{force} and $serial) {
		my $have = _store_get_token($serial, $user);
		if ( $have and $have->{token} and _rights_granted($have->{rights}, $perm) ) {
			return {
				ok         => 1,
				token      => $have->{token},
				validUntil => $have->{validUntil},
				rights     => $have->{rights},
				perm       => $have->{perm},
				user       => $user,
				serial     => $serial,
				firmware   => $firmware,
				msnr       => $res->{msnr},
			};
		}
	}

	return _err('notoken', "No token stored for user $user") if ($opts{cached});

	# Without a password nothing can be fetched - check that before bothering
	# the Miniserver with a single request.
	my $password = $res->{password};
	return _err('nocredentials', "No password available for user $user")
		if (!defined $password or $password eq '');

	# From here on a token is really fetched. The firmware decides whether that
	# is allowed at all, and unlike the serial it changes with every Miniserver
	# update - so it is never taken from the store, always asked fresh.
	if (! defined $res->{firmware}) {
		my $api = _ms_api($res, %opts);
		return $api if (! $api->{ok});
		$serial   = $api->{serial};
		$firmware = $api->{firmware};
	}

	return _err('fwtooold',
		"Miniserver firmware $firmware is below $MIN_FIRMWARE - tokens would need application encryption")
		if (! _fw_supported($firmware));

	my $k = _getkey2($res, $user, %opts);
	return $k if (! $k->{ok});

	my $pwhash   = _pw_hash($password, $k->{salt}, $k->{alg});
	my $authhash = _auth_hash($user, $pwhash, $k->{key}, $k->{alg});
	my $info     = defined $opts{info} ? $opts{info} : 'LoxBerry ' . LoxBerry::System::lbhostname();

	my $url = $res->{baseurl} . '/jdev/sys/gettoken/'
	        . $authhash . '/'
	        . URI::Escape::uri_escape($user) . '/'
	        . $perm . '/'
	        . _client_uuid($user) . '/'
	        . URI::Escape::uri_escape($info);

	my ($code, $body) = _call($url, _token_timeout(%opts));
	return _err('unreachable', "$res->{baseurl} did not answer to gettoken", slow => 1) if (!defined $code);
	$code = _effective_code($code, $body);
	# A wrong user or password shows up here, NOT at getkey2 - getkey2 answers
	# 200 even for a user that does not exist.
	return _err('badcredentials', "gettoken returned 401 for user $user") if ($code == 401);
	return _err('httperror', "gettoken returned $code", code => $code) if ($code != 200);

	my $v = _ll_value($body);
	return _err('parseerror', 'gettoken could not be parsed') if (ref($v) ne 'HASH' or !$v->{token});

	if (! _rights_granted($v->{tokenRights}, $perm)) {
		return _err('missingright',
			sprintf("Miniserver granted rights %s, which does not include the requested permission %d (0x%x)",
			        $v->{tokenRights}, $perm, $perm));
	}

	my %tokendata = (
		token      => $v->{token},
		validUntil => $v->{validUntil},
		rights     => $v->{tokenRights},
		perm       => $perm,
		acquired   => LoxBerry::System::epoch2lox(),
		info       => $info,
	);
	my $stored = _store_put_token( $serial, $user, {
		msnr          => $res->{msnr},
		name          => $res->{name},
		is_lbsystem   => $res->{is_lbsystem},
		lbsystem_user => $res->{lbsystem_user},
		firmware      => $firmware,
		checked       => LoxBerry::System::epoch2lox(),
	}, \%tokendata );

	return { ok => 1, %tokendata, user => $user, serial => $serial,
	         firmware => $firmware, msnr => $res->{msnr}, stored => defined $stored ? 1 : 0 };
}
##################################################################
# token_info / refresh_token / kill_token / request
##################################################################

# Everything the store knows, plus the remaining lifetime in seconds.
# No HTTP unless the serial still has to be resolved.
sub token_info
{
	my ($ms, %opts) = @_;
	my $res = _resolve_ms_probing($ms, %opts);
	return $res if (! $res->{ok});

	my $serial = $res->{serial};
	my $data   = _store_read();
	if (! $serial) {
		# find the serial belonging to this Miniserver number
		foreach my $s ( sort keys %$data ) {
			next if ( !defined $data->{$s}{msnr} or $data->{$s}{msnr} ne $res->{msnr} );
			$serial = $s;
			last;
		}
	}
	return _err('notoken', "No token stored for Miniserver $ms") if (!$serial);

	my $have = $data->{$serial}{users}{ $res->{user} };
	return _err('notoken', "No token stored for user $res->{user}") if (!$have or !$have->{token});

	return {
		ok         => 1,
		token      => $have->{token},
		validUntil => $have->{validUntil},
		rights     => $have->{rights},
		perm       => $have->{perm},
		info       => $have->{info},
		user       => $res->{user},
		serial     => $serial,
		msnr       => $res->{msnr},
		firmware   => $data->{$serial}{firmware},
		expires_in => int($have->{validUntil}) - LoxBerry::System::epoch2lox(),
	};
}

# refreshjwt works with token authentication only - no password involved.
# The endpoint answers with a JWT (eyJ0eXAi...) instead of the hex token; both
# formats are handled the same way from here on.
sub refresh_token
{
	my ($ms, %opts) = @_;
	my $have = token_info($ms, %opts);
	return $have if (! $have->{ok});

	my $res = _resolve_ms_probing($ms, %opts);
	return $res if (! $res->{ok});

	my $k = _getkey2($res, $have->{user}, %opts);
	return $k if (! $k->{ok});
	my $hash = _token_hash($have->{token}, $k->{key}, $k->{alg});

	# The path carries the token HASH, autht the PLAIN token. Measured on
	# 17.1.7.3: hashing both consumes the one-time key twice and the Miniserver
	# answers HTTP 200 with LL.code 401.
	my $url = $res->{baseurl} . '/jdev/sys/refreshjwt/' . $hash . '/'
	        . URI::Escape::uri_escape($have->{user})
	        . '?autht=' . URI::Escape::uri_escape($have->{token})
	        . '&user=' . URI::Escape::uri_escape($have->{user});

	my ($code, $body) = _call($url, _token_timeout(%opts));
	return _err('unreachable', "$res->{baseurl} did not answer to refreshjwt", slow => 1) if (!defined $code);
	$code = _effective_code($code, $body);
	return _err('revoked', "refreshjwt returned 401 - the token was not accepted")
		if ($code == 401);
	return _err('httperror', "refreshjwt returned $code", code => $code) if ($code != 200);

	my $v = _ll_value($body);
	return _err('parseerror', 'refreshjwt could not be parsed') if (ref($v) ne 'HASH' or !$v->{token});

	my %tokendata = (
		token      => $v->{token},
		validUntil => $v->{validUntil},
		rights     => defined $v->{tokenRights} ? $v->{tokenRights} : $have->{rights},
		perm       => $have->{perm},
		acquired   => LoxBerry::System::epoch2lox(),
		info       => $have->{info},
	);
	_store_put_token( $have->{serial}, $have->{user},
		{ msnr => $res->{msnr}, checked => LoxBerry::System::epoch2lox() }, \%tokendata );

	return { ok => 1, %tokendata, user => $have->{user}, serial => $have->{serial},
	         firmware => $have->{firmware}, msnr => $res->{msnr} };
}

# Revoking needs the password: killtoken was measured to work with Basic Auth
# only, not with token authentication.
sub kill_token
{
	my ($ms, %opts) = @_;
	my $have = token_info($ms, %opts);
	return $have if (! $have->{ok});

	my $res = _resolve_ms_probing($ms, %opts);
	return $res if (! $res->{ok});
	return _err('nopassword', "kill_token needs the password of user $have->{user}")
		if (!defined $res->{password} or $res->{password} eq '');

	my $k = _getkey2($res, $have->{user}, %opts);
	return $k if (! $k->{ok});
	my $hash = _token_hash($have->{token}, $k->{key}, $k->{alg});

	my $url = $res->{baseurl} . '/jdev/sys/killtoken/' . $hash . '/'
	        . URI::Escape::uri_escape($have->{user});

	my ($code, $body) = _call($url, %opts,
		basicauth_user     => $have->{user},
		basicauth_password => $res->{password} );
	return _err('unreachable', "$res->{baseurl} did not answer") if (!defined $code);
	$code = _effective_code($code, $body);
	return _err('badcredentials', "killtoken returned 401") if ($code == 401);
	return _err('httperror', "killtoken returned $code") if ($code != 200);

	_store_del_token( $have->{serial}, $have->{user} );
	return { ok => 1, user => $have->{user}, serial => $have->{serial} };
}

sub _sign_url
{
	my ($baseurl, $command, $token, $user, $res, %opts) = @_;
	my $k = _getkey2($res, $user, %opts);
	return (undef, $k) if (! $k->{ok});
	my $hash = _token_hash($token, $k->{key}, $k->{alg});
	my $sep = ( index($command, '?') != -1 ) ? '&' : '?';
	return ( $baseurl . $command . $sep . 'autht=' . $hash
	         . '&user=' . URI::Escape::uri_escape($user), undef );
}

# No usable token. tok: the token that was refused, the next call must not try it again.
sub _request_failed
{
	my ($info, $key, $err, $tok) = @_;
	$info->{errcode} = $err->{error};
	$info->{message} = $err->{message};
	if ( _is_temporary($err) ) {
		$info->{code} = $err->{code};
		return (undef, $info);
	}
	_pause_set($key, '', $err->{error});
	_store_del_token($tok->{serial}, $tok->{user}, $tok->{token}) if ($tok);
	$info->{code} = $err->{error} eq 'badcredentials' ? 401 : undef;
	$info->{errcode} = 'tokentimeout' if ($err->{slow});
	return (undef, $info);
}

# Renew a token that is about to end. Returns the token to use, or an error if it
# has ended and there is no new one.
sub _renew
{
	my ($ms, $key, $tok, %opts) = @_;
	my $left = int($tok->{validUntil}) - LoxBerry::System::epoch2lox();
	return $tok if ($left >= $REFRESH_THRESHOLD);
	if (! $tok->{acquired}) {
		return $tok if ( _pause_blocks($key, _pause_all($key)->{renew}, 'renew') );
		my $new;
		if ($left <= 0) {
			$new = get_token($ms, %opts, force => 1);
			return $new if (! $new->{ok});
		} else {
			$new = refresh_token($ms, %opts);
			if (! $new->{ok}) {
				_pause_set($key, 'renew', $new->{error}) if (! _is_temporary($new));
				return $tok;
			}
		}
		$tok  = $new;
		$left = int($tok->{validUntil}) - LoxBerry::System::epoch2lox();
	}
	# A brand-new token that ends soon: wrong clock. Use it, but not one per call.
	if ($left < $REFRESH_THRESHOLD) {
		_pause_set($key, 'renew', 'validuntil');
	} else {
		_pause_clear($key, 'renew');
	}
	return $tok;
}

# Runs a Miniserver command with token authentication.
# Returns ($content, \%info) - same keys as LoxBerry::IO::mshttp_call2, plus
# errcode carrying the error code of this lib, and sent: 0 as long as only the
# requests for token and key went out - the command itself was not sent then.
#
# errcode badcredentials: user and password were refused, do NOT try Basic Auth.
# errcode paused, refused: no usable token, or this command was refused with it, a
# moment ago. Nothing was sent, Basic Auth may work.
# token_timeout: time limit for getting a token, if it differs from timeout.
sub request
{
	my ($ms, $command, %opts) = @_;
	my %info = ( code => undef, status => undef, error => 1, message => '', errcode => undef, sent => 0 );

	# method/content gehoeren nur an das Kommando, nicht an getkey2 & Co.
	my %helper = _helper_opts(%opts);

	my $res = _resolve_ms_probing($ms, %helper);
	if (! $res->{ok}) {
		$info{errcode} = $res->{error};
		$info{message} = $res->{message};
		return (undef, \%info);
	}

	my $key     = _pause_key($res, %opts);
	my $pauses  = _pause_all($key);
	my $login   = $pauses->{''};
	my $refused = ( $login and $login->{reason} eq 'badcredentials' ) ? 1 : 0;
	if ( $refused and _pause_blocks($key, $login, '') ) {
		$info{code}    = 401;
		$info{errcode} = 'badcredentials';
		$info{message} = "Miniserver $res->{msnr} refused user and password, " . _pause_text($login);
		return (undef, \%info);
	}

	my @scopes = _command_scopes($command);
	foreach my $scope (@scopes) {
		if ( _pause_blocks($key, $pauses->{$scope}, $scope) ) {
			$info{errcode} = 'refused';
			$info{message} = "$command is refused with the token, " . _pause_text($pauses->{$scope});
			return (undef, \%info);
		}
	}

	my $tok = get_token($ms, %helper, cached => 1);
	if (! $tok->{ok}) {
		if ( !$refused and _pause_blocks($key, $login, '') ) {
			$info{errcode} = 'paused';
			$info{message} = "$login->{reason}, " . _pause_text($login);
			return (undef, \%info);
		}
		$tok = get_token($ms, %helper);
		return _request_failed(\%info, $key, $tok) if (! $tok->{ok});
	}

	my $old = $tok;
	$tok = _renew($ms, $key, $tok, %helper);
	return _request_failed(\%info, $key, $tok, $old) if (! $tok->{ok});

	while (1) {
		my ($url, $urlerr) = _sign_url($res->{baseurl}, $command, $tok->{token},
		                               $tok->{user}, $res, %helper);
		return _request_failed(\%info, $key, $urlerr, $tok) if (!$url);

		# Nur hier duerfen Methode und Rumpf mit - plus der Standard-Inhaltstyp
		my %cmdopts = %opts;
		if ( defined $cmdopts{method} and uc($cmdopts{method}) eq 'POST'
		     and !defined $cmdopts{content_type} ) {
			$cmdopts{content_type} = 'text/plain; charset=utf-8';
		}

		$info{sent} = 1;
		my ($code, $body, $status) = _call($url, %cmdopts);
		if (!defined $code) {
			$info{errcode} = 'unreachable';
			$info{message} = "$res->{baseurl} did not answer";
			return (undef, \%info);
		}

		$code = _effective_code($code, $body);
		$info{code}   = $code;
		$info{status} = $status;

		if ($code == 401) {
			# The token may have been deleted on the Miniserver although
			# validUntil still looks fine. Fetch a new one and retry ONCE - unless
			# it is a new one already, or there was no usable one a moment ago.
			if ( ! $tok->{acquired} and ! ($login and $login->{active}) ) {
				my $fresh = get_token($ms, %helper, force => 1);
				return _request_failed(\%info, $key, $fresh, $tok) if (! $fresh->{ok});
				$tok = $fresh;
				next;
			}
			_pause_set($key, $scopes[0], 'revoked');
			$info{errcode} = 'revoked';
			$info{message} = "$command returned 401 with a new token";
			return (undef, \%info);
		}

		_pause_clear($key, '') if ($refused);
		if ($code < 200 or $code >= 300) {
			_pause_set($key, $scopes[1], 'forbidden') if ($code == 403);
			$info{errcode} = 'httperror';
			$info{message} = "$command FAILED - Error $code";
			return (undef, \%info);
		}

		foreach my $scope (@scopes) {
			_pause_clear($key, $scope) if ($pauses->{$scope});
		}
		$info{error}   = 0;
		$info{message} = 'Request ok';
		return ($body, \%info);
	}
}

#####################################################
# Finally 1; ########################################
#####################################################
1;

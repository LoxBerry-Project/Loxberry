#!/usr/bin/perl

# Input parameters from loxberryupdate.pl:
# 	release: the final version update is going to (not the version of the script)
#   logfilename: The filename of LoxBerry::Log where the script can append
#   updatedir: The directory where the update resides
#   cron: If 1, the update was triggered automatically by cron

use LoxBerry::Update;
use LoxBerry::System;

init();

# ---------------------------------------------------------------------------
# Access control of the admin area and the web terminal: "Require local"
#
# Since 4.0.1.0 (#1555) webfrontend/htmlauth/.htaccess and the shellinabox
# proxy config used "Require local" to let the LoxBerry itself in without a
# password. mod_authz_host's "local" also matches a connection whose client and
# server address are identical. A reverse proxy running on the LoxBerry that
# connects to the LoxBerry's own LAN address (the Remote widget does that:
# cloudflared --url http://<LAN-IP>:<port>) therefore passed without a
# password. Both files now use "Require ip 127.0.0.0/8 ::1" (loopback only).
# .htaccess arrives with the rsync (webfrontend/ is not excluded). system/ is
# excluded, so shellinabox.conf is copied explicitly. Apache is reloaded only
# if configtest passes; otherwise the previous file is put back.
# ---------------------------------------------------------------------------
LOGINF "Restricting the passwordless access of the admin area and the web terminal to the loopback address...";
{
	my $shellconf = "$lbhomedir/system/apache2/conf-available/shellinabox.conf";
	my $shellbak  = "$shellconf.bak_require_local";
	my $hadold    = ( -e $shellconf ) ? 1 : 0;

	if ($hadold) {
		execute( command => "cp -p '$shellconf' '$shellbak'", log => $log, ignoreerrors => 1 );
	}
	copy_to_loxberry('/system/apache2/conf-available/shellinabox.conf');

	if ( system("systemctl is-active --quiet apache2.service") != 0 ) {
		LOGINF "Apache is not running - the new access control applies with its next start.";
	} else {
		my ($cexitcode) = execute( command => "apache2ctl configtest 2>&1", log => $log );
		if ( $cexitcode != 0 ) {
			LOGERR "Apache configtest failed - Apache is not reloaded.";
			if ( $hadold and -e $shellbak ) {
				execute( command => "cp -p '$shellbak' '$shellconf'", log => $log, ignoreerrors => 1 );
				LOGINF "Previous $shellconf restored.";
			}
			$errors++;
		} else {
			execute( command => "systemctl reload apache2.service", log => $log, ignoreerrors => 1 );
			sleep(2);
			if ( system("systemctl is-active --quiet apache2.service") == 0 ) {
				LOGOK "Apache reloaded - admin area and web terminal ask for a password unless the request comes from 127.0.0.1 or ::1.";
			} else {
				LOGERR "Apache is not running after the reload - starting it again...";
				execute( command => "systemctl restart apache2.service", log => $log, ignoreerrors => 1 );
				$errors++;
			}
		}
	}
	unlink $shellbak if ( -e $shellbak );
}


LOGOK "Update script $0 finished." if ($errors == 0);
LOGERR "Update script $0 finished with errors." if ($errors != 0);

# End of script
exit($errors);

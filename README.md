<div align="center">

<img src="https://raw.githubusercontent.com/LoxBerry-Project/.github/main/profile/loxberry.svg" alt="LoxBerry" width="160">

<h1>LoxBerry</h1>

<p><b>Die Plugin-Plattform für das Loxone Smart Home · The plugin platform for the Loxone smart home</b></p>

[![Release](https://img.shields.io/github/v/release/LoxBerry-Project/Loxberry?label=release&style=flat)](https://github.com/LoxBerry-Project/Loxberry/releases/latest)
[![Pre-release](https://img.shields.io/github/v/release/LoxBerry-Project/Loxberry?include_prereleases&label=pre-release&style=flat)](https://github.com/LoxBerry-Project/Loxberry/releases)
[![Checks](https://github.com/LoxBerry-Project/Loxberry/actions/workflows/checks.yml/badge.svg?branch=master)](https://github.com/LoxBerry-Project/Loxberry/actions/workflows/checks.yml)
[![Issues](https://img.shields.io/github/issues/LoxBerry-Project/Loxberry?style=flat)](https://github.com/LoxBerry-Project/Loxberry/issues)
[![License](https://img.shields.io/github/license/LoxBerry-Project/Loxberry?style=flat)](LICENCE)

**[Deutsch](#deutsch)** · **[English](#english)**

</div>

<p align="center">
<img src="https://wiki.loxberry.de/_media/installation_von_loxberry/die_versionen_des_loxberry/pasted/20260602-055703.png" alt="LoxBerry: Systemeinstellungen / system settings" width="720">
</p>

---

## Deutsch

### Was ist LoxBerry?

LoxBerry ist ein kleiner Zusatzrechner für das Loxone Smart Home. Er bindet Geräte und Dienste an den Miniserver an, die Loxone von Haus aus nicht kennt. Neue Funktionen kommen als Plugin dazu, bedient wird alles im Browser. Linux-Kenntnisse sind nicht nötig.

LoxBerry läuft auf dem Raspberry Pi, auf anderen Einplatinenrechnern, auf PCs und in virtuellen Maschinen. Das Grundsystem ist kostenlos, wird von Freiwilligen in ihrer Freizeit gepflegt und steht unter der Apache-Lizenz 2.0.

**[Installation](https://wiki.loxberry.de/installation_von_loxberry/start)** · **[Wiki](https://wiki.loxberry.de/)** · **[Plugins](https://wiki.loxberry.de/plugins/start)** · **[Forum](https://www.loxforum.com/forum/projektforen/loxberry)** · **[Statistik](https://stats.loxberry.de/)**

### Was ist eingebaut?

| Bereich | Funktion |
|---|---|
| **Miniserver** | Ein oder mehrere Miniserver einrichten (Adresse, Zugangsdaten, http/https). System und Plugins verwenden diese Einstellungen. |
| **MQTT** | Eigener MQTT-Server (Mosquitto) oder ein vorhandener. Das MQTT Gateway gibt Topics per HTTP oder UDP an den Miniserver weiter und veröffentlicht Daten vom Miniserver per MQTT. Dazu MQTT Finder und Quick Publisher. |
| **Plugins** | AppStore zum Suchen und Installieren, außerdem Installation per URL oder ZIP-Datei. |
| **Updates** | LoxBerry Update (Release oder Pre-Release, benachrichtigen oder automatisch installieren) und automatische Betriebssystem-Updates. |
| **Benachrichtigungen** | In der Weboberfläche, dazu per E-Mail und per Telegram. Für E-Mail und Telegram getrennt einstellbar: Fehler und Infos von System und Plugins. |
| **Werkzeuge** | Dateimanager, Terminal im Browser, Log Manager, Selbsttest, Netzwerk-Freigaben, USB-Datenträger, Backup der SD-Karte (Raspberry Pi), Remote Support. |
| **System** | Netzwerk (LAN, WLAN, IPv4, IPv6 als Beta), Webserver mit optionalem HTTPS, Samba, FTP, Zeitserver, Watchdog. |

Die Weboberfläche gibt es auf Deutsch und Englisch, teilweise auch auf Niederländisch, Spanisch und Tschechisch.

<p align="center">
<img src="https://wiki.loxberry.de/_media/installation_von_loxberry/die_versionen_des_loxberry/pasted/20260601-074156.png" alt="AppStore" width="600">
</p>

Weitere Screenshots: [Was ist neu in Version 4.0](https://wiki.loxberry.de/installation_von_loxberry/die_versionen_des_loxberry/whats_new_in_v400).

### Plugins

| Bereich | Beispiele |
|---|---|
| Licht und Geräte | [Philips Hue](https://wiki.loxberry.de/plugins/lox2hue/start), [Zigbee2MQTT](https://wiki.loxberry.de/plugins/zigbee2mqtt_plugin/start), [1-Wire](https://wiki.loxberry.de/plugins/1_wire_ng/start) |
| Audio und Sprache | [Sonos](https://wiki.loxberry.de/plugins/sonos4loxone/start), [Alexa](https://wiki.loxberry.de/plugins/alexa2lox/start) |
| Wetter und Energie | [Weather4Loxone](https://wiki.loxberry.de/plugins/weather4loxone/start), [PV-Vorhersage](https://wiki.loxberry.de/plugins/pv_solcast_ng/start) |
| Daten und Termine | [Stats4Lox](https://wiki.loxberry.de/plugins/statistics_4_loxone/start), [CalDAV-Kalender](https://wiki.loxberry.de/plugins/caldav_4_lox/start) |

Alle Plugins stehen im [Wiki](https://wiki.loxberry.de/plugins/start) und im AppStore der Weboberfläche. Plugins werden von ihren Autoren gepflegt, nicht vom LoxBerry-Team.

### Installation

LoxBerry wird mit einem Installationsskript auf einem frischen [DietPi](https://dietpi.com/)-System (Debian) eingerichtet. Die Schritte für Raspberry Pi, andere Einplatinenrechner, PCs und virtuelle Maschinen (Proxmox, VMware, VirtualBox, Hyper-V) stehen im Wiki:

**➜ [Installation von LoxBerry](https://wiki.loxberry.de/installation_von_loxberry/die_installation_von_loxberry/start)**

- Die Installation wandelt das System dauerhaft in einen LoxBerry um. Bitte ein eigenes Gerät oder eine eigene VM verwenden.
- Danach ist die Weboberfläche unter `http://loxberry` oder der IP-Adresse erreichbar. Das Passwort für die erste Anmeldung sollte bei der Einrichtung sofort geändert werden.
- Das Skript liegt im Repository [Loxberry_Installer](https://github.com/LoxBerry-Project/Loxberry_Installer).

Ein vorhandener LoxBerry wird in der Weboberfläche unter *LoxBerry Update* aktualisiert. Alle Versionen mit ihren Änderungen stehen unter [Releases](https://github.com/LoxBerry-Project/Loxberry/releases).

### Hilfe

- **Fragen:** [Discussions – Need help?](https://github.com/LoxBerry-Project/Loxberry/discussions/categories/need-help) oder [Loxforum](https://www.loxforum.com/forum/projektforen/loxberry)
- **Ideen:** [Discussions – Ideas](https://github.com/LoxBerry-Project/Loxberry/discussions/categories/ideas). Dort wird eine Idee zuerst besprochen.
- **Fehler in LoxBerry:** [Issue anlegen](https://github.com/LoxBerry-Project/Loxberry/issues/new/choose). Die Seite *Problem melden* in der Weboberfläche trägt Version und Systemdaten automatisch ein.
- **Fehler in einem Plugin:** bitte beim Autor des Plugins melden.
- **Sicherheitslücken:** bitte nicht öffentlich, sondern [vertraulich melden](https://github.com/LoxBerry-Project/Loxberry/security/advisories/new) ([Sicherheitsrichtlinie](.github/SECURITY.md)).

### Mitarbeiten

Pull Requests gehen an den Branch `master`. LoxBerry Update holt seine Dateien direkt aus diesem Repository, deshalb muss jede Änderung getestet sein und auf einem vorhandenen LoxBerry ohne manuelle Anpassungen funktionieren. Mehr dazu in [CONTRIBUTING.md](CONTRIBUTING.md) (englisch) und [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

Der Workflow [Checks](.github/workflows/checks.yml) prüft bei jedem Pull Request die Syntax der geänderten Dateien und führt die Tests aus. Dieselben Schritte lokal, als root in einem Debian-12-Container (`debian:bookworm`) im Verzeichnis eines Git-Klons; die Syntaxprüfung läuft dort über alle Dateien:

```bash
bash .github/ci/install-deps.sh packages12.txt
```

```bash
git config --global --add safe.directory "$PWD"
```

```bash
bash .github/ci/syntax-check.sh
```

```bash
prove -I libs/perllib libs/perllib/t
```

```bash
for t in test_json_lock test_io test_auth_unit testmqttscan_parse testmqttgateway_pulse test_install_pth test_ms_credentials test_gateway_login_pause test_log; do python3 libs/pythonlib/testing/$t.py || echo "FAILED: $t"; done
```

| Verzeichnis | Inhalt |
|---|---|
| `webfrontend/` | Weboberfläche: `html` (öffentlich), `htmlauth` (mit Anmeldung) |
| `templates/` | HTML-Vorlagen und Sprachdateien (`templates/system/lang`) |
| `libs/` | Bibliotheken für System und Plugins: `perllib`, `phplib`, `pythonlib`, `bashlib` |
| `sbin/`, `bin/` | Systemskripte, darunter LoxBerry Update (`sbin/loxberryupdate.pl`, Update-Skripte je Version in `sbin/loxberryupdate/`) und das MQTT Gateway |
| `config/`, `data/`, `log/` | Einstellungen, Daten und Logs, jeweils getrennt nach `system` und `plugins` |
| `system/` | Konfiguration der Dienste (Apache, Cron, Samba, systemd und weitere) |
| `packages11.txt` – `packages13.txt` | Paketlisten für Debian 11, 12 und 13 |

Auf einem LoxBerry liegt dieser Stand unter `/opt/loxberry`.

**Plugins entwickeln:** [Bereich für Entwickler im Wiki](https://wiki.loxberry.de/entwickler/start), Fragen in [Discussions – Plugin development](https://github.com/LoxBerry-Project/Loxberry/discussions/categories/plugin-development).

### Unterstützen

LoxBerry bleibt für alle kostenlos. Wer das Projekt unterstützen möchte, kann [Sponsor werden](https://github.com/sponsors/LoxBerry-Project), monatlich oder einmalig.

### Lizenz

[Apache-Lizenz 2.0](LICENCE)

---

## English

### What is LoxBerry?

LoxBerry is a small companion computer for the Loxone smart home. It connects the Miniserver to devices and services that Loxone does not support out of the box. New features are added as plugins, and everything is managed in the browser. No Linux knowledge is needed.

LoxBerry runs on the Raspberry Pi, other single-board computers, PCs and virtual machines. The base system is free of charge, is maintained by volunteers in their spare time and is licensed under the Apache License 2.0.

**[Wiki in English](https://wiki.loxberry.de/en/start)** · **[Installation](https://wiki.loxberry.de/installation_von_loxberry/start)** · **[Plugins](https://wiki.loxberry.de/plugins/start)** · **[Forum](https://www.loxforum.com/forum/projektforen/loxberry)** · **[Statistics](https://stats.loxberry.de/)**

Most of the wiki and the forum are in German. Questions in English are welcome in [Discussions](https://github.com/LoxBerry-Project/Loxberry/discussions).

### What is built in?

| Area | Function |
|---|---|
| **Miniserver** | Set up one or more Miniservers (address, credentials, http/https). The system and the plugins use these settings. |
| **MQTT** | A local MQTT server (Mosquitto) or an existing one. The MQTT Gateway forwards topics to the Miniserver by HTTP or UDP and publishes data from the Miniserver to MQTT. MQTT Finder and Quick Publisher are included. |
| **Plugins** | AppStore for finding and installing plugins, plus installation from a URL or a ZIP file. |
| **Updates** | LoxBerry Update (release or pre-release, notify or install automatically) and automatic operating system updates. |
| **Notifications** | In the web interface, plus e-mail and Telegram. For e-mail and Telegram, errors and information messages from the system and from plugins can be switched separately. |
| **Tools** | File Manager, terminal in the browser, Log Manager, Healthcheck, Network Shares, USB Storage, SD card backup (Raspberry Pi), Remote Support. |
| **System** | Network (LAN, WLAN, IPv4, IPv6 as beta), web server with optional HTTPS, Samba, FTP, time server, watchdog. |

The web interface is available in English and German, and partially translated into Dutch, Spanish and Czech.

Screenshots: [What's new in version 4.0](https://wiki.loxberry.de/installation_von_loxberry/die_versionen_des_loxberry/whats_new_in_v400) (German).

### Plugins

| Area | Examples |
|---|---|
| Lighting and devices | [Philips Hue](https://wiki.loxberry.de/plugins/lox2hue/start), [Zigbee2MQTT](https://wiki.loxberry.de/plugins/zigbee2mqtt_plugin/start), [1-Wire](https://wiki.loxberry.de/plugins/1_wire_ng/start) |
| Audio and voice | [Sonos](https://wiki.loxberry.de/plugins/sonos4loxone/start), [Alexa](https://wiki.loxberry.de/plugins/alexa2lox/start) |
| Weather and energy | [Weather4Loxone](https://wiki.loxberry.de/plugins/weather4loxone/start), [PV forecast](https://wiki.loxberry.de/plugins/pv_solcast_ng/start) |
| Data and calendars | [Stats4Lox](https://wiki.loxberry.de/plugins/statistics_4_loxone/start), [CalDAV calendar](https://wiki.loxberry.de/plugins/caldav_4_lox/start) |

All plugins are listed in the [wiki](https://wiki.loxberry.de/plugins/start) and in the AppStore of the web interface. Plugins are maintained by their authors, not by the LoxBerry team.

### Installation

LoxBerry is installed with a script on a fresh [DietPi](https://dietpi.com/) system (Debian). The steps for the Raspberry Pi, other single-board computers, PCs and virtual machines (Proxmox, VMware, VirtualBox, Hyper-V) are in the wiki (German):

**➜ [Installing LoxBerry](https://wiki.loxberry.de/installation_von_loxberry/die_installation_von_loxberry/start)**

- The installation permanently converts the system into a LoxBerry. Please use a dedicated device or VM.
- Afterwards the web interface is available at `http://loxberry` or at the IP address. The initial password should be changed immediately during setup.
- The script is in the repository [Loxberry_Installer](https://github.com/LoxBerry-Project/Loxberry_Installer).

An existing LoxBerry is updated in the web interface under *LoxBerry Update*. All versions and their changes are listed under [Releases](https://github.com/LoxBerry-Project/Loxberry/releases).

### Help

- **Questions:** [Discussions – Need help?](https://github.com/LoxBerry-Project/Loxberry/discussions/categories/need-help) or the [Loxforum](https://www.loxforum.com/forum/projektforen/loxberry)
- **Ideas:** [Discussions – Ideas](https://github.com/LoxBerry-Project/Loxberry/discussions/categories/ideas). Ideas are discussed there first.
- **Bugs in LoxBerry:** [open an issue](https://github.com/LoxBerry-Project/Loxberry/issues/new/choose). The *Report a problem* page in the web interface fills in the version and system data for you.
- **Bugs in a plugin:** please report them to the author of the plugin.
- **Security vulnerabilities:** please do not post them publicly; [report them privately](https://github.com/LoxBerry-Project/Loxberry/security/advisories/new) ([security policy](.github/SECURITY.md)).

### Contributing

Pull requests go to the `master` branch. LoxBerry Update takes its files straight from this repository, so every change has to be tested and has to work on an existing LoxBerry without manual steps. See [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) (the latter is in German).

The [Checks](.github/workflows/checks.yml) workflow verifies the syntax of the changed files and runs the tests on every pull request. To run the same steps locally, work as root in a Debian 12 container (`debian:bookworm`) in the directory of a git clone; there the syntax check covers all files:

```bash
bash .github/ci/install-deps.sh packages12.txt
```

```bash
git config --global --add safe.directory "$PWD"
```

```bash
bash .github/ci/syntax-check.sh
```

```bash
prove -I libs/perllib libs/perllib/t
```

```bash
for t in test_json_lock test_io test_auth_unit testmqttscan_parse testmqttgateway_pulse test_install_pth test_ms_credentials test_gateway_login_pause test_log; do python3 libs/pythonlib/testing/$t.py || echo "FAILED: $t"; done
```

| Directory | Contents |
|---|---|
| `webfrontend/` | Web interface: `html` (public), `htmlauth` (with login) |
| `templates/` | HTML templates and language files (`templates/system/lang`) |
| `libs/` | Libraries for the system and for plugins: `perllib`, `phplib`, `pythonlib`, `bashlib` |
| `sbin/`, `bin/` | System scripts, including LoxBerry Update (`sbin/loxberryupdate.pl`, per-version update scripts in `sbin/loxberryupdate/`) and the MQTT Gateway |
| `config/`, `data/`, `log/` | Settings, data and logs, each split into `system` and `plugins` |
| `system/` | Configuration of the services (Apache, cron, Samba, systemd and others) |
| `packages11.txt` – `packages13.txt` | Package lists for Debian 11, 12 and 13 |

On a LoxBerry this tree lives in `/opt/loxberry`.

**Developing plugins:** [developer section of the wiki](https://wiki.loxberry.de/entwickler/start), questions in [Discussions – Plugin development](https://github.com/LoxBerry-Project/Loxberry/discussions/categories/plugin-development).

### Support the project

LoxBerry stays free for everyone. If you would like to support the project, you can [become a sponsor](https://github.com/sponsors/LoxBerry-Project) with a monthly or one-time contribution.

### License

[Apache License 2.0](LICENCE)

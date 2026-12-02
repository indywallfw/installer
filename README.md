Indywall installer
==================

The installer for the Indywall firewall: a scriptable replacement for
bsdinstaller, based on bsdinstall, that uses the cpdup utility to clone
the running live system onto the target disk.

The scripts plug into the base system's bsdinstall directory and adjust
its workflow and branding for Indywall. Every dialog is titled "Indywall
Installer".

Final configuration
-------------------

After the system is copied, the Final Configuration menu offers:

- **Root Password**: set the password of the system management account.
- **Host Name**: name the system (default `Indywall.internal`), shown in
  the web GUI as `root@<host>.<domain>` (`opnsense-hostname.sh`).
- **LAN Address**: the firewall's LAN address and prefix length (default
  `10.23.5.1/24`), for networks where 10.23.5.0/24 is already in use
  (`opnsense-lan.sh`). The IPv4 DHCP pool of LAN moves into the new
  network (`.100` to `.199` of the address's /24, or `.10` to `.99` when
  the firewall's own address is in that range). Prefix lengths 8 to 24
  are accepted; a network that overlaps the WAN address the live system
  has is refused. IPv6 on LAN (tracking WAN) is not changed.

  The install media's LAN is on a random link-local address (core's
  `rc.syshook.d/early/20-livemode-lan`), so the live system never holds
  the address the installed firewall gets and serves no DHCP. Right after
  the root password (`opnsense-lan --auto`) the installer checks that
  address, 10.23.5.1/24 unless an imported configuration had another, on
  the LAN with an ARP probe from the LAN port (`opnsense-arpprobe.py`,
  RFC 5227: devices answer even when they ignore ping, and no route into
  the new network is needed). When it is free it is written into the
  installed system and taken on the live LAN at once, without a
  question, so another image being installed sees it in use. Only an
  address another device has (the installer names its MAC address), or a
  network that overlaps the WAN address the live system got, is asked
  about, with the reason. The menu item can change it any time (the new
  address is checked and taken the same way, the old one given up), and
  Complete Install repeats the automatic step while the installed system
  would still have the link-local address: the installed firewall always
  boots on its own LAN address and needs nothing on the console. "Use it
  anyway" gives a clashing address without taking it, for a firewall
  that replaces that device or will run on another network. When LAN
  cannot be probed (no link, no LAN port in the configuration) the
  address counts as free.
- **GeoIP Database**: enter a MaxMind GeoLite2 account ID and license key
  for country blocking (`opnsense-geoip.sh`). The Indywall plugin then
  downloads the database at first boot and keeps it current daily.
- **License Key**: enter the customer's Indywall license key
  (`opnsense-license.sh`). It is stored in the installed system; the
  Indywall plugin activates it with the license server as soon as the
  system is online at first boot. It can also be entered later on the
  Indywall: License page.
- **Complete Install**: confirm and exit.

The scripts keep their `opnsense-*` file names so the rest of the system
(core's `opnsense-installer` launcher, bsdinstall) finds them unchanged.

How the image uses this repository
----------------------------------

The Indywall image installs this code as the `opnsense-installer` package,
built by the `opnsense/installer` port in
[indywallfw/ports](https://github.com/indywallfw/ports). The port pins a
commit of this repository (`GH_TAGNAME`), so a change here reaches the
image only after the port is updated:

1. Merge the change into `master` here.
2. In the ports repository, set `GH_TAGNAME` in `opnsense/installer/Makefile`
   to the new commit and regenerate `distinfo` (`make makesum`).
3. When a script is added or removed, update `opnsense/installer/pkg-plist`
   as well; files missing from it are silently left out of the package.

A new script also needs an entry in `src/Makefile` (`SCRIPTS`).

Origin
------

Indywall is built on [OPNsense](https://opnsense.org). This repository is a
fork of [opnsense/installer](https://github.com/opnsense/installer) and
remains available under the BSD 2-clause license in `LICENSE`.

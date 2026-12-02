#!/bin/sh
#-
# Copyright (c) 2026 Indywall
# All rights reserved.
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions
# are met:
# 1. Redistributions of source code must retain the above copyright
#    notice, this list of conditions and the following disclaimer.
# 2. Redistributions in binary form must reproduce the above copyright
#    notice, this list of conditions and the following disclaimer in the
#    documentation and/or other materials provided with the distribution.
#
# THIS SOFTWARE IS PROVIDED BY THE AUTHOR AND CONTRIBUTORS ``AS IS'' AND
# ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
# IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
# ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR OR CONTRIBUTORS BE LIABLE
# FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
# DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS
# OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION)
# HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
# LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY
# OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF
# SUCH DAMAGE.

# LAN address of the installed system, for networks where the default
# 10.23.5.1/24 is already in use. The IPv4 DHCP pool of LAN moves into the
# new network with it; IPv6 (tracking WAN) is not touched. An address that
# another device on LAN already answers for (ARP probe) is only kept when
# the installer is told this firewall replaces that device.

. ${OPNSENSE_SUBR:-/usr/libexec/bsdinstall/opnsense.subr} || exit 1

TITLE="LAN Address"
PHP=/usr/local/bin/php
PREFIX_MIN=8
PREFIX_MAX=24

# check <address/prefix>: empty output when acceptable, else the reason
check()
{
	case "${1}" in
	*/*)
		;;
	*)
		echo "Enter the address with its prefix length, e.g. 192.168.10.1/24."
		return
		;;
	esac
	_ADDR=${1%/*}
	_PREFIX=${1#*/}
	if ! _IP=$(opnsense_ip2int "${_ADDR}"); then
		echo "\"${_ADDR}\" is not an IPv4 address."
		return
	fi
	if ! echo "${_PREFIX}" | grep -Eqx '[0-9]{1,2}' || \
	    [ ${_PREFIX} -lt ${PREFIX_MIN} -o ${_PREFIX} -gt ${PREFIX_MAX} ]; then
		echo "The prefix length must be ${PREFIX_MIN} to ${PREFIX_MAX} (/24 = 255.255.255.0)."
		return
	fi
	_FIRST=$(( _IP >> 24 ))
	if [ ${_FIRST} -eq 0 -o ${_FIRST} -eq 127 -o ${_FIRST} -ge 224 ] || \
	    [ $(( _IP >> 16 )) -eq $(( (169 << 8) | 254 )) ]; then
		echo "${_ADDR} cannot be used on a network (loopback, link-local, multicast or reserved)."
		return
	fi
	_MASK=$(opnsense_mask ${_PREFIX})
	_NET=$(( _IP & _MASK ))
	_BCAST=$(( _NET | (~_MASK & 0xffffffff) ))
	if [ ${_IP} -eq ${_NET} -o ${_IP} -eq ${_BCAST} ]; then
		echo "${_ADDR} is the network or broadcast address of $(opnsense_int2ip ${_NET})/${_PREFIX}."
		return
	fi
	_WAN=$(opnsense_wan_network "${WANIF}")
	if [ -n "${_WAN}" ] && opnsense_overlap ${_ADDR} ${_PREFIX} ${_WAN}; then
		echo "$(opnsense_int2ip ${_NET})/${_PREFIX} overlaps the WAN network (WAN has ${_WAN% *}): choose another network."
		return
	fi
	# last, as it asks the network (a few seconds): another device already
	# has the address
	if _MAC=$(opnsense_ip_in_use "${_ADDR}" "${LANIF}"); then
		echo "${_ADDR} is already used by another device on the LAN (${_MAC}): choose another address."
	fi
}

# in_use <address>: another device on LAN answers for it: ask whether to
# choose another address (true) or keep this one (false, e.g. this
# firewall replaces that device); false when nobody answered
in_use()
{
	bsddialog --backtitle "Indywall Installer" --title "${TITLE}" \
	    --infobox "Checking whether ${1} is free on LAN..." 3 62
	_BY=$(opnsense_lan_taken "${1}" "${LANIF}") || return 1
	bsddialog --backtitle "Indywall Installer" --title "${TITLE}" \
	    --yes-label "Choose another" --no-label "Use it anyway" --yesno \
	    "${1} is already used by another device on LAN\n(MAC address ${_BY}). Two devices with the same address\ndisrupt the network. Use it anyway only if this firewall\nreplaces that device." 10 66
	# only an explicit "Use it anyway" keeps it, not Esc (255)
	[ $? -ne 1 ]
}

# current LAN address, prefix, WAN and LAN device of the installed system
IFS='|' read LANIP LANPREFIX WANIF LANIF <<EOF
$(opnsense_lan_current)
EOF

if ! opnsense_ip2int "${LANIP}" > /dev/null; then
	# an imported configuration without a fixed LAN address: nothing to give
	[ -n "${AUTO}" ] && exit 0
	bsddialog --backtitle "Indywall Installer" --title "${TITLE}" \
	    --msgbox "LAN has no fixed IPv4 address in this configuration${LANIP:+ (${LANIP})}.\nIt can be set after installation on the console (option 2)." 7 66
	exit 0
fi

VALUE="${LANIP}/${LANPREFIX}"
QUESTION="LAN address of this firewall and prefix length\n(e.g. 192.168.10.1/24). Use another network if\n10.23.5.0/24 is already in use where it is installed:"
bsddialog --backtitle "Indywall Installer" --title "${TITLE}" \
    --infobox "Checking ${VALUE}..." 3 50
# the address clashes where the firewall is being installed: say so first
CLASH=
CONFLICT=$(opnsense_lan_conflict)
if [ -n "${CONFLICT}" ]; then
	CLASH=yes
	QUESTION="${CONFLICT% *} is already in use on the WAN side\n(WAN has ${CONFLICT#* }). Choose another LAN network for\nthis firewall, with its prefix length (e.g. 192.168.10.1/24):"
else
	# or another device on LAN has the current address
	TAKEN=$(opnsense_lan_taken "${LANIP}" "${LANIF}")
	if [ -n "${TAKEN}" ]; then
		QUESTION="${LANIP} is already used by another device on LAN\n(MAC address ${TAKEN}). Choose another LAN address for\nthis firewall, with its prefix length (e.g. 192.168.10.1/24):"
	fi
fi
ANSWER=$(mktemp /tmp/lan.XXXXXX)

while :; do
	if ! bsddialog --backtitle "Indywall Installer" --title "${TITLE}" --clear \
	    --inputbox "${QUESTION}" 11 62 "${VALUE}" 2> ${ANSWER}; then
		rm -f ${ANSWER}
		exit 0
	fi
	VALUE=$(cat ${ANSWER})
	REASON=$(check "${VALUE}")
	if [ -n "${REASON}" ]; then
		bsddialog --backtitle "Indywall Installer" --title "${TITLE}" --ok-label "Back" \
		    --msgbox "${REASON}" 7 66
		continue
	fi
	# a valid address another device on LAN already has: choose another
	# one, unless this firewall replaces that device
	in_use "${VALUE%/*}" && continue
	break
done

# KEEP: the address goes into the installed system but is not taken on the
# live LAN (it clashes here; the firewall will run on another network)
KEEP=
if [ -z "${AUTO}" -o -n "${CLASH}" ]; then
	ANSWER=$(mktemp /tmp/lan.XXXXXX)
	while :; do
		if ! bsddialog --backtitle "Indywall Installer" --title "${TITLE}" --clear \
		    --inputbox "${QUESTION}" 11 62 "${VALUE}" 2> ${ANSWER}; then
			# the installed system must not keep the install media's
			# link-local address: give it this one anyway, or ask again
			if ! opnsense_lan_pending; then
				rm -f ${ANSWER}
				exit 0
			fi
			if bsddialog --backtitle "Indywall Installer" --title "${TITLE}" \
			    --yes-label "Use it" --no-label "Back" --yesno \
			    "The firewall needs a LAN address. Use ${LANIP}/${LANPREFIX} anyway?\nOnly if the firewall will run on another network: here it\nclashes with what is already there." 8 66; then
				VALUE="${LANIP}/${LANPREFIX}"
				KEEP=yes
				break
			fi
			continue
		fi
		VALUE=$(cat ${ANSWER})
		bsddialog --backtitle "Indywall Installer" --title "${TITLE}" \
		    --infobox "Checking ${VALUE}..." 3 50
		REASON=$(check "${VALUE}")
		[ -z "${REASON}" ] && break
		bsddialog --backtitle "Indywall Installer" --title "${TITLE}" --ok-label "Back" \
		    --msgbox "${REASON}" 7 66
	done
	rm -f ${ANSWER}
fi

ADDRESS=${VALUE%/*}
PREFIX=${VALUE#*/}
IP=$(opnsense_ip2int ${ADDRESS})
# the DHCP pool in the address's /24 (inside the network, as the prefix is
# 24 or shorter): .100-.199 as by default, .10-.99 when the firewall
# itself is in that range
BASE=$(( IP & 0xffffff00 ))
HOST=$(( IP & 255 ))
if [ ${HOST} -ge 100 -a ${HOST} -le 199 ]; then
	POOLSTART=$(opnsense_int2ip $(( BASE + 10 )))
	POOLEND=$(opnsense_int2ip $(( BASE + 99 )))
else
	POOLSTART=$(opnsense_int2ip $(( BASE + 100 )))
	POOLEND=$(opnsense_int2ip $(( BASE + 199 )))
fi

# saved through the configuration class so a backup and the change
# history are kept; the values only reach PHP as arguments
RESULT=$(chroot ${BSDINSTALL_CHROOT} ${PHP} -- "${ADDRESS}" "${PREFIX}" "${POOLSTART}" "${POOLEND}" 2>&1 <<'EOF'
<?php
require_once('/usr/local/opnsense/mvc/script/load_phalcon.php');
$config = OPNsense\Core\Config::getInstance();
$config->lock();
$cnf = $config->object();
$cnf->interfaces->lan->ipaddr = $argv[1];
$cnf->interfaces->lan->subnet = $argv[2];
$pools = 0;
/* Dnsmasq, the DHCP server of a new system: the IPv4 ranges on LAN */
if (isset($cnf->dnsmasq)) {
    foreach ($cnf->dnsmasq->dhcp_ranges as $range) {
        if ((string)$range->interface === 'lan' &&
            filter_var((string)$range->start_addr, FILTER_VALIDATE_IP, FILTER_FLAG_IPV4) !== false) {
            $range->start_addr = $argv[3];
            $range->end_addr = $argv[4];
            $pools++;
        }
    }
}
/* the ISC DHCP server of an imported older configuration */
if (isset($cnf->dhcpd->lan->range)) {
    $cnf->dhcpd->lan->range->from = $argv[3];
    $cnf->dhcpd->lan->range->to = $argv[4];
    $pools++;
}
$config->save(['description' => 'Installer: LAN address set']);
echo "LAN address: {$argv[1]}/{$argv[2]}\n";
echo $pools ? "DHCP pool: {$argv[3]} to {$argv[4]}\n" : "No DHCP pool on LAN was changed.\n";
echo "Web console after installation: https://{$argv[1]}/";
EOF
)

# the handover: the live system takes the address on the LAN now, unless
# it clashes here
if [ -z "${KEEP}" ]; then
	opnsense_lan_claim "${ADDRESS}" "${PREFIX}" "${LANIF}"
fi

if [ -n "${AUTO}" -a -z "${CLASH}" ]; then
	# checked and free: shown, nothing to answer
	bsddialog --backtitle "Indywall Installer" --title "${TITLE}" \
	    --infobox "${RESULT}" 6 66
	sleep ${OPNSENSE_LAN_PAUSE:-3}
else
	bsddialog --backtitle "Indywall Installer" --title "${TITLE}" \
	    --msgbox "${RESULT}" 9 66
fi

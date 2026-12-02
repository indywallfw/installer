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
# new network with it; IPv6 (tracking WAN) is not touched.

TITLE="LAN Address"
PHP=/usr/local/bin/php
OCTET='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'
PREFIX_MIN=8
PREFIX_MAX=24

# ip2int <a.b.c.d>: the address as a number (no leading zeros, which the
# shell would read as octal)
ip2int()
{
	echo "${1}" | grep -Eqx "${OCTET}(\\.${OCTET}){3}" || return 1
	_OLDIFS=${IFS}
	IFS=.
	set -- ${1}
	IFS=${_OLDIFS}
	echo $(( (${1} << 24) | (${2} << 16) | (${3} << 8) | ${4} ))
}

int2ip()
{
	echo "$(( (${1} >> 24) & 255 )).$(( (${1} >> 16) & 255 )).$(( (${1} >> 8) & 255 )).$(( ${1} & 255 ))"
}

mask()
{
	echo $(( (0xffffffff << (32 - ${1})) & 0xffffffff ))
}

# the WAN network as the live system has it now ("<address> <0xnetmask>"),
# empty while WAN has no address yet
wan_network()
{
	[ -n "${WANIF}" ] || return 0
	ifconfig "${WANIF}" inet 2> /dev/null | awk '$1 == "inet" { print $2, $4; exit }'
}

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
	if ! _IP=$(ip2int "${_ADDR}"); then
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
	_MASK=$(mask ${_PREFIX})
	_NET=$(( _IP & _MASK ))
	_BCAST=$(( _NET | (~_MASK & 0xffffffff) ))
	if [ ${_IP} -eq ${_NET} -o ${_IP} -eq ${_BCAST} ]; then
		echo "${_ADDR} is the network or broadcast address of $(int2ip ${_NET})/${_PREFIX}."
		return
	fi
	_WAN=$(wan_network)
	if [ -n "${_WAN}" ]; then
		_WANIP=$(ip2int "${_WAN% *}") || return 0
		_WANMASK=$(( ${_WAN#* } ))
		_COMMON=$(( _MASK & _WANMASK ))
		if [ $(( _IP & _COMMON )) -eq $(( _WANIP & _COMMON )) ]; then
			echo "$(int2ip ${_NET})/${_PREFIX} overlaps the WAN network (WAN has ${_WAN% *}): choose another network."
		fi
	fi
}

# current LAN address, prefix and WAN device of the installed system
# ("<address>|<prefix>|<device>")
CURRENT=$(echo '<?php $c = @simplexml_load_file("/conf/config.xml");
    if ($c !== false) { echo $c->interfaces->lan->ipaddr, "|", $c->interfaces->lan->subnet, "|", $c->interfaces->wan->if; }' | \
    chroot ${BSDINSTALL_CHROOT} ${PHP} 2> /dev/null)
IFS='|' read LANIP LANPREFIX WANIF <<EOF
${CURRENT}
EOF

if ! ip2int "${LANIP}" > /dev/null; then
	bsddialog --backtitle "Indywall Installer" --title "${TITLE}" \
	    --msgbox "LAN has no fixed IPv4 address in this configuration${LANIP:+ (${LANIP})}.\nIt can be set after installation on the console (option 2)." 7 66
	exit 0
fi

VALUE="${LANIP}/${LANPREFIX}"
ANSWER=$(mktemp /tmp/lan.XXXXXX)

while :; do
	if ! bsddialog --backtitle "Indywall Installer" --title "${TITLE}" --clear \
	    --inputbox "LAN address of this firewall and prefix length\n(e.g. 192.168.10.1/24). Use another network if\n10.23.5.0/24 is already in use where it is installed:" 11 58 \
	    "${VALUE}" 2> ${ANSWER}; then
		rm -f ${ANSWER}
		exit 0
	fi
	VALUE=$(cat ${ANSWER})
	REASON=$(check "${VALUE}")
	[ -z "${REASON}" ] && break
	bsddialog --backtitle "Indywall Installer" --title "${TITLE}" --ok-label "Back" \
	    --msgbox "${REASON}" 7 66
done

rm -f ${ANSWER}

ADDRESS=${VALUE%/*}
PREFIX=${VALUE#*/}
IP=$(ip2int ${ADDRESS})
# the DHCP pool in the address's /24 (inside the network, as the prefix is
# 24 or shorter): .100-.199 as by default, .10-.99 when the firewall
# itself is in that range
BASE=$(( IP & 0xffffff00 ))
HOST=$(( IP & 255 ))
if [ ${HOST} -ge 100 -a ${HOST} -le 199 ]; then
	POOLSTART=$(int2ip $(( BASE + 10 )))
	POOLEND=$(int2ip $(( BASE + 99 )))
else
	POOLSTART=$(int2ip $(( BASE + 100 )))
	POOLEND=$(int2ip $(( BASE + 199 )))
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

bsddialog --backtitle "Indywall Installer" --title "${TITLE}" \
    --msgbox "${RESULT}" 9 66

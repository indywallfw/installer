#!/bin/sh
#-
# Copyright (c) 2019-2021 Franco Fichtner <franco@opnsense.org>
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

SIZE_BOOT=$((512 * 1024))
SIZE_EFI=$((260 * 1024 * 1024))
SIZE_MIN=$((4 * 1024 * 1024 * 1024))
SIZE_SWAP=$((8 * 1024 * 1024 * 1024))
SIZE_SWAPMIN=$((30 * 1024 * 1024 * 1024))

OPNSENSE_IMPORTER="/usr/local/sbin/opnsense-importer"

opnsense_check_memory()
{
	TYPE=${1}

	MEM=$(sysctl -n hw.realmem)
	MEM=$((MEM / 1024 / 1024))
	MEM_MIN=$((3 * 1000)) # a little lower to account for missing pages

	if [ ${MEM} -lt ${MEM_MIN} ]; then
		if ! bsddialog --backtitle "Indywall Installer" --title "${TYPE} Configuration" \
		    --yes-label "Proceed anyway" --no-label "Cancel" --yesno \
		    "The installer detected only ${MEM}MB of RAM. Since\n
this is a live image, copying the full file system\n
to another disk requires at least ${MEM_MIN}MB of RAM\n
and is generally advised for good operation." 0 0; then
			exit 1
		fi
	fi
}

opnsense_load_disks()
{
	OPNSENSE_SDISKS=
	OPNSENSE_DISKS=

	for DEVICE in $(find /dev -d 1 \! -type d); do
		DEVICE=${DEVICE##/dev/}

		if [ -z "$(echo ${DEVICE} | grep -ix "[a-z][a-z]*[0-9][0-9]*")" ]; then
			continue
		fi

		if [ -n "$(echo ${DEVICE} | grep -i "^tty")" ]; then
			continue
		fi

		if diskinfo ${DEVICE} > /tmp/diskinfo.tmp 2> /dev/null; then
			SIZE=$(cat /tmp/diskinfo.tmp | awk '{ print $3 }')
			eval export ${DEVICE}_size='${SIZE}'

			NAME=$(dmesg | grep "^${DEVICE}:" | head -n 1 | cut -d ' ' -f2- | tr -d '<' | cut -d '>' -f1 | tr -cd "[:alnum:][:space:]")
			eval export ${DEVICE}_name='${NAME:-Unknown disk}'

			OPNSENSE_DISKS="${OPNSENSE_DISKS} ${DEVICE}"
		fi
	done

	for DISK in ${OPNSENSE_DISKS}; do
		eval SIZE="\$${DISK}_size"
		eval NAME="\$${DISK}_name"
		OPNSENSE_SDISKS="${OPNSENSE_SDISKS}\"${DISK}\" \"<${NAME}> ($((SIZE / 1024 /1024 / 1024))GB)\"
"
	done

	export OPNSENSE_SDISKS # disk menu
	export OPNSENSE_DISKS # raw disks

	OPNSENSE_SPOOLS=
	OPNSENSE_POOLS=

	ZFSPOOLS=$(${OPNSENSE_IMPORTER} -z | tr ' ' ',')

	for ZFSPOOL in ${ZFSPOOLS}; do
		ZFSNAME=$(echo ${ZFSPOOL} | awk -F, '{ print $1 }')
		ZFSGUID=$(echo ${ZFSPOOL} | awk -F, '{ print $2 }')
		ZFSSIZE=$(echo ${ZFSPOOL} | awk -F, '{ print $3 }')
		OPNSENSE_POOLS="${OPNSENSE_POOLS} ${ZFSNAME}"
		OPNSENSE_SPOOLS="${OPNSENSE_SPOOLS}\"${ZFSNAME}\" \"<${ZFSGUID}> (${ZFSSIZE})\"
"
	done

	export OPNSENSE_SPOOLS # zfs pool menu
	export OPNSENSE_POOLS # raw zfs pools
}

opnsense_info()
{
	bsddialog --backtitle "Indywall Installer" --title "${1}" \
	    --msgbox "${2}" 0 0
}

opnsense_fatal()
{
	bsddialog --backtitle "Indywall Installer" --title "${1}" \
	    --ok-label "Cancel" --msgbox "${2}" 0 0
	exit 1
}

# opnsense_rootpass_default: true while root of the installed system still
# has the public default password of a new system ("indywall"); a
# configuration imported earlier keeps its own password and is false.
#
# Only the account named root counts: since OPNsense 26.7.8 live mode adds
# an "installer" account to the configuration, a copy of root with UID 0
# (core rc.subr.d/livemode), and one answer per UID 0 account made the
# result "defaultdefault", so the installer took the password as set.
# Anything but a clear "set" asks, so a missing or broken configuration
# never skips the question.
opnsense_rootpass_default()
{
	[ "$(echo '<?php $c = @simplexml_load_file("/conf/config.xml");
	    foreach (($c === false ? [] : $c->system->user) as $u) {
		if ((string)$u->name === "root") {
		    echo (string)$u->uid === "0" &&
		        !password_verify("indywall", (string)$u->password) ? "set" : "default";
		    break;
		}
	    }' | chroot ${BSDINSTALL_CHROOT} /usr/local/bin/php 2> /dev/null)" != "set" ]
}

OPNSENSE_OCTET='(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])'

# opnsense_ip2int <a.b.c.d>: the IPv4 address as a number; false for
# anything else (leading zeros too, which the shell would read as octal)
opnsense_ip2int()
{
	echo "${1}" | grep -Eqx "${OPNSENSE_OCTET}(\\.${OPNSENSE_OCTET}){3}" || return 1
	(
		IFS=.
		set -- ${1}
		echo $(( (${1} << 24) | (${2} << 16) | (${3} << 8) | ${4} ))
	)
}

opnsense_int2ip()
{
	echo "$(( (${1} >> 24) & 255 )).$(( (${1} >> 16) & 255 )).$(( (${1} >> 8) & 255 )).$(( ${1} & 255 ))"
}

# opnsense_mask <prefix length>: the netmask as a number
opnsense_mask()
{
	echo $(( (0xffffffff << (32 - ${1})) & 0xffffffff ))
}

# opnsense_lan_current: "<address>|<prefix>|<WAN device>|<LAN device>" of
# the installed system's LAN and WAN (the live system uses the same
# interface assignment)
opnsense_lan_current()
{
	echo '<?php $c = @simplexml_load_file("/conf/config.xml");
	    if ($c !== false) { echo $c->interfaces->lan->ipaddr, "|", $c->interfaces->lan->subnet, "|", $c->interfaces->wan->if, "|", $c->interfaces->lan->if; }' | \
	    chroot ${BSDINSTALL_CHROOT} /usr/local/bin/php 2> /dev/null
}

# where core's install media hook (rc.syshook.d/early/20-livemode-lan) left
# the LAN address it moved off: "<address>|<prefix>"
OPNSENSE_LIVE_LAN=${OPNSENSE_LIVE_LAN:-/tmp/indywall-live-lan}
# the address the installer took on the live LAN (opnsense_lan_claim)
OPNSENSE_LAN_CLAIMED=${OPNSENSE_LAN_CLAIMED:-/tmp/indywall-lan-claimed}

# opnsense_is_link_local <address>: the install media's LAN range
opnsense_is_link_local()
{
	case "${1}" in
	169.254.*)
		opnsense_ip2int "${1}" > /dev/null
		;;
	*)
		return 1
		;;
	esac
}

# opnsense_lan_pending: the installed system still has the install media's
# link-local LAN address: the installer has not given it its own yet
opnsense_lan_pending()
{
	IFS='|' read _LP_IP _LP_REST <<EOF
$(opnsense_lan_current)
EOF
	opnsense_is_link_local "${_LP_IP}"
}

# opnsense_lan_wanted: "<address>|<prefix>|<WAN device>|<LAN device>" the
# installed system is to get: its own LAN address, or while that is still
# the install media's link-local one, the address the media moved off (the
# default 10.23.5.1/24, or an imported configuration's), else the factory
# default
opnsense_lan_wanted()
{
	IFS='|' read _LW_IP _LW_PREFIX _LW_WANIF _LW_LANIF <<EOF
$(opnsense_lan_current)
EOF
	if opnsense_is_link_local "${_LW_IP}"; then
		IFS='|' read _LW_IP _LW_PREFIX <<EOF
$(cat ${OPNSENSE_LIVE_LAN} 2> /dev/null)
EOF
		if ! opnsense_ip2int "${_LW_IP}" > /dev/null || opnsense_is_link_local "${_LW_IP}"; then
			_LW_IP=10.23.5.1
			_LW_PREFIX=24
		fi
	fi
	echo "${_LW_IP}|${_LW_PREFIX}|${_LW_WANIF}|${_LW_LANIF}"
}

# opnsense_lan_claim <address> <prefix> <LAN device>: the live system takes
# the address the installed system gets on the live LAN, so it is in use
# from now on (another image checking it sees it taken) and the console and
# web GUI answer on it; an address claimed before is given up
opnsense_lan_claim()
{
	[ -n "${3}" ] && ifconfig "${3}" > /dev/null 2>&1 || return 1
	_CL_OLD=$(cat ${OPNSENSE_LAN_CLAIMED} 2> /dev/null)
	if [ -n "${_CL_OLD}" -a "${_CL_OLD}" != "${1}" ]; then
		ifconfig "${3}" inet "${_CL_OLD}" -alias > /dev/null 2>&1
	fi
	if [ "${_CL_OLD}" != "${1}" ]; then
		ifconfig "${3}" inet "${1}/${2}" alias > /dev/null 2>&1 || return 1
		echo "${1}" > ${OPNSENSE_LAN_CLAIMED}
	fi
}

# opnsense_ip_in_use <address> <LAN device>: another device on the LAN
# segment has <address>: prints its MAC address. False when no device
# answers, or without the device.
#
# An address the live system does not have is asked for with ARP, which a
# device answers even when it ignores ping: a temporary host route sends
# the request out of <device> whatever the address's network (the live
# system's LAN is still the default network). For an address the live
# system itself has on <device> (the default 10.23.5.1), the kernel's
# report of another device using it counts.
opnsense_ip_in_use()
{
	_IU_IP=${1}
	_IU_DEV=${2}
	opnsense_ip2int "${_IU_IP}" > /dev/null || return 1
	[ -n "${_IU_DEV}" ] && ifconfig "${_IU_DEV}" > /dev/null 2>&1 || return 1
	_IU_RE=$(echo "${_IU_IP}" | sed 's/\./\\./g')
	if ifconfig "${_IU_DEV}" inet 2> /dev/null | awk '$1 == "inet" { print $2 }' | grep -qx "${_IU_RE}"; then
		_IU_MAC=$(dmesg 2> /dev/null | sed -n -E \
		    "s/^arp: ([0-9a-f]{2}(:[0-9a-f]{2}){5}) is using my IP address ${_IU_RE} on ${_IU_DEV}!.*/\1/p" | tail -n 1)
	else
		_IU_ROUTE=
		if route -n add -host "${_IU_IP}" -interface "${_IU_DEV}" > /dev/null 2>&1; then
			_IU_ROUTE=yes
		fi
		ping -c 2 -t 3 "${_IU_IP}" > /dev/null 2>&1
		_IU_MAC=$(arp -n "${_IU_IP}" 2> /dev/null | \
		    sed -n -E "s/^.* at ([0-9a-f]{2}(:[0-9a-f]{2}){5}) on ${_IU_DEV} .*/\1/p" | head -n 1)
		# leave no trace, the address may become the firewall's own: the
		# ARP entry first, as it hangs off the host route
		arp -d "${_IU_IP}" > /dev/null 2>&1
		[ -n "${_IU_ROUTE}" ] && route -n delete -host "${_IU_IP}" > /dev/null 2>&1
	fi
	[ -n "${_IU_MAC}" ] || return 1
	echo "${_IU_MAC}"
}

# opnsense_lan_problem: what is wrong with the installed system's LAN
# address where it is being installed, as the Final Configuration menu says
# it: its network is in use on WAN, or another device on the LAN has the
# address; nothing when neither
opnsense_lan_problem()
{
	if _LP=$(opnsense_lan_conflict); then
		echo "${_LP% *} is in use on WAN"
	elif _LP=$(opnsense_lan_in_use); then
		echo "${_LP% *} is used by ${_LP#* } on LAN"
	fi
}

# opnsense_lan_label: the "LAN Address" line of the Final Configuration
# menu: what is wrong with the address the installed system is to get, or
# the address (with a note while it still has to be checked and given)
opnsense_lan_label()
{
	_LL=$(opnsense_lan_problem)
	if [ -n "${_LL}" ]; then
		echo "Change required: ${_LL}"
		return 0
	fi
	IFS='|' read _LL_IP _LL_PREFIX _LL_REST <<EOF
$(opnsense_lan_wanted)
EOF
	if ! opnsense_ip2int "${_LL_IP}" > /dev/null; then
		echo "LAN IP of this firewall (set on the console after installing)"
	elif opnsense_lan_pending; then
		echo "LAN IP of this firewall: ${_LL_IP}/${_LL_PREFIX} (checked at Complete Install)"
	else
		echo "LAN IP of this firewall: ${_LL_IP}/${_LL_PREFIX}"
	fi
}

# opnsense_lan_in_use: another device on the LAN already has the address
# the installed system is to get: prints "<address> <MAC address>"
opnsense_lan_in_use()
{
	IFS='|' read _LU_IP _LU_PREFIX _LU_WANIF _LU_LANIF <<EOF
$(opnsense_lan_wanted)
EOF
	_LU_MAC=$(opnsense_ip_in_use "${_LU_IP}" "${_LU_LANIF}") || return 1
	echo "${_LU_IP} ${_LU_MAC}"
}

# opnsense_wan_network <device>: "<address> <0xnetmask>" the live system has
# on WAN now, empty while WAN has no address
opnsense_wan_network()
{
	[ -n "${1}" ] || return 0
	ifconfig "${1}" inet 2> /dev/null | awk '$1 == "inet" { print $2, $4; exit }'
}

# opnsense_overlap <address> <prefix> <WAN address> <0xWAN netmask>: the
# network of <address>/<prefix> and the WAN network share addresses
opnsense_overlap()
{
	_OV_IP=$(opnsense_ip2int "${1}") || return 1
	_OV_WAN=$(opnsense_ip2int "${3}") || return 1
	_OV_COMMON=$(( $(opnsense_mask ${2}) & ${4} ))
	[ $(( _OV_IP & _OV_COMMON )) -eq $(( _OV_WAN & _OV_COMMON )) ]
}

# opnsense_lan_conflict: the installed system's LAN network is already in
# use on the network the live system reached on WAN (the default
# 10.23.5.0/24 used upstream as well): prints "<LAN network>/<prefix>
# <WAN address>"; false without a conflict, a fixed LAN address or a WAN
# address
opnsense_lan_conflict()
{
	IFS='|' read _LC_IP _LC_PREFIX _LC_WANIF _LC_LANIF <<EOF
$(opnsense_lan_wanted)
EOF
	_LC_INT=$(opnsense_ip2int "${_LC_IP}") || return 1
	echo "${_LC_PREFIX}" | grep -Eqx '[0-9]{1,2}' && [ ${_LC_PREFIX} -le 32 ] || return 1
	_LC_WAN=$(opnsense_wan_network "${_LC_WANIF}")
	[ -n "${_LC_WAN}" ] || return 1
	opnsense_overlap ${_LC_IP} ${_LC_PREFIX} ${_LC_WAN} || return 1
	echo "$(opnsense_int2ip $(( _LC_INT & $(opnsense_mask ${_LC_PREFIX}) )))/${_LC_PREFIX} ${_LC_WAN% *}"
}

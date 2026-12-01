#!/bin/sh
#-
# Copyright (c) 2021 Franco Fichtner <franco@opnsense.org>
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

# the tests point OPNSENSE_SUBR at stubs; the installer image never sets it
. ${OPNSENSE_SUBR:-/usr/libexec/bsdinstall/opnsense.subr} || exit 1

TITLE="Reset Password"

# same rules as a new install (opnsense-rootpass.sh): the defaults of a new
# system ("indywall") and of OPNsense are public, so neither may come back
MINLEN=8

opnsense_load_disks

PASS1=$(mktemp /tmp/passwd.XXXXXX)
PASS2=$(mktemp /tmp/passwd.XXXXXX)
trap 'rm -f ${PASS1} ${PASS2}' EXIT

[ -z "${OPNSENSE_SDISKS}${OPNSENSE_SPOOLS}" ] && opnsense_fatal "${TITLE}" "No suitable disks found in the system"

exec 5>&1
DISK=`echo ${OPNSENSE_SDISKS} ${OPNSENSE_SPOOLS} | xargs -o bsddialog --backtitle "Indywall Installer" \
	--title "${TITLE}" --cancel-label "Cancel" \
	--menu "Please select a disk to continue." \
	0 0 0 2>&1 1>&5` || exit 1
exec 5>&-

[ -z "${DISK}" ] && opnsense_fatal "${TITLE}" "No valid disk was selected"

notice()
{
	bsddialog --backtitle "Indywall Installer" --title "${TITLE}" "${@}" \
	    --ok-label "Back" --msgbox "${NOTICE}" 6 50
}

while :; do
	if ! bsddialog --backtitle "Indywall Installer" --title "${TITLE}" --clear --insecure "${@}" \
	    --passwordbox "Please select a password for the\nsystem management account (root):" 9 40 2> ${PASS1}; then
		exit 0
	fi
	PASSIN=$(cat ${PASS1})
	if [ ${#PASSIN} -lt ${MINLEN} ]; then
		NOTICE="The password needs at least ${MINLEN} characters."
		notice "${@}"
		continue
	fi
	case "${PASSIN}" in
	indywall|opnsense)
		NOTICE="\"${PASSIN}\" is a default password. Choose another."
		notice "${@}"
		continue
		;;
	esac
	if ! bsddialog --backtitle "Indywall Installer" --title "${TITLE}" --clear --insecure "${@}" \
	    --passwordbox "Please confirm the password for the\nsystem management account (root):" 9 40 2> ${PASS2}; then
		continue
	fi
	if ! diff -q ${PASS1} ${PASS2} > /dev/null; then
		NOTICE="The entered passwords did not match."
		notice "${@}"
		continue
	fi
	break
done

if (cat ${PASS1}; echo) | ${OPNSENSE_IMPORTER} -p ${DISK} 2>&1; then
	opnsense_info "${TITLE}" "Password reset completed"
else
	opnsense_fatal "${TITLE}" "Password reset failed"
fi

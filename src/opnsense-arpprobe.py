#!/usr/local/bin/python3
#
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

"""
opnsense-arpprobe <device> <IPv4 address> [<seconds>]

Is <address> already used by another device on the network of <device>?
Sends ARP probes (RFC 5227: sender address 0.0.0.0) and listens for an
answer. A ping cannot tell: the live system may hold the address itself
(the default LAN address), has no route into another network, and many
devices ignore pings, but every device answers ARP for its own address.

Prints the MAC address of the device that answered and exits 0; exits 1
when nobody answered within <seconds> (default 1.5); exits 2 when it could
not probe (no such device, no BPF device, not root).
"""

import fcntl
import ipaddress
import os
import select
import struct
import subprocess
import sys
import time

# FreeBSD <net/bpf.h> ioctls (amd64: struct ifreq is 32 bytes)
BIOCGBLEN = 0x40044266
BIOCSETIF = 0x8020426c
BIOCIMMEDIATE = 0x80044270
BIOCSHDRCMPLT = 0x80044275
BIOCSDIRECTION = 0x80044277
BPF_D_IN = 0

ETHERTYPE_ARP = 0x0806
BROADCAST = b'\xff' * 6
PROBES = 3
PROBE_GAP = 0.35


def mac_text(mac):
    return ':'.join('%02x' % b for b in mac)


def probe_frame(own_mac, target):
    """an ARP probe for target (IPv4Address) from own_mac (6 bytes), padded to 60 bytes"""
    arp = struct.pack('!HHBBH6s4s6s4s', 1, 0x0800, 6, 4, 1, own_mac, b'\x00' * 4, b'\x00' * 6, target.packed)
    frame = BROADCAST + own_mac + struct.pack('!H', ETHERTYPE_ARP) + arp
    return frame + b'\x00' * (60 - len(frame))


def claimant(frame, target, own_macs):
    """MAC (bytes) of the device frame says has target: an ARP request or reply
    sent from target by a device that is not this system, else None"""
    if len(frame) < 42 or struct.unpack('!H', frame[12:14])[0] != ETHERTYPE_ARP:
        return None
    htype, ptype, hlen, plen, op, sha, spa = struct.unpack('!HHBBH6s4s', frame[14:32])
    if (htype, ptype, hlen, plen) != (1, 0x0800, 6, 4) or op not in (1, 2):
        return None
    if spa != target.packed or sha in own_macs:
        return None
    return sha


def bpf_frames(buf):
    """the frames in a buffer read from BPF (struct bpf_hdr records, long-aligned)"""
    pos = 0
    while pos + 26 <= len(buf):
        caplen, _datalen, hdrlen = struct.unpack_from('=IIH', buf, pos + 16)
        if hdrlen == 0:
            return
        yield buf[pos + hdrlen:pos + hdrlen + caplen]
        pos += (hdrlen + caplen + 7) & ~7


def local_macs():
    """MAC addresses of all interfaces of this system"""
    out = subprocess.run(['/sbin/ifconfig'], capture_output=True, text=True).stdout
    macs = set()
    for line in out.splitlines():
        fields = line.split()
        if len(fields) >= 2 and fields[0] == 'ether':
            macs.add(bytes.fromhex(fields[1].replace(':', '')))
    return macs


def device_mac(device):
    out = subprocess.run(['/sbin/ifconfig', device, 'ether'], capture_output=True, text=True)
    for line in out.stdout.splitlines():
        fields = line.split()
        if len(fields) >= 2 and fields[0] == 'ether':
            return bytes.fromhex(fields[1].replace(':', ''))
    return None


def probe(device, target, seconds):
    own_mac = device_mac(device)
    if own_mac is None:
        raise OSError('%s: no such Ethernet device' % device)
    own_macs = local_macs() | {own_mac}
    fd = os.open('/dev/bpf', os.O_RDWR)
    try:
        fcntl.ioctl(fd, BIOCSETIF, struct.pack('16s16x', device.encode()))
        fcntl.ioctl(fd, BIOCIMMEDIATE, struct.pack('I', 1))
        fcntl.ioctl(fd, BIOCSHDRCMPLT, struct.pack('I', 1))
        # only frames from the network, never the probes this system sends
        fcntl.ioctl(fd, BIOCSDIRECTION, struct.pack('I', BPF_D_IN))
        buflen = struct.unpack('I', fcntl.ioctl(fd, BIOCGBLEN, struct.pack('I', 0)))[0]
        frame = probe_frame(own_mac, target)
        end = time.monotonic() + seconds
        sent = 0
        next_probe = time.monotonic()
        while True:
            now = time.monotonic()
            if now >= end:
                return None
            if sent < PROBES and now >= next_probe:
                os.write(fd, frame)
                sent += 1
                next_probe = now + PROBE_GAP
            wait = min(end, next_probe if sent < PROBES else end) - time.monotonic()
            readable, _, _ = select.select([fd], [], [], max(0.0, wait))
            if readable:
                for packet in bpf_frames(os.read(fd, buflen)):
                    mac = claimant(packet, target, own_macs)
                    if mac is not None:
                        return mac
    finally:
        os.close(fd)


def main(argv):
    if len(argv) not in (3, 4):
        sys.stderr.write('usage: opnsense-arpprobe <device> <IPv4 address> [<seconds>]\n')
        return 2
    try:
        target = ipaddress.IPv4Address(argv[2])
        seconds = float(argv[3]) if len(argv) == 4 else 1.5
        if not 0 < seconds <= 30:
            raise ValueError('seconds out of range')
    except ValueError as e:
        sys.stderr.write('opnsense-arpprobe: %s\n' % e)
        return 2
    try:
        mac = probe(argv[1], target, seconds)
    except Exception as e:
        # never exit 1 ("nobody answered") on an error: that would call the address free
        sys.stderr.write('opnsense-arpprobe: %s\n' % e)
        return 2
    if mac is None:
        return 1
    print(mac_text(mac))
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main(sys.argv))
    except Exception as e:
        sys.stderr.write('opnsense-arpprobe: %s\n' % e)
        sys.exit(2)

# Testing the Indywall installer

Every pull request runs `make test` on FreeBSD 15.1 (GitHub Actions,
`.github/workflows/tests.yml`); the **tests / unit** check must pass before
merging. New code and bug fixes come with tests; a fix comes with a test that
fails without it.

## Test mandate

Since 2026-12-02 (IWOPS-5). The 1.0.16 release candidate shipped a factory reset
that failed in the web GUI: its tests called a shared helper directly, but the
GUI reached it another way and crashed there. These rules apply to every pull
request, in every Indywall repository:

1. **Every major change comes with test cases in the same pull request**, in
   the suite that `make test` runs (so CI runs them on every later change
   too). Major means a new feature, any bug fix, or a change to behaviour that
   users, releases or security depend on: disk layout, root password, host
   name, licence, reset, anything shown on the console.
2. **Test every entry point the change touches, the way it runs in
   production**: each installer step and menu the change touches, through the
   step's script with the `bsddialog` stubs, the way the installer and the
   console menu call it (same arguments and answers). A test of a shared
   helper alone is not enough.
3. **A fix's test must fail without the fix.** Check it once by testing
   against the unfixed code, and say so in the pull request.
4. **The pull request names its tests** under "How it was tested", with the
   entry points they cover. Whatever cannot be tested automatically
   (installing the ISO on a VM or hardware, a reboot) is listed as a manual
   check for the release candidate, and the release is not published until
   that check has passed.
5. **No test, no merge**: a pull request that misses any of this is sent back,
   whoever wrote it, Claude sessions included.

## Running the tests

```sh
make test                          # fails on any failure, prints the report
cd tests && kyua test hostname_test && kyua report --verbose
```

Kyua and ATF are part of the FreeBSD base system; nothing to install. The
tests do not need root and never touch disks.

## Where tests live

`tests/`, one ATF (`atf-sh`) program per installer step, listed in
`tests/Kyuafile`:

| Script | Tests |
|--------|-------|
| `src/opnsense-hostname.sh` | `tests/hostname_test` |
| `src/opnsense-lan.sh` | `tests/lan_test` |
| `src/opnsense-rootpass.sh` | `tests/rootpass_test` |
| `src/opnsense-license.sh`, `src/opnsense-geoip.sh` | `tests/license_test` |
| `src/opnsense.subr.sh` | `tests/subr_test` |

- `tests/stubs.subr` replaces `bsddialog` (queued answers; every call is
  logged so tests can check prompts and prefilled values), `chroot`,
  `sysctl` and the installed system's programs.
- The disk steps (install, ufs, zfs, import, reset) are not unit tested.

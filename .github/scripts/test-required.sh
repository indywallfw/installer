#!/bin/bash
#
# Copyright (c) 2026 Indywall
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions
# are met:
#
# 1. Redistributions of source code must retain the above copyright
#    notice, this list of conditions and the following disclaimer.
#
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

# A bug fix comes with a test (TESTING.md, "Test mandate"): a pull
# request that fixes a bug and changes code must add or change a test, or
# say in its description why it cannot, on a line of its own:
#
#   No test: <reason, at least 15 characters>
#
# The "Full suite: PASS ..." and "No test:" lines count in the description
# or in a commit message of the pull request (IWQA-35): a description can
# come out empty or as the template, depending on how the pull request was
# opened, while the commit message is written with the change.
#
# A pull request is a bug fix when its branch is fix/..., bugfix/...,
# hotfix/... (also stable-1.0/hotfix-...) or its title says fix, fixes,
# fixed, bugfix or hotfix. Promotion and sync branches carry changes that
# were checked on their way in and are not checked again.
#
#   test-required.sh             check the pull request in the environment:
#                                PR_TITLE, PR_BODY, PR_COMMITS (the commit
#                                messages), PR_HEAD_REF and the changed
#                                files (one per line) on stdin
#   test-required.sh --self-test check the rules themselves
#
# TEST_PATHS (extended regular expression) overrides which files are tests.
# REQUIRE_FULL_SUITE=no drops the "Full suite: PASS" line for a repository
# that is not part of the firewall (licensing): its own tests check, run on
# every pull request, is its whole suite.

TEST_PATHS=${TEST_PATHS:-'(^|/)(tests?|e2e)/|(Test|_test)\.[A-Za-z0-9]+$|(^|/)test_[^/]*\.py$|_test$'}
DOCS_PATHS='\.(md|txt|rst)$|(^|/)(docs?|LICENSE[^/]*|\.github)(/|$)'

# is_fix <title> <branch>
is_fix()
{
	local TITLE=${1,,} BRANCH=${2,,}
	[[ ${BRANCH} =~ (^|/)(promote|sync|upstream|merge)[-/] ]] && return 1
	[[ ${BRANCH} =~ (^|/)(fix|bugfix|hotfix)[-/] ]] && return 0
	[[ ${TITLE} =~ (^|[^a-z0-9])(fix|fixes|fixed|bugfix|hotfix)([^a-z0-9]|$) ]]
}

# no_test_reason <body>: the reason given on a "No test:" line
no_test_reason()
{
	printf '%s\n' "${1}" | tr -d '\r' | \
	    sed -n -E 's/^[[:space:]>*-]*(\[[ xX]\][[:space:]]*)?no test:[[:space:]]*(.*[^[:space:]])[[:space:]]*$/\2/Ip' | head -n 1
}

# check <title> <branch> <body> < changed files: prints the verdict, false
# when the pull request lacks a test
check()
{
	local FILES CODE TESTS REASON
	FILES=$(grep -v '^$')
	if ! is_fix "${1}" "${2}"; then
		echo "ok: not a bug fix"
		return 0
	fi
	TESTS=$(printf '%s\n' "${FILES}" | grep -E -- "${TEST_PATHS}")
	CODE=$(printf '%s\n' "${FILES}" | grep -v -E -- "${TEST_PATHS}" | grep -v -E -- "${DOCS_PATHS}" | grep -v '^$')
	if [ -z "${CODE}" ]; then
		echo "ok: bug fix without code changes"
		return 0
	fi
	SUITE=$(full_suite "${3}")
	if [ "${REQUIRE_FULL_SUITE:-yes}" = no ]; then
		SUITE="whole suite: this repository's tests check"
	elif [ -z "${SUITE}" ]; then
		echo "missing: run the whole test suite offline on the build host (tools indywall/test-all.sh, with the fix in its tree) and paste its last line, \"Full suite: PASS ...\", into the description or a commit message."
		return 1
	fi
	if [ -n "${TESTS}" ]; then
		echo "ok: bug fix with tests ($(printf '%s\n' "${TESTS}" | tr '\n' ' ' | sed 's/ $//')); ${SUITE}"
		return 0
	fi
	REASON=$(no_test_reason "${3}")
	if [ ${#REASON} -ge 15 ]; then
		echo "ok: bug fix without a test, reason given: ${REASON}; ${SUITE}"
		return 0
	fi
	if [ -n "${REASON}" ]; then
		echo "missing: the \"No test:\" reason is too short (${#REASON} characters, at least 15): ${REASON}"
	else
		echo "missing: this bug fix changes code but no test. Add or change a test that fails without the fix (TESTING.md, \"Test mandate\"), or explain on a line of the description: \"No test: <reason>\"."
	fi
	return 1
}

# pr_text <body> <commit messages>: where the "Full suite" and "No test:"
# lines are looked for
pr_text()
{
	printf '%s\n%s\n' "${1}" "${2}"
}

# full_suite <body>: the "Full suite: PASS ..." line test-all.sh printed
full_suite()
{
	printf '%s\n' "${1}" | tr -d '\r' | grep -E -m 1 -o 'Full suite: PASS \(.*'
}

self_test()
{
	local FAILED=0 N=0
	expect()
	{
		local WANT=${1} TITLE=${2} BRANCH=${3} BODY FILES=${5} GOT
		BODY=$(printf '%b' "${4}")
		N=$((N + 1))
		if printf '%b' "${FILES}" | check "${TITLE}" "${BRANCH}" "${BODY}" > /dev/null; then
			GOT=pass
		else
			GOT=fail
		fi
		if [ "${GOT}" != "${WANT}" ]; then
			echo "self-test ${N}: expected ${WANT}, got ${GOT}: title='${TITLE}' branch='${BRANCH}' files='${FILES}'"
			FAILED=1
		fi
	}
	local PASS="Full suite: PASS (core 0050511786, plugins bf043b540, tools 21d7463, installer 4e7be71) on build, 2026-12-02 15:30 IST"
	# fixes by branch or title, with and without tests
	expect fail "Lockout misses fast attempts" "fix/lockout-burst" "${PASS}" 'src/etc/inc/x.inc\n'
	expect pass "Lockout misses fast attempts" "fix/lockout-burst" "${PASS}" 'src/etc/inc/x.inc\nsrc/opnsense/mvc/tests/app/Indywall/LockoutTest.php\n'
	expect fail "archivers/zstd: fix CVE-2026-124851 (IWOPS-15)" "zstd-cve" "${PASS}" 'archivers/zstd/Makefile\n'
	expect fail "Fixes the alias cache" "feature-x" "${PASS}" 'a/b.php\n'
	expect fail "Hotfix: SSH cannot be enabled" "stable-1.0/hotfix-67" "${PASS}" 'src/etc/inc/plugins.inc.d/openssh.inc\n'
	expect fail "x" "bugfix/y" "${PASS}" 'z.py\n'
	expect pass "Password Reset bug" "fix/reset" "${PASS}" 'src/opnsense-reset.sh\ntests/reset_test\n'
	expect pass "fix parser" "fix/p" "${PASS}" 'scripts/x.py\nscripts/tests/test_x.py\n'
	expect pass "fix gauge" "fix/g" "${PASS}" 'src/x.js\nsecurity/indywall/e2e/gauge.spec.mjs\n'
	expect pass "fix sbom" "fix/s" "${PASS}" 'indywall/sbom.py\ntests/indywall/test_sbom.py\n'
	# the whole suite must have passed: no line, a failed run, a quoted
	# instruction instead of the result
	expect fail "Password Reset bug" "fix/reset" "" 'src/opnsense-reset.sh\ntests/reset_test\n'
	expect fail "Password Reset bug" "fix/reset" "Full suite: FAIL in plugins (core 0050511786) on build" 'src/opnsense-reset.sh\ntests/reset_test\n'
	expect fail "Password Reset bug" "fix/reset" "paste the Full suite: PASS line here" 'src/opnsense-reset.sh\ntests/reset_test\n'
	expect pass "Password Reset bug" "fix/reset" "Tests:\r\n\`\`\`\r\n${PASS}\r\n\`\`\`" 'src/opnsense-reset.sh\ntests/reset_test\n'
	# not fixes
	expect pass "LAN Address in the Final Configuration menu (IWST-12)" "feat/lan-address" "" 'src/opnsense-lan.sh\n'
	expect pass "Prefix the logs" "feat/prefix" "" 'a.php\n'
	expect pass "Promote 1.0.16: fixes" "stable-1.0/promote-1.0.16" "" 'a.php\n'
	expect pass "Upstream sync 26.7.10 (fixes)" "sync/26.7.10" "" 'a.php\n'
	expect pass "Suffix handling" "feat/suffix" "" 'a.php\n'
	# fixes that change no code
	expect pass "fix typo in README" "fix/typo" "" 'README.md\n'
	expect pass "fix CI" "fix/ci" "" '.github/workflows/tests.yml\n'
	expect pass "fix docs" "fix/docs" "" 'docs/install.rst\nTESTING.md\n'
	# the "No test:" line (the whole suite still has to pass)
	expect pass "fix build flag" "fix/flag" "Something.\r\nNo test: build-only change, checked by the release build\r\n${PASS}" 'Makefile\n'
	expect pass "fix build flag" "fix/flag" "- [x] No test: build-only change, covered by release.sh\n${PASS}" 'Makefile\n'
	expect fail "fix build flag" "fix/flag" "No test: build-only change, checked by the release build" 'Makefile\n'
	expect fail "fix build flag" "fix/flag" "No test: trivial\n${PASS}" 'Makefile\n'
	expect fail "fix build flag" "fix/flag" "No test:\n${PASS}" 'Makefile\n'
	expect fail "fix build flag" "fix/flag" "There is no test: because\n${PASS}" 'Makefile\n'
	# a test file alone counts as code-free
	expect pass "fix flaky test" "fix/flaky" "" 'tests/hostname_test\n'
	# the lines in a commit message count as well (IWQA-35): a description
	# that came out empty or as the template does not fail a fix that has them
	local TEMPLATE="## Summary\r\n\r\n## Tests\r\n<!-- paste the Full suite: PASS line here -->"
	local COMMITS="IWFD-41: AdGuard follows LAN address changes\n\nTests: DnsWatchdogTest\n${PASS}\n\nCo-Authored-By: x"
	expect pass "IWFD-41: fix the restart loop" "fix/dns" "$(pr_text "" "${COMMITS}")" 'a.php\ntests/a/DnsWatchdogTest.php\n'
	expect pass "IWFD-41: fix the restart loop" "fix/dns" "$(pr_text "${TEMPLATE}" "${COMMITS}")" 'a.php\ntests/a/DnsWatchdogTest.php\n'
	expect pass "fix build flag" "fix/flag" "$(pr_text "" "fix build flag\n\nNo test: build-only change, checked by the release build\n${PASS}")" 'Makefile\n'
	expect pass "fix build flag" "fix/flag" "$(pr_text "No test: build-only change, checked by the release build" "fix build flag\n\n${PASS}")" 'Makefile\n'
	# ... and are held to the same rules there
	expect fail "IWFD-41: fix the restart loop" "fix/dns" "$(pr_text "${TEMPLATE}" "IWFD-41: x\n\nTests: none yet")" 'a.php\ntests/a/DnsWatchdogTest.php\n'
	expect fail "IWFD-41: fix the restart loop" "fix/dns" "$(pr_text "" "x\n\nFull suite: FAIL in plugins (core 0050511786) on build")" 'a.php\ntests/a/DnsWatchdogTest.php\n'
	expect fail "fix build flag" "fix/flag" "$(pr_text "" "fix build flag\n\nNo test: trivial\n${PASS}")" 'Makefile\n'
	expect fail "IWFD-41: fix the restart loop" "fix/dns" "$(pr_text "" "${COMMITS}")" 'a.php\n'
	# a repository whose own tests check is its whole suite (licensing)
	REQUIRE_FULL_SUITE=no expect pass "fix token expiry" "fix/token" "" 'src/x.py\ntests/test_x.py\n'
	REQUIRE_FULL_SUITE=no expect fail "fix token expiry" "fix/token" "" 'src/x.py\n'
	[ ${FAILED} -eq 0 ] && echo "self-test: ${N} cases passed"
	return ${FAILED}
}

if [ "${1}" = "--self-test" ]; then
	self_test
	exit $?
fi

VERDICT=$(check "${PR_TITLE}" "${PR_HEAD_REF}" "$(pr_text "${PR_BODY}" "${PR_COMMITS}")")
STATUS=$?
echo "${VERDICT}"
if [ ${STATUS} -ne 0 ] && [ -n "${GITHUB_ACTIONS}" ]; then
	echo "::error title=Bug fix without a test::${VERDICT#missing: }"
fi
exit ${STATUS}

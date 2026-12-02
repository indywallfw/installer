<!--
Base branch:

  every branch  ->  master
-->

**What and why**

What this pull request changes and why.

**How it was tested**

Checks run (tests, lint) and where it was tried (test VM, build, server).
Test mandate (TESTING.md): every major change comes with test cases in
`make test`, covering each entry point it touches the way it runs in
production.

- [ ] Tests added (file and test names):
- [ ] Entry points covered:
- [ ] Bug fix: the new test fails without the fix (checked)
- [ ] Bug fix: the whole test suite passed offline on the build host with this change (tools `indywall/test-all.sh`); paste its last line, starting with "Full suite: PASS", on the line below:


- [ ] Not testable automatically: manual check for the RC:

**Related task or issue**

Link the IndypenDance task (e.g. IWOPS-5) or GitHub issue.

<!--
A bug fix that cannot be tested automatically (rule 4): add a line that
begins with the words "No test", a colon and the reason (at least 15
characters). The test-required check enforces the test mandate.
-->

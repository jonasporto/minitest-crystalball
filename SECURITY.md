# Security policy

## Reporting a vulnerability

Please report security issues privately through GitHub's
[private vulnerability reporting](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing-information-about-vulnerabilities/privately-reporting-a-security-vulnerability)
("Report a vulnerability" on the repository's Security tab). Do not open a
public issue for a vulnerability.

You can expect an acknowledgement within a week.

## Scope

minitest-crystalball runs locally: it records what tests touch, reads git
history and prints test files to run. Issues of particular interest:

- a recorded map or ledger that captures file contents, secrets or
  environment values instead of paths, line numbers and names;
- a prediction that selects fewer tests than the safety rules promise.

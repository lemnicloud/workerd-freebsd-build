# Security policy

## Reporting a vulnerability

Report vulnerabilities privately through GitHub's private vulnerability reporting: open the [Security tab](https://github.com/lemnicloud/workerd-freebsd-build/security) of this repository and choose **Report a vulnerability**. Do not open a public issue, pull request or discussion for a suspected vulnerability.

Include the affected version or commit, what the issue allows, and steps to reproduce it if you can.

We will acknowledge the report and keep you informed while we work on a fix. Please give us reasonable time to release a fix before disclosing the issue publicly. There is no bug bounty program.

## Scope

This policy covers what this repository adds: the FreeBSD patch series, the build scripts, the release workflow, and problems that exist only in the binaries it publishes, for example one introduced by a patch or by the cross toolchain.

A vulnerability in workerd itself also affects upstream's own builds. Report it to Cloudflare as described in [workerd's security policy](https://github.com/cloudflare/workerd/security/policy).

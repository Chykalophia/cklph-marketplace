# Security policy

## Report a vulnerability
Do not open a public issue for a security problem.

1. Open this repo's **Security** tab and choose **Report a vulnerability**. Only the maintainers can read the report.
2. If that button is missing, use the contact form at [chykalophia.com](https://chykalophia.com). Say you
   have a security report for `cklph-marketplace` and leave the details out. We reply with a private channel.

Include the plugin and its version, what an attacker controls, the steps to reproduce, and the result.
Never include real client data or working credentials.

## Supported versions
Only the newest version of each plugin gets fixes. Update with `claude plugin marketplace update cklph`,
then `claude plugin update <name>@cklph`, and restart Claude Code.

## Scope
In scope: anything these plugins run on your machine (hooks, scripts, the `vuln-intel-ext` server), what
they send to other services, and this repo's CI.

Out of scope: flaws in Claude Code itself, in third-party scanners the plugins call, or in a site you audit with them.

## What to expect from the plugins
- Hooks are guard rails against mistakes. They do not contain a hostile agent or a hostile user with a shell.
- An audit or accessibility report from these plugins is evidence for a person to review. It is not a
  certification, a legal opinion or proof of conformance with SOC 2 or WCAG.

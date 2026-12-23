# Security policy

Syncter keeps people's backups and the keys to them. Please report a security
problem privately, never in a public issue or pull request.

## Report a problem

Use GitHub's private form: open the **Security** tab of this repository and
choose **Report a vulnerability**, or go to
<https://github.com/SyncterOrg/Syncter/security/advisories/new>. If you cannot use
GitHub, write to **security@syncter.com**.

Tell us what an attacker can do, the steps to see it, and the version or commit.
Do not send real backups, passwords or keys.

One maintainer reads these reports. We aim to answer within 5 days, to tell you
what we found within 14 days, and to publish a fix before the details become
public. We name you in the notes if you want that. There is no paid bounty.

## Which versions

Syncter has no stable release yet. Only the newest commit on `main` and the
servers `api.syncter.com` and `syncter.com` get fixes.

## What to test

Use your own accounts, devices and storage, or run
[your own server](docs/sync-server.md). Do not read other people's data, overload
the servers, or send messages to other users.

Problems in restic or rclone themselves belong to those projects. Tell us too if
Syncter makes them worse.

## What Syncter protects

What is encrypted, with which keys, and what the server can see is on the
[security page](https://syncter.com/security/).

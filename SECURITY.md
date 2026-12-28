# Security policy

## Reporting a vulnerability

Please do not open a public issue. Email **mobo@cybrosys.com** with a
description, the steps to reproduce it and the app version.

## Supported versions

Security fixes are made for the latest released version.

## How the app protects credentials

- Passwords and Odoo session ids are kept in platform secure storage (Android
  Keystore, iOS Keychain).
- A server certificate the device does not trust is refused unless the user
  approves that exact certificate for that server.
- `http://` servers are allowed for local networks, with a warning: the
  password is sent unencrypted.

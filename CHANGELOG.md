# Changelog

## Unreleased

### Added
- Odoo 20 is supported, alongside 17, 18 and 19.

### Security
- Server certificates are now checked. A self-signed certificate has to be
  approved once, per server, after which only that certificate is accepted.
- Session ids moved from plain preferences to platform secure storage. Existing
  sign-ins are carried over.
- The sign-in screens warn that `http://` is not encrypted.
- The Android background service can no longer be started by other apps.
- Log output, including part of the password reset page, was removed.

### Fixed
- Password reset no longer reports success when the server did not confirm it.
- Screens closed while a request was running no longer cause errors.
- Failing to load work centers, block reasons or a company switch is now shown.

### Changed
- The wordmark uses the Manrope font.
- iOS no longer asks for location or microphone access.
- Unused packages and images were removed.

## 1.0.4

- Last version before this changelog was started.

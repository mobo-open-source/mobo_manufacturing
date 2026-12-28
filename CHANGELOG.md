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
- App Lock asks again when you return to the app, not only when it is opened.
- Switching accounts can no longer leave the previous account's products, bills
  of materials, users or work centers on the device.
- Log output, including part of the password reset page, was removed.

### Fixed
- Password reset no longer reports success when the server did not confirm it.
- Screens closed while a request was running no longer cause errors.
- Failing to load work centers, block reasons or a company switch is now shown.
- Start, Pause and Done on a manufacturing order's work order show why Odoo
  refused, and the timer changes only once Odoo accepted.
- Adding, editing, deleting or consuming a component shows why it failed; the
  dialog stays open with what was entered. Deleting one asks first.
- Components, work orders, scraps and unbuilds that could not be loaded show an
  error with a Retry button instead of an empty list. What is already on screen
  stays when a refresh fails.
- An unbuild or scrap that Odoo refuses no longer leaves a draft behind.

### Changed
- The wordmark uses the Manrope font.
- iOS no longer asks for location or microphone access.
- Large databases: the pickers load up to 1,000 products, bills of materials and
  users, and search the server for the rest. Opening an order no longer reads
  the products again each time.
- The offline lists are refreshed by the app itself. The separate background
  service, and the Android permissions it brought, are gone.
- Unused packages and images were removed.

## 1.0.4

- Last version before this changelog was started.

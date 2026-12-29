# Contributing

Thank you for helping to improve Mobo Manufacturing.

## Reporting a bug

Open an issue with the steps to reproduce it, the app version, the phone and
the Odoo version (17, 18, 19 or 20). Remove server addresses, logins and customer
data from screenshots. Report security problems privately instead: see
[SECURITY.md](SECURITY.md).

## Making a change

1. Fork the repository and create a branch from `main`.
2. Set the project up as described in the [README](README.md#getting-started).
3. Make the change, with a test for it under `test/`.
4. Run these checks:

   ```bash
   dart format lib test
   flutter analyze
   flutter test
   ```

   The certificate tests need the `openssl` command.
5. Open a pull request that says what changed and why.

## Code style

- `flutter analyze` must report no issues.
- Describe classes and non-obvious methods with `///` comments. Do not leave
  `print` or `debugPrint` calls in the code.
- Never log or store passwords and session ids outside
  `lib/core/security/` (platform secure storage).
- When an error is deliberately ignored, say why in the `catch` block.
- Check behaviour against every supported Odoo version when a model or field
  differs between them.

By contributing you agree that your contribution is licensed under the
[Apache License 2.0](LICENSE).

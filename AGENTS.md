# Application portability

Build applications to exercise and improve Moxi's cross-platform core. This
rule applies to every application, example, demo and app-specific package.

- Keep application state, feature policy, tools, commands and UI declarations
  portable. Use Moxi APIs and portable Mojo. Keep platform checks, SDK types,
  system symbol names, platform paths, native handles, FFI, ABI callbacks and
  platform-specific source files out of the application.
- When an application needs a missing capability, extend the reusable core or
  an appropriate portable Moxi package. Define portable values, ownership,
  failure and fallback behavior. Implement platform details behind that
  contract in shared backends. Keep backend selection in host/build wiring.
- Keep the dependency one-way. A backend must not know an application's
  identity, control IDs, shortcut table or document policy. Moving a private
  app bridge into a shared directory does not satisfy this rule.
- Exercise the contract with a recording or alternate backend and test the
  affected native adapter. Run `python3 scripts/check_app_boundary.py` for
  application changes. It checks Mojo examples, catalog lessons, portable
  vector code and embedded native files. Its checks supplement review. Keep backend fixtures and
  platform probes in test infrastructure, outside application sources.

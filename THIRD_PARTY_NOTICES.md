# Third-Party Notices

All third-party dependencies used by Decent Bench must be compatible with
Apache 2.0 distribution. This file tracks attributions and license details.

## Dependencies

- `decentdb`
  - Version/source: Git dependency from `https://github.com/sphildreth/decentdb`,
    path `bindings/dart/dart`, ref `v2.18.0`
  - License: Apache License 2.0
  - Upstream project: `https://github.com/sphildreth/decentdb`

- `desktop_drop` `0.8.4`
  - License: Apache License 2.0
  - Copyright: package contributors
  - Source: `https://pub.dev/packages/desktop_drop`

- `archive` `4.7.1`
  - License: MIT
  - Copyright: Brendan Duncan
  - Source: `https://pub.dev/packages/archive`

- `crypto` `3.0.8`
  - License: MIT
  - Copyright: Dart project authors
  - Source: `https://pub.dev/packages/crypto`

- `excel_community` `2.6.2`
  - License: MIT
  - Copyright: Kawaljeet Singh (original `excel` project) and the
    `excel_community` fork contributors
  - Source: `https://pub.dev/packages/excel_community`
  - Note: maintained community fork of `excel`; used because upstream `excel`
    4.0.6 pins `archive ^3.6.1` and `xml <7.0.0` (see ADR-0067).

- `file_selector` `1.1.0`
  - License: BSD-style Flutter Authors license
  - Copyright: The Flutter Authors
  - Source: `https://pub.dev/packages/file_selector`

- `flutter_markdown_plus` `1.0.12`
  - License: BSD-3-Clause
  - Copyright: package contributors
  - Source: `https://pub.dev/packages/flutter_markdown_plus`

- `html` `0.15.7`
  - License: MIT
  - Copyright: package contributors and Google LLC
  - Source: `https://pub.dev/packages/html`

- `image` `4.13.1`
  - License: MIT
  - Copyright: Brendan Duncan
  - Source: `https://pub.dev/packages/image`

- `sqlite3` `3.9.3`
  - License: MIT
  - Copyright: Simon Binder
  - Source: `https://pub.dev/packages/sqlite3`

- `xml` `7.2.0`
  - License: MIT
  - Copyright: Lukas Renggli
  - Source: `https://pub.dev/packages/xml`

- `path` `1.9.1`
  - License: BSD-style license (Dart project)
  - Copyright: Dart project authors
  - Source: `https://pub.dev/packages/path`
  - Note: `path` is a Dart SDK team package; attribution included for
    completeness.

- `meta` `1.19.0`
  - License: BSD-3-Clause
  - Copyright: Dart project authors
  - Source: `https://pub.dev/packages/meta`

- `ffi` `2.2.0`
  - License: BSD-3-Clause
  - Copyright: Dart project authors
  - Source: `https://pub.dev/packages/ffi`
  - Note: Transitive dependency of `decentdb`; listed because its native
    calling conventions are part of the shipped runtime.

## Transitive dependency notes

The following transitive dependencies are brought in by direct dependencies.
Their licenses are compatible with Apache 2.0 distribution:

- `archive` brings `posix` (MIT, Brett Sutton) and `path` (BSD-style, Dart
  project authors).
- `flutter_markdown_plus` brings `markdown` and `args` (BSD-style, Dart
  project authors) and reuses `meta` and `path` from the Dart project
  dependency set.
- `sqlite3` brings `collection`, `code_assets`, `hooks`, `native_toolchain_c`,
  `record_use`, `typed_data`, `web`, `ffi`, and `meta` (BSD-style, Dart
  project authors), and reuses `crypto` and `path`, which are listed above as
  direct dependencies.
- `excel_community` brings `equatable` (MIT, Felix Angelov) and `collection`
  (BSD-style, Dart project authors).
- `desktop_drop` brings `cross_file` and `web` (BSD-style, Flutter/Dart project
  authors), `universal_platform` (MIT, gskinner.com), and `dbus`
  (Mozilla Public License 2.0, Canonical). MPL-2.0 is file-level copyleft and
  compatible with Apache 2.0 distribution for unmodified use; the `dbus`
  sources remain available at `https://pub.dev/packages/dbus`.

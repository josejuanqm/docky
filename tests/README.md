# macOS regression checks

These standalone tests use the Xcode selected by `xcrun` (Swift 6.2 or newer).
They do not install or launch Docky. Run each target separately because the
permission and window-query targets substitute OS/storage boundaries with
test-only types of the same name.

```sh
python3 tests/run-folder-fans.py
python3 tests/run-profile-trigger-windows.py
python3 tests/run-permission-refresh.py
python3 tests/run-file-icons.py
python3 tests/audit-localizations.py --base <upstream-commit>
```

Set `DOCKY_TEST_OUTPUT_DIR` to an explicit writable directory to retain outputs
and module caches. Otherwise they go under the system temporary directory.
`DEVELOPER_DIR` may select another installed Xcode for these child processes.
No toolchain selection or user preferences are changed.

Coverage:

- Fan geometry for bottom/left/right docks, screen bounds, empty and
  1/10/11/500-item inputs, explicit full-browser overflow and cancelled opens.
- The production folder import parser's fan/grid/list compatibility.
- The real profile trigger engine with synthetic OS events: no window query
  for empty/time/frontmost-only rules; preserve space rules and lifecycle.
- The real permission service and extracted onboarding navigation methods:
  one startup check, targeted refresh, genuine denied states, in-flight request
  navigation and asynchronous location status changes without another query.
- Synthetic high-resolution document resources, cache identity, custom-icon
  flags, folders and missing-handler fallback. Handler resolution is replaced;
  no application is registered and no default file association is changed.
- Chinese resource coverage, existing locale retention and format arguments
  against the supplied upstream Git ref.

Permission/window tests reject native permission or window-server query
symbols before execution. The icon unit target similarly rejects the real
NSWorkspace class. These tests do not validate real grants, mouse interaction,
visual appearance, or operating-system watchdog recovery; those need separate
manual application acceptance.

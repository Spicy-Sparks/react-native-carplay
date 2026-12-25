# CarPlay native regressions

Run `python3 tests/native/run-regressions.py` on macOS with Xcode.

Run `python3 tests/native/run-image-regressions.py` for optional artwork failures.
It compiles the production converter, list updater and row parser, including the
exact Foundation expression that throws in React Native for missing local images.
It checks that placeholders and row positions survive failures, other row fields
still update, valid images retain the stock converter's result, remote loading
stays asynchronous, and unrelated native exceptions are not hidden. An optional
package-root argument exercises a consumer installation or the unpatched package.
`python3 tests/native/check-image-sdk.py` also syntax-checks the production
converter against real UIKit/CarPlay SDK types with only the React declarations
stubbed; it does not launch an app or prove a full consumer build.

Run `python3 -m unittest discover -s tests/native -p test_source_methods.py`
on any host to check extraction of method implementations. Class-extension
prototypes must be skipped: otherwise the request harness can accidentally
include a second class implementation instead of the cleanup methods.

The runner compiles the production Objective-C navigation and cover update methods
against Foundation test doubles. The controller enforces the five-level audio
hierarchy and supports delayed/failing completions; the image loader completes on
a background queue and the items reject UI mutations off the main thread.

Coverage: deep navigation, the Now Playing button that CarPlay itself shows (it adds
a level without asking, so ours stop at four until it is open), rapid taps, pop failure, disconnect/reconnect while a
pop is pending, cover loading and row image loading, a template class CarPlay
refuses to push (it raises NSInvalidArgumentException), search results arriving
in either argument order, and a selected row without its index. The unpatched
2.4.11 source fails the depth check; 2.4.12 terminates on the refused push. Pass a source file as the first argument to compare it.

This checks native method behavior. It does not substitute for a CarPlay session
in a release app connected to a vehicle.

See [27 October 2026 verification](verification-2026-10-27.md) for executed
macOS/SDK checks and the incomplete full-app build/hardware checks.

The second harness compiles the production request delegates and completion
methods: search supersession, out-of-order replies, wrong-template and duplicate
replies, independent templates, overlapping search/list selections, cancellation,
and hidden versus removed search templates. Run `node --test
tests/request-ownership.cjs` for the JavaScript wrapper regressions on any host.
Set `CARPLAY_PACKAGE_ROOT` to test a patched consumer package and
`CARPLAY_SOURCE_KIND=lib` to exercise its compiled entry points.

The optional token-aware native methods require a new binary. The JavaScript
fallback for older binaries ignores obsolete replies across templates, but an
old native binary cannot restore the completion callbacks it already overwrote.

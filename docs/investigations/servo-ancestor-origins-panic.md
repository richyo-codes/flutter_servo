# Servo ancestor-origin panics

Two failures involve ancestor origins at different stages of a document's
lifetime. We have not established a common cause.

## Reading ancestor origins

Historical report for `18ead822`, not a confirmed issue with the
[current Servo dependency](../native-builds.md#dependencies).

During navigation on Windows, a script thread panicked in
`components/script/dom/window/location.rs:630` with
`Must always have ancestor origins initialized`.

At this revision, `Location::AncestorOrigins` expects the document's ancestor
origins list to exist after its origin checks. The panic indicates that this
invariant failed. The expected behavior is for the accessor to return the
appropriate list or DOM exception and for the script thread to remain usable.

The frame hierarchy and stack trace are unknown. No minimal reproduction or
workaround has been confirmed for this accessor failure.

Servo introduced the accessor in [servo/servo#46056](https://github.com/servo/servo/pull/46056).
A public search did not identify a matching fix. If the panic recurs, capture
the URL or a shareable local page, navigation sequence, and a stack trace with
`RUST_BACKTRACE=1`. Check the same sequence on current upstream Servo before
filing a report or changing the pinned fork. Remove local paths, private
URLs, device identifiers and display details before sharing logs.

## Initializing ancestor origins

The [native navigation test](../../tools/run_windowproxy_stress.sh) reproduced
[Servo #49411](https://github.com/servo/servo/issues/49411) on unpatched Servo
0.9.0. During child document initialization, WindowProxy asserted that
`parent_proxy.currently_active().is_some()`. In instrumented runs, the same
parent pipeline was fully active at the initial check but no longer fully
active at proxy setup. A missing local pipeline ID alone does not establish
that the parent was discarded.

The [ancestor-origin integration tests](../../tools/test_servo_ancestor_origins.py)
check observable values across document lifecycle changes. They are regression
coverage, not a confirmed reproduction of the historical Windows panic.

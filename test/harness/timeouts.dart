import 'package:test/test.dart';

/// The bound of one test: [seconds] on a developer's machine, and thirty
/// times that on CI.
///
/// Every test is bounded. `dart_test.yaml` gives a test with no bound of its
/// own [defaultSeconds]; a test that needs longer says `timeout: t(N)`, with
/// N about three times what the test took on the slowest machine it was
/// measured on. So a test that becomes several times slower fails where it
/// is written, and a hang ends in seconds. CI passes `--timeout=30x`, which
/// multiplies both, since its runners are slower and uneven.
///
/// The bound is a factor, never `Timeout(Duration(...))`: the runner
/// multiplies factors by `--timeout` and leaves a duration as it is, so a
/// duration is the same on CI as at a desk. `make test-guards` refuses one.
Timeout t(int seconds) => Timeout.factor(seconds / defaultSeconds);

/// What a test with no bound of its own gets, in seconds: the `timeout` line
/// of `dart_test.yaml` (`0.1666x` of the runner's 30 seconds). The two are
/// one number, which `make test-guards` checks.
const int defaultSeconds = 5;

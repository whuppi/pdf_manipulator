// The setup command, named once for every message that tells a user to run it.

/// What installs the web files.
const setupCommand = 'dart run pdf_manipulator:setup';

/// For a native target, which runs a flutter build, and for the case where a
/// build hook fails: this one runs none.
const setupFallbackCommand = 'flutter pub run pdf_manipulator:setup';

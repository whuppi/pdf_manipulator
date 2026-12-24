// Web files that do not pass a call the sources its handle holds apart from
// its own: the worker mounts the held ones first, and their engine reads the
// second source when it has more than one, else the first, or in a builder op
// always the first. So a call that brings a source reads another one once the
// handle holds enough of them.

/// Whether such files would read another source than the one a job brings, on
/// a handle holding [held] sources. An editor holds its own document; a
/// builder holds nothing until it is given an image.
bool oldFilesReadAnother({required bool inBuilder, required int held}) =>
    inBuilder ? held >= 1 : held >= 2;

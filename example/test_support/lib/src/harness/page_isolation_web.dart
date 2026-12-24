import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// The page's `crossOriginIsolated`.
bool? get crossOriginIsolated =>
    (globalContext['crossOriginIsolated'] as JSBoolean?)?.toDart;

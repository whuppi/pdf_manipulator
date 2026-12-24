// Whether the page is cross-origin isolated (`crossOriginIsolated`), or null
// outside a browser. The page is isolated only when its server sends the COOP
// and COEP headers, which is what the Atomics I/O mode needs.
export 'page_isolation_stub.dart'
    if (dart.library.js_interop) 'page_isolation_web.dart';
